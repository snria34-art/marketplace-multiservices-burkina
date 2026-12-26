-- Suivi de livraison et articles du vendeur (25 déc. 2026).
--
-- 1. Le client voit son livreur dans le suivi.
--    La table delivery_assignments n'est lisible que par le livreur : l'écran
--    de suivi du client recevait donc toujours une liste vide et affichait
--    « en attente d'affectation ». La fonction my_order_delivery_tracking
--    donne, pour les colis de SA commande seulement, l'affectation en cours
--    (après l'acceptation par le livreur), le prénom et le téléphone du livreur
--    (le téléphone était déjà montré par order_courier_contact) et son véhicule.
--
-- 2. Le vendeur modifie un article (nom, prix, description) et le retire de la
--    vente ou le remet en vente.
--    • prix : la règle existante du code personnel (déclencheur
--      products_price_requires_code) s'applique ;
--    • nom ou description changés sur un article en vente : il repasse en
--      validation comme un nouvel article (statut PENDING_REVIEW + analyse
--      « AI_PRODUCT_REVIEW » à valider par l'équipe, comme
--      submit_seller_product_for_review) ;
--    • retrait : ACTIVE → INACTIVE, noté dans private.seller_paused_products ;
--    • remise en vente : INACTIVE → ACTIVE seulement pour un article que le
--      vendeur avait lui-même retiré alors qu'il était validé. Le déclencheur
--      enforce_product_status_transition laisse passer ce seul cas, quand la
--      demande vient de seller_set_product_on_sale.

-- ---------------------------------------------------------------------------
-- 1. Suivi : affectation et livreur des colis de ma commande
-- ---------------------------------------------------------------------------
create or replace function public.my_order_delivery_tracking(p_order_id uuid)
returns table(
  package_id uuid,
  assignment_id uuid,
  assignment_status text,
  assigned_at timestamptz,
  accepted_at timestamptz,
  courier_id uuid,
  courier_name text,
  courier_phone text,
  vehicle_type text,
  plate_number text
)
language plpgsql
stable
security definer
set search_path to ''
as $function$
begin
  perform private.require_active_account();
  if auth.uid() is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  if not exists (
    select 1 from public.orders o
    where o.id = p_order_id and o.customer_id = auth.uid()
  ) then
    raise exception 'order_not_found';
  end if;

  return query
    select distinct on (op.id)
           op.id,
           da.id,
           da.status::text,
           da.assigned_at,
           da.accepted_at,
           da.courier_id,
           coalesce(nullif(trim(pr.first_name), ''), nullif(trim(pr.display_name), ''), 'Livreur'),
           nullif(trim(pr.phone), ''),
           ca.vehicle_type,
           ca.plate_number
      from public.orders o
      join public.order_groups og on og.order_id = o.id
      join public.order_packages op on op.order_group_id = og.id
      join public.delivery_assignments da on da.package_id = op.id
      left join public.profiles pr on pr.id = da.courier_id
      left join public.courier_applications ca on ca.user_id = da.courier_id
     where o.id = p_order_id
       and o.customer_id = auth.uid()
       and o.status::text not in ('CANCELLED', 'REFUNDED')
       and og.status::text <> 'CANCELLED'
       and op.delivered_at is null
       and da.status::text in ('ACCEPTED', 'PICKED_UP', 'IN_TRANSIT')
     order by op.id, da.accepted_at desc nulls last, da.assigned_at desc nulls last;
end;
$function$;

revoke all on function public.my_order_delivery_tracking(uuid) from public, anon;
grant execute on function public.my_order_delivery_tracking(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- 2. Articles retirés de la vente par le vendeur
-- ---------------------------------------------------------------------------
create table if not exists private.seller_paused_products (
  product_id uuid primary key references public.products(id) on delete cascade,
  paused_by uuid,
  paused_at timestamptz not null default now(),
  -- Nom ou description changés pendant le retrait : validation à refaire.
  needs_review boolean not null default false
);

revoke all on table private.seller_paused_products from public, anon, authenticated;

-- Mise en validation d'un article, comme pour un nouvel article soumis
-- (private.submit_seller_product_for_review).
create or replace function private.queue_product_review(p_product_id uuid)
returns void
language plpgsql
security definer
set search_path to ''
as $function$
begin
  update public.products
     set status = 'PENDING_REVIEW', updated_at = now()
   where id = p_product_id and status <> 'PENDING_REVIEW';
  insert into private.catalog_moderation_findings(
    product_id, rule_code, severity, matched_terms, explanation, status
  ) values (
    p_product_id, 'AI_PRODUCT_REVIEW', 'REVIEW', array['AWAITING_AI_ANALYSIS'],
    'Annonce modifiée. Analyse visuelle IA et validation administrative en attente. Aucune sanction automatique.',
    'OPEN'
  )
  on conflict (product_id, rule_code) do update set
    severity = 'REVIEW', matched_terms = array['AWAITING_AI_ANALYSIS'],
    explanation = 'Annonce modifiée. Analyse visuelle IA et validation administrative en attente. Aucune sanction automatique.',
    status = case when private.catalog_moderation_findings.status in ('CLEARED', 'REJECTED') then 'OPEN'
                  else private.catalog_moderation_findings.status end,
    detected_at = now();
end;
$function$;

revoke all on function private.queue_product_review(uuid) from public, anon, authenticated;

-- Droit sur l'article : propriétaire de la boutique, ou membre d'équipe ayant
-- le droit « products » (même règle que seller_set_product_weight).
create or replace function private.seller_can_edit_product(p_product_id uuid)
returns boolean
language sql
stable
security definer
set search_path to ''
as $function$
  select exists (
    select 1
    from public.products p
    join public.shops s on s.id = p.shop_id
    join public.sellers se on se.id = s.seller_id
    where p.id = p_product_id and se.user_id = auth.uid()
  ) or exists (
    select 1 from public.products p
    where p.id = p_product_id
      and private.has_active_seller_access(p.shop_id, 'products')
  );
$function$;

revoke all on function private.seller_can_edit_product(uuid) from public, anon, authenticated;

-- Déclencheur de statut (définition en ligne) + remise en vente par le vendeur.
create or replace function public.enforce_product_status_transition()
 returns trigger
 language plpgsql
 security definer
 set search_path to 'pg_catalog', 'public'
as $function$
begin
  if auth.uid() is null then
    return new;
  end if;

  if public.is_admin_actor() then
    return new;
  end if;

  if tg_op = 'INSERT' then
    if new.status = 'ACTIVE'::public.product_status then
      raise exception 'admin_approval_required' using errcode='42501';
    end if;
    return new;
  end if;

  -- Remise en vente d'un article validé que le vendeur avait retiré :
  -- seulement depuis public.seller_set_product_on_sale.
  if tg_op = 'UPDATE'
     and new.status = 'ACTIVE'::public.product_status
     and old.status = 'INACTIVE'::public.product_status
     and coalesce(current_setting('app.seller_resume_product', true), '') = new.id::text
     and exists (
       select 1 from private.seller_paused_products sp
       where sp.product_id = new.id and not sp.needs_review
     ) then
    return new;
  end if;

  if tg_op = 'UPDATE'
     and new.status = 'ACTIVE'::public.product_status
     and old.status <> 'ACTIVE'::public.product_status then
    raise exception 'admin_approval_required' using errcode='42501';
  end if;

  return new;
end;
$function$;

-- Modifier le nom, le prix et la description d'un article.
create or replace function public.seller_update_product(
  p_product_id uuid,
  p_name text,
  p_description text,
  p_price numeric
)
returns text
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_user uuid := auth.uid();
  v_product public.products%rowtype;
  v_name text := trim(coalesce(p_name, ''));
  v_description text := nullif(trim(coalesce(p_description, '')), '');
  v_text_changed boolean;
  v_restricted boolean;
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

  -- Mêmes règles que create_seller_product.
  if length(v_name) < 2 or length(v_name) > 180 then
    raise exception 'name_invalid' using errcode = '22023';
  end if;
  if p_price is null or p_price < 0 then
    raise exception 'price_invalid' using errcode = '22023';
  end if;

  v_text_changed := v_name is distinct from v_product.name
                    or v_description is distinct from v_product.description;

  -- Le changement de prix demande le code personnel récent
  -- (déclencheur products_price_requires_code).
  update public.products
     set name = v_name,
         description = v_description,
         price = p_price,
         updated_at = now()
   where id = p_product_id
     and (v_text_changed or price is distinct from p_price);

  if v_text_changed then
    v_restricted := exists (
      select 1 from private.product_listing_restrictions r
      where r.product_id = p_product_id and r.active
    );
    select status into v_status from public.products where id = p_product_id;
    if v_restricted then
      -- Retiré par l'équipe : la décision de l'équipe reste en cours.
      null;
    elsif v_status = 'INACTIVE'::public.product_status
          and exists (select 1 from private.seller_paused_products sp where sp.product_id = p_product_id) then
      -- Retiré par le vendeur : validation à refaire à la remise en vente.
      update private.seller_paused_products set needs_review = true
       where product_id = p_product_id;
    elsif v_status in ('ACTIVE'::public.product_status, 'PENDING_REVIEW'::public.product_status) then
      -- Comme un nouvel article : validation par l'équipe.
      delete from private.seller_paused_products where product_id = p_product_id;
      perform private.queue_product_review(p_product_id);
    end if;
  end if;

  return (select status::text from public.products where id = p_product_id);
end;
$function$;

revoke all on function public.seller_update_product(uuid, text, text, numeric) from public, anon;
grant execute on function public.seller_update_product(uuid, text, text, numeric) to authenticated;

-- Retirer un article de la vente / le remettre en vente.
create or replace function public.seller_set_product_on_sale(p_product_id uuid, p_on_sale boolean)
returns text
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_user uuid := auth.uid();
  v_status public.product_status;
  v_paused private.seller_paused_products%rowtype;
begin
  perform private.require_active_account();
  if v_user is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  if p_on_sale is null then
    raise exception 'on_sale_required' using errcode = '22023';
  end if;

  select status into v_status from public.products where id = p_product_id for update;
  if v_status is null then
    raise exception 'product_not_found' using errcode = 'P0002';
  end if;
  if not private.seller_can_edit_product(p_product_id) then
    raise exception 'product_not_owned' using errcode = '42501';
  end if;

  select * into v_paused from private.seller_paused_products where product_id = p_product_id;

  if not p_on_sale then
    if v_status = 'INACTIVE'::public.product_status and v_paused.product_id is not null then
      return 'INACTIVE';
    end if;
    if v_status <> 'ACTIVE'::public.product_status then
      raise exception 'product_not_on_sale' using errcode = '22023';
    end if;
    update public.products set status = 'INACTIVE', updated_at = now() where id = p_product_id;
    insert into private.seller_paused_products(product_id, paused_by, paused_at, needs_review)
    values (p_product_id, v_user, now(), false)
    on conflict (product_id) do update
      set paused_by = excluded.paused_by, paused_at = excluded.paused_at, needs_review = false;
    return 'INACTIVE';
  end if;

  if v_status = 'ACTIVE'::public.product_status then
    delete from private.seller_paused_products where product_id = p_product_id;
    return 'ACTIVE';
  end if;
  -- Seul un article validé que le vendeur a lui-même retiré revient en vente.
  if v_status <> 'INACTIVE'::public.product_status or v_paused.product_id is null then
    raise exception 'product_not_validated' using errcode = '22023';
  end if;
  if exists (
    select 1 from private.product_listing_restrictions r
    where r.product_id = p_product_id and r.active
  ) then
    raise exception 'product_listing_restricted_pending_admin_clear';
  end if;

  if v_paused.needs_review then
    -- Nom ou description changés pendant le retrait : nouvelle validation.
    perform private.queue_product_review(p_product_id);
    delete from private.seller_paused_products where product_id = p_product_id;
    return 'PENDING_REVIEW';
  end if;

  perform set_config('app.seller_resume_product', p_product_id::text, true);
  update public.products set status = 'ACTIVE', updated_at = now() where id = p_product_id;
  perform set_config('app.seller_resume_product', '', true);
  delete from private.seller_paused_products where product_id = p_product_id;
  return 'ACTIVE';
end;
$function$;

revoke all on function public.seller_set_product_on_sale(uuid, boolean) from public, anon;
grant execute on function public.seller_set_product_on_sale(uuid, boolean) to authenticated;

-- ---------------------------------------------------------------------------
-- 3. Position du livreur : la règle de lecture se lisait elle-même
--    (« infinite recursion detected in policy for relation courier_locations »),
--    donc toute lecture des positions échouait, et le client ne pouvait de toute
--    façon pas lire les affectations utilisées dans la règle. Le contrôle passe
--    par une fonction du serveur : dernière position seulement, livreur en cours
--    sur une commande non annulée du client.
-- ---------------------------------------------------------------------------
create or replace function private.can_see_courier_location(p_courier_id uuid, p_location_id bigint)
returns boolean
language sql
stable
security definer
set search_path to ''
as $function$
  select p_courier_id = auth.uid()
      or (
        p_location_id = (
          select cl.id from public.courier_locations cl
           where cl.courier_id = p_courier_id
           order by cl.recorded_at desc, cl.id desc
           limit 1
        )
        and exists (
          select 1
            from public.delivery_assignments da
            join public.order_packages op on op.id = da.package_id
            join public.order_groups og on og.id = op.order_group_id
            join public.orders o on o.id = og.order_id
           where da.courier_id = p_courier_id
             and o.customer_id = auth.uid()
             and da.status::text in ('ACCEPTED', 'PICKED_UP', 'IN_TRANSIT')
             and op.status::text in ('READY_FOR_PICKUP', 'PICKED_UP', 'IN_TRANSIT')
             and og.status::text <> 'CANCELLED'
             and o.status::text not in ('CANCELLED', 'REFUNDED')
        )
      );
$function$;
revoke all on function private.can_see_courier_location(uuid, bigint) from public, anon;
grant execute on function private.can_see_courier_location(uuid, bigint) to authenticated;

drop policy if exists courier_locations_read on public.courier_locations;
create policy courier_locations_read on public.courier_locations
  for select to authenticated
  using (private.can_see_courier_location(courier_id, id));
