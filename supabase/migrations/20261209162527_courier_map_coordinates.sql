-- Carte du livreur : ajoute la position de la boutique (retrait) aux missions.
-- Les colonnes existantes sont inchangées et dans le même ordre ; deux colonnes sont ajoutées à la fin.

drop function if exists public.get_courier_assignments();

create function public.get_courier_assignments()
returns table(
  assignment_id uuid, package_id uuid, status public.delivery_status, assigned_at timestamptz,
  shop_name text, shop_address text, shop_phone text,
  recipient_name text, recipient_phone text,
  delivery_address_line text, delivery_city text, delivery_latitude text, delivery_longitude text,
  shop_latitude text, shop_longitude text)
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := (select auth.uid());
begin
  perform private.require_active_account();
  if v_user is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  if not private.has_role('COURIER'::public.user_role) then
    raise exception 'courier_role_required' using errcode = '42501';
  end if;

  return query
  select
    da.id,
    da.package_id,
    da.status,
    da.assigned_at,
    sh.name,
    sh.address,
    case when da.status in ('ACCEPTED','PICKED_UP','IN_TRANSIT') then sh.phone else null end,
    case when da.status in ('ACCEPTED','PICKED_UP','IN_TRANSIT') then o.delivery_address->>'recipient_name' else null end,
    case when da.status in ('ACCEPTED','PICKED_UP','IN_TRANSIT') then o.delivery_address->>'phone' else null end,
    o.delivery_address->>'address_line',
    o.delivery_address->>'city',
    o.delivery_address->>'latitude',
    o.delivery_address->>'longitude',
    case when sh.location is null then null else st_y(sh.location::geometry)::text end,
    case when sh.location is null then null else st_x(sh.location::geometry)::text end
  from public.delivery_assignments da
  join public.order_packages op on op.id = da.package_id
  join public.order_groups og on og.id = op.order_group_id
  join public.shops sh on sh.id = og.shop_id
  join public.orders o on o.id = og.order_id
  where da.courier_id = v_user
    and da.status in ('ASSIGNED','ACCEPTED','PICKED_UP','IN_TRANSIT')
    and op.status in ('READY_FOR_PICKUP','PICKED_UP','IN_TRANSIT')
    and og.status <> 'CANCELLED'
    and o.status not in ('CANCELLED','REFUNDED')
  order by da.assigned_at desc;
end;
$$;

revoke all on function public.get_courier_assignments() from public, anon;
grant execute on function public.get_courier_assignments() to authenticated, service_role;

-- Le fournisseur enregistre la position GPS de sa boutique (point de retrait sur la carte des livreurs).
create or replace function public.seller_set_shop_location(
  p_shop_id uuid, p_latitude double precision, p_longitude double precision)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  if not private.is_my_shop(p_shop_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_latitude is null or p_longitude is null
     or p_latitude not between -90 and 90 or p_longitude not between -180 and 180 then
    raise exception 'invalid_location';
  end if;
  update public.shops
     set location = st_setsrid(st_makepoint(p_longitude, p_latitude), 4326)::geography
   where id = p_shop_id;
end;
$$;
revoke all on function public.seller_set_shop_location(uuid, double precision, double precision) from public, anon;
grant execute on function public.seller_set_shop_location(uuid, double precision, double precision) to authenticated;

create or replace function public.seller_shop_location(p_shop_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  v jsonb;
begin
  if not private.is_my_shop(p_shop_id) then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  select case when sh.location is null then null
              else jsonb_build_object('latitude', st_y(sh.location::geometry), 'longitude', st_x(sh.location::geometry)) end
    into v from public.shops sh where sh.id = p_shop_id;
  return v;
end;
$$;
revoke all on function public.seller_shop_location(uuid) from public, anon;
grant execute on function public.seller_shop_location(uuid) to authenticated;
