-- Missions livreur : lieu de retrait et lieu de livraison toujours visibles,
-- notification "nouvelle mission", récapitulatif des courses livrées.

-- 1) L'adresse figée dans la commande garde région, province et secteur.
create or replace function private.my_delivery_address(p_delivery_address jsonb)
returns jsonb
language plpgsql
stable security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_id uuid;
  v_address jsonb;
begin
  if p_delivery_address is null or jsonb_typeof(p_delivery_address) <> 'object' then
    raise exception 'delivery_address_required';
  end if;
  v_id := nullif(trim(p_delivery_address ->> 'id'), '')::uuid;
  if v_id is null then
    raise exception 'delivery_address_id_required';
  end if;

  select jsonb_build_object(
           'id', da.id, 'customer_id', da.customer_id, 'label', da.label,
           'recipient_name', da.recipient_name, 'phone', da.phone,
           'address_line', da.address_line, 'city', da.city,
           'region', da.region, 'province', da.province, 'sector', da.sector,
           'latitude', da.latitude, 'longitude', da.longitude,
           'is_default', da.is_default)
    into v_address
  from public.delivery_addresses da
  where da.id = v_id and da.customer_id = (select auth.uid());

  if v_address is null then
    raise exception 'delivery_address_not_owned';
  end if;
  return v_address;
end;
$function$;

-- 2) Missions disponibles : secteur, province, région (jamais de téléphone ni de nom).
drop function if exists public.courier_available_packages();
create function public.courier_available_packages()
returns table(
  package_id uuid, shop_name text, shop_address text, city text,
  delivery_fee numeric, ready_since timestamptz,
  shop_latitude double precision, shop_longitude double precision,
  delivery_latitude double precision, delivery_longitude double precision,
  delivery_sector text, delivery_province text, delivery_region text)
language plpgsql
stable security definer
set search_path to 'pg_catalog', 'public'
as $function$
begin
  perform private.require_active_account();
  if not private.has_role('COURIER'::public.user_role) then raise exception 'courier_role_required' using errcode = '42501'; end if;
  if not coalesce((select ca.available from public.courier_applications ca where ca.user_id = (select auth.uid())), true) then return; end if;
  return query
    select op.id, sh.name, sh.address, o.delivery_address->>'city', o.delivery_fee, op.updated_at,
      case when sh.location is null then null else st_y(sh.location::geometry) end,
      case when sh.location is null then null else st_x(sh.location::geometry) end,
      case when (o.delivery_address->>'latitude') ~ '^-?[0-9]+(\.[0-9]+)?$' then (o.delivery_address->>'latitude')::double precision end,
      case when (o.delivery_address->>'longitude') ~ '^-?[0-9]+(\.[0-9]+)?$' then (o.delivery_address->>'longitude')::double precision end,
      o.delivery_address->>'sector', o.delivery_address->>'province', o.delivery_address->>'region'
    from public.order_packages op
    join public.order_groups og on og.id = op.order_group_id and og.status = 'READY_FOR_PICKUP'
    join public.orders o on o.id = og.order_id
    join public.shops sh on sh.id = og.shop_id
    where op.status in ('CREATED','READY_FOR_PICKUP')
      and not exists (select 1 from public.delivery_assignments da where da.package_id = op.id and da.status not in ('CANCELLED','DELIVERED'))
    order by op.updated_at limit 50;
end $function$;
revoke all on function public.courier_available_packages() from public, anon;
grant execute on function public.courier_available_packages() to authenticated;

-- 3) Missions du livreur : mêmes informations de lieu.
drop function if exists public.get_courier_assignments();
create function public.get_courier_assignments()
returns table(
  assignment_id uuid, package_id uuid, status delivery_status, assigned_at timestamptz,
  shop_name text, shop_address text, shop_phone text,
  recipient_name text, recipient_phone text,
  delivery_address_line text, delivery_city text,
  delivery_latitude text, delivery_longitude text,
  shop_latitude text, shop_longitude text,
  delivery_sector text, delivery_province text, delivery_region text)
