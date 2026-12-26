-- Coupons et points relais modifiables ; photos de boutique visibles par leur
-- vendeur et l'équipe pendant la vérification (26 déc. 2026).
--
-- 1. update_seller_coupon : le vendeur change la remise, le minimum d'achat,
--    le nombre maximum d'utilisations et les dates de son coupon. Le code et le
--    type restent fixes. Mêmes contrôles qu'à la création, et le maximum ne
--    descend pas sous les utilisations déjà faites.
-- 2. admin_update_platform_coupon : la même chose pour un coupon plateforme,
--    avec le code personnel récent (comme la création).
-- 3. owner_list_pickup_points : le propriétaire voit tous les points relais,
--    fermés compris, avec leur responsable (la lecture publique ne montre que
--    les points ouverts et pas le responsable : le formulaire de modification
--    l'aurait effacé).
-- 4. owner_upsert_pickup_point : la position GPS est contrôlée (latitude et
--    longitude ensemble, dans les bornes).
-- 5. shop-media : le vendeur lit les photos de sa boutique et l'équipe les lit
--    pour la vérification (aujourd'hui seules les boutiques ouvertes et
--    vérifiées sont lisibles, donc le nouveau logo restait invisible).

-- 1. Coupon de boutique -------------------------------------------------------
create or replace function public.update_seller_coupon(
  p_coupon_id uuid,
  p_discount_value numeric,
  p_min_order_amount numeric default 0,
  p_max_uses integer default null,
  p_starts_at timestamptz default null,
  p_ends_at timestamptz default null
)
returns uuid
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $$
declare
  v_user uuid := (select auth.uid());
  v_coupon record;
  v_start timestamptz;
  v_end timestamptz;
begin
  perform private.require_active_account();
  if v_user is null then raise exception 'not_authenticated'; end if;

  select c.id, c.discount_type, c.used_count, c.starts_at, c.ends_at
    into v_coupon
    from public.coupons c
   where c.id = p_coupon_id
     and c.seller_id is not null
     and c.seller_id in (select s.id from public.sellers s where s.user_id = v_user)
   for update;
  if not found then raise exception 'coupon_not_owned'; end if;

  v_start := coalesce(p_starts_at, v_coupon.starts_at);
  v_end := coalesce(p_ends_at, v_coupon.ends_at);

  if p_discount_value is null or p_discount_value <= 0 then raise exception 'discount_value_invalid'; end if;
  if v_coupon.discount_type = 'PERCENT' and p_discount_value > 100 then raise exception 'percent_too_high'; end if;
  if p_min_order_amount is null or p_min_order_amount < 0 then raise exception 'min_order_invalid'; end if;
  if p_max_uses is not null and p_max_uses <= 0 then raise exception 'max_uses_invalid'; end if;
  if p_max_uses is not null and p_max_uses < coalesce(v_coupon.used_count, 0) then
    raise exception 'max_uses_below_used';
  end if;
  if v_start is null or v_end is null or v_end <= v_start then raise exception 'coupon_dates_invalid'; end if;

  update public.coupons
     set discount_value = p_discount_value,
         min_order_amount = p_min_order_amount,
         max_uses = p_max_uses,
         starts_at = v_start,
         ends_at = v_end
   where id = p_coupon_id;

  return p_coupon_id;
end;
$$;

revoke all on function public.update_seller_coupon(uuid, numeric, numeric, integer, timestamptz, timestamptz) from public, anon;
grant execute on function public.update_seller_coupon(uuid, numeric, numeric, integer, timestamptz, timestamptz) to authenticated;

-- 2. Coupon plateforme --------------------------------------------------------
create or replace function public.admin_update_platform_coupon(
  p_coupon_id uuid,
  p_discount_value numeric,
  p_min_order_amount numeric default 0,
  p_max_uses integer default null,
  p_starts_at timestamptz default null,
  p_ends_at timestamptz default null
)
returns uuid
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $$
declare
  v_coupon record;
  v_start timestamptz;
  v_end timestamptz;
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'admin_required'; end if;
  perform private.require_recent_code();

  select c.id, c.discount_type, c.used_count, c.starts_at, c.ends_at
    into v_coupon
    from public.coupons c
   where c.id = p_coupon_id and c.seller_id is null
   for update;
  if not found then raise exception 'coupon_not_found'; end if;

  v_start := coalesce(p_starts_at, v_coupon.starts_at);
  v_end := coalesce(p_ends_at, v_coupon.ends_at);

  if p_discount_value is null or p_discount_value <= 0 then raise exception 'discount_value_invalid'; end if;
  if v_coupon.discount_type = 'PERCENT' and p_discount_value > 90 then raise exception 'percent_too_high'; end if;
  if p_min_order_amount is null or p_min_order_amount < 0 then raise exception 'min_order_invalid'; end if;
  if v_coupon.discount_type = 'FIXED' and p_min_order_amount > 0 and p_discount_value >= p_min_order_amount then
    raise exception 'discount_above_minimum';
  end if;
  if p_max_uses is not null and p_max_uses <= 0 then raise exception 'max_uses_invalid'; end if;
  if p_max_uses is not null and p_max_uses < coalesce(v_coupon.used_count, 0) then
    raise exception 'max_uses_below_used';
  end if;
  if v_start is null or v_end is null or v_end <= v_start then raise exception 'coupon_dates_invalid'; end if;

  update public.coupons
     set discount_value = p_discount_value,
         min_order_amount = p_min_order_amount,
         max_uses = p_max_uses,
         starts_at = v_start,
         ends_at = v_end
   where id = p_coupon_id;

  return p_coupon_id;
end;
$$;

revoke all on function public.admin_update_platform_coupon(uuid, numeric, numeric, integer, timestamptz, timestamptz) from public, anon;
grant execute on function public.admin_update_platform_coupon(uuid, numeric, numeric, integer, timestamptz, timestamptz) to authenticated;

-- 3. Liste complète des points relais pour le propriétaire --------------------
create or replace function public.owner_list_pickup_points()
returns jsonb
language plpgsql
stable
security definer
set search_path to 'pg_catalog', 'public'
as $$
begin
  perform private.require_active_account();
  if not private.is_owner() then raise exception 'owner_only' using errcode = '42501'; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', p.id, 'name', p.name, 'address', p.address, 'city', p.city,
             'latitude', p.latitude, 'longitude', p.longitude,
             'opening_hours', p.opening_hours, 'operator_user_id', p.operator_user_id,
             'active', p.active)
           order by p.active desc, p.name)
      from public.pickup_points p), '[]'::jsonb);
