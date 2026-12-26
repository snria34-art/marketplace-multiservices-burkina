-- Analyse de A à Z du 26/12/2026 : corrections côté serveur.
-- 1. Modifier sa boutique (téléphone, adresse, description) ne la remet plus
--    en validation : seuls le nom, le logo et la couverture le font.
-- 2. Prix d'un article : 0 FCFA refusé (création).
-- 3. Notifications de colis : l'identifiant de la commande est ajouté, pour
--    que le toucher ouvre la commande.
-- 4. Le vendeur voit les variantes et les photos de ses articles même avant
--    validation.
-- 5. Mécanicien : fiche personnelle lisible par lui-même (bouton « Gérer ma
--    disponibilité »).
-- 6. Course d'entreprise : annulable aussi après le retrait (retour à
--    l'expéditeur) au lieu de rester bloquée.

-- 1 -----------------------------------------------------------------------
create or replace function public.update_seller_shop(
  p_shop_id uuid, p_name text, p_description text default null,
  p_phone text default null, p_address text default null,
  p_logo_url text default null, p_cover_url text default null)
returns uuid
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_user uuid := (select auth.uid());
  v_seller_id uuid;
  v_name text := trim(coalesce(p_name,''));
  v_normalized text;
  v_old record;
  v_logo text := nullif(trim(coalesce(p_logo_url,'')),'');
  v_cover text := nullif(trim(coalesce(p_cover_url,'')),'');
  v_needs_review boolean;
  v_id uuid;
begin
  perform private.require_active_account();
  if v_user is null then raise exception 'not_authenticated'; end if;
  select id into v_seller_id from public.sellers where user_id=v_user limit 1;
  if v_seller_id is null then raise exception 'seller_profile_required'; end if;
  if p_shop_id is null then raise exception 'shop_required'; end if;
  if length(v_name) < 2 or length(v_name) > 120 then raise exception 'shop_name_invalid'; end if;

  select name, normalized_name, logo_url, cover_url into v_old
  from public.shops
  where id=p_shop_id and seller_id=v_seller_id
  for update;
  if not found then raise exception 'shop_not_owned'; end if;

  v_normalized := public.normalize_shop_name(v_name);
  if length(v_normalized) < 2 then raise exception 'shop_name_invalid'; end if;

  if v_normalized <> v_old.normalized_name and exists(
    select 1 from public.shops where normalized_name=v_normalized and id<>p_shop_id
  ) then
    raise exception 'shop_name_taken';
  end if;

  -- Ce que voient les clients en premier : seul ce changement repasse par
  -- la validation.
  v_needs_review := v_name is distinct from v_old.name
    or v_logo is distinct from v_old.logo_url
    or v_cover is distinct from v_old.cover_url;

  update public.shops
  set name=v_name,
      normalized_name=v_normalized,
      description=nullif(trim(coalesce(p_description,'')),''),
      phone=nullif(trim(coalesce(p_phone,'')),''),
      address=nullif(trim(coalesce(p_address,'')),''),
      logo_url=v_logo,
      cover_url=v_cover,
      status=case when v_needs_review then 'PENDING_REVIEW'::public.shop_status else status end,
      verification_status=case when v_needs_review then 'PENDING'::public.verification_status else verification_status end,
      updated_at=now()
  where id=p_shop_id and seller_id=v_seller_id
  returning id into v_id;

  return v_id;
exception
  when unique_violation then
    raise exception 'shop_name_taken';
end;
$function$;

-- 2 -----------------------------------------------------------------------
create or replace function private.refuse_free_product_price()
returns trigger
language plpgsql
set search_path to 'pg_catalog', 'public'
as $function$
begin
  if new.price is not null and new.price <= 0
     and (tg_op = 'INSERT' or new.price is distinct from old.price) then
    raise exception 'price_invalid';
  end if;
  return new;
end;
$function$;

drop trigger if exists products_refuse_free_price on public.products;
create trigger products_refuse_free_price
  before insert or update of price on public.products
  for each row execute function private.refuse_free_product_price();

-- 3 -----------------------------------------------------------------------
create or replace function private.add_order_id_to_package_notification()
returns trigger
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare v_order uuid;
begin
  if new.data ? 'package_id' and not (new.data ? 'order_id') then
    begin
      select og.order_id into v_order
      from public.order_packages op
      join public.order_groups og on og.id = op.order_group_id
      where op.id = (new.data->>'package_id')::uuid;
    exception when others then
      v_order := null;
    end;
    if v_order is not null then
      new.data := new.data || jsonb_build_object('order_id', v_order::text);
    end if;
  end if;
  return new;
end;
$function$;

revoke all on function private.add_order_id_to_package_notification() from public, anon, authenticated;

drop trigger if exists notifications_add_order_id on public.notifications;
create trigger notifications_add_order_id
  before insert on public.notifications
  for each row execute function private.add_order_id_to_package_notification();

-- Anciennes notifications de colis : on complète aussi.
update public.notifications n
set data = n.data || jsonb_build_object('order_id', og.order_id::text)
from public.order_packages op
join public.order_groups og on og.id = op.order_group_id
where n.data ? 'package_id' and not (n.data ? 'order_id')
  and (n.data->>'package_id') ~ '^[0-9a-f-]{36}$'
  and op.id = (n.data->>'package_id')::uuid;

-- 4 -----------------------------------------------------------------------
drop policy if exists product_variants_owner_read on public.product_variants;
create policy product_variants_owner_read on public.product_variants
  for select to authenticated
  using (exists (
    select 1 from public.products p
    where p.id = product_variants.product_id
      and (private.is_my_shop(p.shop_id) or private.has_active_seller_access(p.shop_id, 'products'))
  ));

drop policy if exists product_images_owner_read on public.product_images;
create policy product_images_owner_read on public.product_images
  for select to authenticated
  using (exists (
    select 1 from public.products p
    where p.id = product_images.product_id
      and (private.is_my_shop(p.shop_id) or private.has_active_seller_access(p.shop_id, 'products'))
  ));

-- 5 -----------------------------------------------------------------------
create or replace function public.my_mechanic_profile()
returns jsonb
language sql
stable
security definer
set search_path to 'pg_catalog', 'public'
as $function$
  select jsonb_build_object(
    'id', m.id,
    'display_name', m.display_name,
    'active', m.active,
    'verification_status', m.verification_status)
  from public.mechanics m
  where m.user_id = (select auth.uid())
  limit 1;
$function$;

revoke all on function public.my_mechanic_profile() from public, anon;
grant execute on function public.my_mechanic_profile() to authenticated;

-- 6 -----------------------------------------------------------------------
create or replace function public.company_cancel_order(p_order_id uuid)
returns void
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare v_company uuid := private.my_approved_company();
begin
  -- Après le retrait (PICKED_UP), annuler veut dire : le livreur rapporte le
  -- colis à l'expéditeur. Sans cela, une course dont le destinataire est
  -- absent restait bloquée pour toujours.
  update public.company_delivery_orders set status = 'CANCELLED', updated_at = now()
   where id = p_order_id and company_id = v_company
     and status in ('CREATED','ASSIGNED','ACCEPTED','PICKED_UP');
  if not found then raise exception 'order_not_cancellable'; end if;
end $function$;