language plpgsql
stable security definer
set search_path to 'pg_catalog', 'public'
as $function$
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
    da.id, da.package_id, da.status, da.assigned_at, sh.name, sh.address,
    case when da.status in ('ACCEPTED','PICKED_UP','IN_TRANSIT') then sh.phone else null end,
    case when da.status in ('ACCEPTED','PICKED_UP','IN_TRANSIT') then o.delivery_address->>'recipient_name' else null end,
    case when da.status in ('ACCEPTED','PICKED_UP','IN_TRANSIT') then o.delivery_address->>'phone' else null end,
    o.delivery_address->>'address_line',
    o.delivery_address->>'city',
    o.delivery_address->>'latitude',
    o.delivery_address->>'longitude',
    case when sh.location is null then null else st_y(sh.location::geometry)::text end,
    case when sh.location is null then null else st_x(sh.location::geometry)::text end,
    o.delivery_address->>'sector', o.delivery_address->>'province', o.delivery_address->>'region'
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
$function$;
revoke all on function public.get_courier_assignments() from public, anon;
grant execute on function public.get_courier_assignments() to authenticated;

-- 4) Notification "nouvelle mission" aux livreurs disponibles.
create or replace function private.notify_couriers_new_mission()
returns trigger
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  r record;
  v_from text;
  v_to text;
begin
  if new.status::text <> 'READY_FOR_PICKUP' or old.status is not distinct from new.status then
    return new;
  end if;

  for r in
    select op.id as package_id, sh.name as shop_name, sh.address as shop_address,
           o.delivery_address as addr
    from public.order_packages op
    join public.orders o on o.id = new.order_id
    join public.shops sh on sh.id = new.shop_id
    where op.order_group_id = new.id
      and op.status in ('CREATED','READY_FOR_PICKUP')
      and not exists (select 1 from public.delivery_assignments da
                      where da.package_id = op.id and da.status not in ('CANCELLED','DELIVERED'))
  loop
    v_from := concat_ws(', ', nullif(trim(r.shop_name), ''), nullif(trim(r.shop_address), ''));
    v_to := concat_ws(', ',
      nullif(trim(r.addr->>'sector'), ''),
      nullif(trim(r.addr->>'city'), ''),
      nullif(trim(r.addr->>'province'), ''));
    insert into public.notifications(user_id, type, title, body, data)
    select ur.user_id, 'courier_new_mission', 'Nouvelle mission disponible',
           'Retrait : ' || coalesce(nullif(v_from, ''), 'boutique') ||
           ' → Livraison : ' || coalesce(nullif(v_to, ''), 'adresse du client'),
           jsonb_build_object('type', 'courier_new_mission', 'package_id', r.package_id::text)
    from public.user_roles ur
    left join public.courier_applications ca on ca.user_id = ur.user_id
    where ur.role = 'COURIER'::public.user_role
      and coalesce(ca.available, true)
    limit 200;
  end loop;
  return new;
exception when others then
  return new;
end;
$function$;
revoke all on function private.notify_couriers_new_mission() from public, anon, authenticated;

drop trigger if exists trg_notify_couriers_new_mission on public.order_groups;
create trigger trg_notify_couriers_new_mission
  after update of status on public.order_groups
  for each row execute function private.notify_couriers_new_mission();

-- 5) Récapitulatif factuel des courses livrées (aucune promesse de paiement).
create or replace function public.courier_deliveries_summary()
returns table(today_count bigint, today_fees numeric, month_count bigint, month_fees numeric)
language plpgsql
stable security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_user uuid := (select auth.uid());
  v_day timestamptz := date_trunc('day', now() at time zone 'Africa/Ouagadougou') at time zone 'Africa/Ouagadougou';
  v_month timestamptz := date_trunc('month', now() at time zone 'Africa/Ouagadougou') at time zone 'Africa/Ouagadougou';
begin
  perform private.require_active_account();
  if v_user is null or not private.has_role('COURIER'::public.user_role) then
    raise exception 'courier_role_required' using errcode = '42501';
  end if;
  return query
  select count(*) filter (where da.completed_at >= v_day),
         coalesce(sum(o.delivery_fee) filter (where da.completed_at >= v_day), 0),
         count(*) filter (where da.completed_at >= v_month),
         coalesce(sum(o.delivery_fee) filter (where da.completed_at >= v_month), 0)
  from public.delivery_assignments da
  join public.order_packages op on op.id = da.package_id
  join public.order_groups og on og.id = op.order_group_id
  join public.orders o on o.id = og.order_id
  where da.courier_id = v_user and da.status = 'DELIVERED' and da.completed_at >= v_month;
end;
$function$;
revoke all on function public.courier_deliveries_summary() from public, anon;
grant execute on function public.courier_deliveries_summary() to authenticated;
