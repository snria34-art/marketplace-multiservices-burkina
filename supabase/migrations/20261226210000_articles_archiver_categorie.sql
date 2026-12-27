-- Articles du vendeur : archiver, remettre en vente, supprimer,
-- changer la catégorie et la date d'expiration.
--
--   • seller_archive_product(id, true)  : l'article sort de la vente et de la
--     liste des clients (statut ARCHIVED). Son ancien statut est noté.
--   • seller_archive_product(id, false) : l'article sort des archives. S'il
--     était en vente, il y revient (sauf retrait par l'équipe ou date dépassée :
--     il reste alors « Retiré de la vente ») ; sinon il retrouve son statut.
--   • seller_delete_product(id) : seulement le propriétaire, et seulement si
--     l'article n'a jamais été commandé (sinon product_has_orders : archiver).
--     Renvoie les chemins des photos, que l'application efface ensuite.
--   • seller_set_product_category(id, catégorie, poids) : une catégorie choisie
--     par la boutique (déclencheur products_enforce_shop_category), avec le
--     poids si la nouvelle catégorie le demande. Un article en vente repasse
--     en validation, comme pour un changement de nom.
--   • seller_set_product_expiry(id, périssable, date) : date du jour ou plus tard.
begin;

-- Ancien statut des articles archivés par le vendeur.
create table if not exists private.seller_archived_products (
  product_id uuid primary key references public.products(id) on delete cascade,
  previous_status public.product_status not null,
  archived_by uuid,
  archived_at timestamptz not null default now()
);
revoke all on table private.seller_archived_products from public, anon, authenticated;

-- 1. Archiver / sortir des archives.
create or replace function public.seller_archive_product(
  p_product_id uuid,
  p_archived boolean
)
returns text
language plpgsql
security definer
set search_path = pg_catalog, public
as $function$
declare
  v_user uuid := (select auth.uid());
  v_product public.products%rowtype;
  v_previous public.product_status;
  v_status public.product_status;
begin
  perform private.require_active_account();
  if v_user is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  if p_archived is null then
    raise exception 'archived_required' using errcode = '22023';
  end if;

  select * into v_product from public.products where id = p_product_id for update;
  if v_product.id is null then
    raise exception 'product_not_found' using errcode = 'P0002';
  end if;
  if not private.seller_can_edit_product(p_product_id) then
    raise exception 'product_not_owned' using errcode = '42501';
  end if;

  if p_archived then
    if v_product.status = 'ARCHIVED'::public.product_status then
      return 'ARCHIVED';
    end if;
    insert into private.seller_archived_products(product_id, previous_status, archived_by, archived_at)
    values (p_product_id, v_product.status, v_user, now())
    on conflict (product_id) do update
      set previous_status = excluded.previous_status,
          archived_by = excluded.archived_by,
          archived_at = excluded.archived_at;
    -- Un article en vente devient « retiré par le vendeur » : il pourra
    -- revenir en vente sans nouvelle validation.
    if v_product.status = 'ACTIVE'::public.product_status then
      insert into private.seller_paused_products(product_id, paused_by, paused_at, needs_review)
      values (p_product_id, v_user, now(), false)
      on conflict (product_id) do update
        set paused_by = excluded.paused_by, paused_at = excluded.paused_at;
    end if;
    update public.products set status = 'ARCHIVED', updated_at = now()
     where id = p_product_id;
    return 'ARCHIVED';
  end if;

  if v_product.status <> 'ARCHIVED'::public.product_status then
    raise exception 'product_not_archived' using errcode = '22023';
  end if;

  select previous_status into v_previous
  from private.seller_archived_products where product_id = p_product_id;
  -- Archivé hors de cette fonction (équipe, ancienne version) : brouillon.
  v_previous := coalesce(v_previous, 'DRAFT'::public.product_status);

  if v_previous = 'ACTIVE'::public.product_status then
    v_status := 'INACTIVE';
  else
    v_status := v_previous;
  end if;

  update public.products set status = v_status, updated_at = now()
   where id = p_product_id;
  delete from private.seller_archived_products where product_id = p_product_id;

  if v_previous = 'ACTIVE'::public.product_status
     and exists (select 1 from private.seller_paused_products sp
                 where sp.product_id = p_product_id)
     and not exists (select 1 from private.product_listing_restrictions r
                     where r.product_id = p_product_id and r.active)
     and not (v_product.is_expirable and v_product.expiry_date is not null
              and v_product.expiry_date < current_date) then
    -- Mêmes règles que la remise en vente (nouvelle validation si besoin).
    return public.seller_set_product_on_sale(p_product_id, true);
  end if;

  return v_status::text;