end;
$$;

revoke all on function public.owner_list_pickup_points() from public, anon;
grant execute on function public.owner_list_pickup_points() to authenticated;

-- 4. Création / modification d'un point relais, position contrôlée ------------
create or replace function public.owner_upsert_pickup_point(
  p_id uuid, p_name text, p_address text, p_city text,
  p_latitude double precision, p_longitude double precision,
  p_opening_hours text, p_operator_user_id uuid, p_active boolean
)
returns uuid
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $$
declare v_id uuid;
begin
  perform private.require_active_account();
  if not private.is_owner() then raise exception 'owner_only' using errcode = '42501'; end if;
  if length(trim(coalesce(p_name, ''))) < 2 then raise exception 'name_required'; end if;
  if (p_latitude is null) <> (p_longitude is null)
     or (p_latitude is not null and (p_latitude < -90 or p_latitude > 90
                                     or p_longitude < -180 or p_longitude > 180)) then
    raise exception 'pickup_point_position_invalid';
  end if;
  if p_id is null then
    insert into public.pickup_points(name, address, city, latitude, longitude, opening_hours, operator_user_id, active)
    values (trim(p_name), nullif(trim(coalesce(p_address,'')), ''), nullif(trim(coalesce(p_city,'')), ''),
            p_latitude, p_longitude, nullif(trim(coalesce(p_opening_hours,'')), ''), p_operator_user_id,
            coalesce(p_active, true))
    returning id into v_id;
  else
    update public.pickup_points
       set name = trim(p_name),
           address = nullif(trim(coalesce(p_address,'')), ''),
           city = nullif(trim(coalesce(p_city,'')), ''),
           latitude = p_latitude,
           longitude = p_longitude,
           opening_hours = nullif(trim(coalesce(p_opening_hours,'')), ''),
           operator_user_id = p_operator_user_id,
           active = coalesce(p_active, true)
     where id = p_id
     returning id into v_id;
    if v_id is null then raise exception 'pickup_point_not_found'; end if;
  end if;
  return v_id;
end;
$$;

revoke all on function public.owner_upsert_pickup_point(uuid, text, text, text, double precision, double precision, text, uuid, boolean) from public, anon;
grant execute on function public.owner_upsert_pickup_point(uuid, text, text, text, double precision, double precision, text, uuid, boolean) to authenticated;

-- 5. Photos de boutique : lecture par le vendeur et par l'équipe --------------
drop policy if exists shop_media_owner_read on storage.objects;
create policy shop_media_owner_read on storage.objects
  for select to authenticated
  using (
    bucket_id = 'shop-media'
    and (storage.foldername(name))[1] = 'shops'
    and exists (
      select 1
        from public.shops s
        join public.sellers se on se.id = s.seller_id
       where s.id::text = (storage.foldername(objects.name))[2]
         and se.user_id = (select auth.uid())
    )
  );

drop policy if exists shop_media_admin_read on storage.objects;
create policy shop_media_admin_read on storage.objects
  for select to authenticated
  using (bucket_id = 'shop-media' and (select public.is_admin_actor()));