end;
$function$;

revoke all on function public.seller_archive_product(uuid, boolean) from public, anon;
grant execute on function public.seller_archive_product(uuid, boolean) to authenticated;

-- 2. Supprimer un article jamais commandé.
create or replace function public.seller_delete_product(p_product_id uuid)
returns text[]
language plpgsql
security definer
set search_path = pg_catalog, public
as $function$
declare
  v_user uuid := (select auth.uid());
  v_shop uuid;
  v_paths text[];
begin
  perform private.require_active_account();
  if v_user is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  select shop_id into v_shop from public.products where id = p_product_id for update;
  if v_shop is null then
    raise exception 'product_not_found' using errcode = 'P0002';
  end if;
  -- Seul le propriétaire de la boutique supprime (pas l'équipe du vendeur).
  if not private.is_my_shop(v_shop) then
    raise exception 'product_not_owned' using errcode = '42501';
  end if;

  if exists (select 1 from public.order_items where product_id = p_product_id)
     or exists (select 1 from public.counter_sale_items where product_id = p_product_id)
     or exists (select 1 from public.group_buys where product_id = p_product_id) then
    raise exception 'product_has_orders' using errcode = '22023';
  end if;

  -- Décisions de l'équipe (retrait, modération) : l'historique est gardé.
  if exists (select 1 from private.product_listing_restrictions where product_id = p_product_id)
     or exists (select 1 from private.catalog_moderation_audit where product_id = p_product_id) then
    raise exception 'product_has_history' using errcode = '22023';
  end if;

  if exists (select 1 from public.restaurant_menu_items where product_id = p_product_id) then
    raise exception 'product_in_menu' using errcode = '22023';
  end if;

  select coalesce(array_agg(storage_path) filter (where storage_path is not null), '{}')
    into v_paths
  from public.product_images where product_id = p_product_id;

  begin
    -- Paniers des clients et traces techniques de l'article.
    delete from public.cart_items where product_id = p_product_id;
    delete from public.inventory_movements where product_id = p_product_id;
    delete from private.catalog_ai_product_scans where product_id = p_product_id;
    delete from private.catalog_moderation_findings where product_id = p_product_id;
    delete from public.products where id = p_product_id;
  exception when foreign_key_violation then
    raise exception 'product_has_history' using errcode = '22023';
  end;

  return v_paths;
end;
$function$;

revoke all on function public.seller_delete_product(uuid) from public, anon;
grant execute on function public.seller_delete_product(uuid) to authenticated;

-- 3. Changer la catégorie (et le poids si la nouvelle catégorie le demande).
create or replace function public.seller_set_product_category(
  p_product_id uuid,
  p_category_id uuid,
  p_weight_grams integer default null
)
returns text
language plpgsql
security definer
set search_path = pg_catalog, public
as $function$
declare
  v_user uuid := (select auth.uid());
  v_product public.products%rowtype;
  v_status public.product_status;
begin
  perform private.require_active_account();
  if v_user is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  select * into v_product from public.products where id = p_product_id for update;
  if v_product.id is null then
    raise exception 'product_not_found' using errcode = 'P0002';
  end if;
  if not private.seller_can_edit_product(p_product_id) then
    raise exception 'product_not_owned' using errcode = '42501';
  end if;
  if v_product.status = 'ARCHIVED'::public.product_status then
    raise exception 'product_archived' using errcode = '22023';
  end if;

  if p_category_id is null then
    raise exception 'category_required' using errcode = '22023';
  end if;
  if not exists (select 1 from public.categories c
                 where c.id = p_category_id and c.is_active) then
    raise exception 'category_invalid' using errcode = '22023';
  end if;
  -- Catégorie de la boutique : vérifiée ici pour un message clair, et par le
  -- déclencheur products_enforce_shop_category.
  if not exists (select 1 from public.shop_categories sc
                 where sc.shop_id = v_product.shop_id and sc.category_id = p_category_id) then
    raise exception 'category_not_allowed_for_shop' using errcode = '42501';
  end if;
  if p_weight_grams is not null and (p_weight_grams < 1 or p_weight_grams > 2000000) then
    raise exception 'weight_invalid' using errcode = '22023';
  end if;

  if p_category_id is not distinct from v_product.category_id
     and (p_weight_grams is null or p_weight_grams is not distinct from v_product.weight_grams) then
    return v_product.status::text;
  end if;

  -- Sans poids, le déclencheur refuse une catégorie qui en demande un
  -- (weight_required) ; viande, poisson, volaille, fruits et légumes : poids exact.
  update public.products
     set category_id = p_category_id,
         weight_grams = coalesce(p_weight_grams, weight_grams),
         updated_at = now()
   where id = p_product_id;

  if p_category_id is distinct from v_product.category_id
     and not exists (select 1 from private.product_listing_restrictions r
                     where r.product_id = p_product_id and r.active) then
    select status into v_status from public.products where id = p_product_id;
    if v_status = 'INACTIVE'::public.product_status
       and exists (select 1 from private.seller_paused_products sp where sp.product_id = p_product_id) then
      update private.seller_paused_products set needs_review = true
       where product_id = p_product_id;
    elsif v_status = 'ACTIVE'::public.product_status then
      -- Nouvelle catégorie d'un article en vente : validation par l'équipe.
      delete from private.seller_paused_products where product_id = p_product_id;
      perform private.queue_product_review(p_product_id);
    end if;
  end if;

  return (select status::text from public.products where id = p_product_id);
end;
$function$;

revoke all on function public.seller_set_product_category(uuid, uuid, integer) from public, anon;
grant execute on function public.seller_set_product_category(uuid, uuid, integer) to authenticated;

-- 4. Date d'expiration.
create or replace function public.seller_set_product_expiry(
  p_product_id uuid,
  p_is_expirable boolean,
  p_expiry_date date default null
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $function$
declare
  v_user uuid := (select auth.uid());
  v_product public.products%rowtype;
begin
  perform private.require_active_account();
  if v_user is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  select * into v_product from public.products where id = p_product_id for update;
  if v_product.id is null then
    raise exception 'product_not_found' using errcode = 'P0002';
  end if;
  if not private.seller_can_edit_product(p_product_id) then
    raise exception 'product_not_owned' using errcode = '42501';
  end if;
  if v_product.status = 'ARCHIVED'::public.product_status then
    raise exception 'product_archived' using errcode = '22023';
  end if;

  if coalesce(p_is_expirable, false) then
    if p_expiry_date is null then
      raise exception 'expiry_date_required' using errcode = '22023';
    end if;
    if p_expiry_date < current_date then
      raise exception 'expiry_date_invalid' using errcode = '22023';
    end if;
    if p_expiry_date > current_date + 3650 then
      raise exception 'expiry_date_invalid' using errcode = '22023';
    end if;
  end if;

  update public.products
     set is_expirable = coalesce(p_is_expirable, false),
         expiry_date = case when coalesce(p_is_expirable, false) then p_expiry_date else null end,
         updated_at = now()
   where id = p_product_id;
end;
$function$;

revoke all on function public.seller_set_product_expiry(uuid, boolean, date) from public, anon;
grant execute on function public.seller_set_product_expiry(uuid, boolean, date) to authenticated;

commit;
