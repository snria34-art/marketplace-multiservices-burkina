create function private.cod_unconfirmed(p_order uuid) returns boolean
language sql stable security definer set search_path to 'pg_catalog','public' as $f$
  select exists(
    select 1 from public.payments pa join public.orders o on o.id=pa.order_id
    where pa.order_id=p_order and pa.provider='CASH_ON_DELIVERY' and pa.status='PROCESSING'
      and pa.metadata->>'confirmed_at' is null
      and not exists (select 1 from public.orders o2 where o2.customer_id=o.customer_id and o2.id<>o.id and o2.status='DELIVERED'));
$f$;

create function public.cod_confirmation_status(p_order_id uuid) returns jsonb
language plpgsql stable security definer set search_path to 'pg_catalog','public' as $f$
begin
  perform private.require_active_account();
  if not exists(select 1 from public.orders where id=p_order_id and customer_id=(select auth.uid())) then
    raise exception 'order_not_owned';
  end if;
  return jsonb_build_object('needed', private.cod_unconfirmed(p_order_id));
end $f$;

create function public.confirm_cod_order(p_order_id uuid) returns boolean
language plpgsql security definer set search_path to 'pg_catalog','public' as $f$
declare v_n integer;
begin
  perform private.require_active_account();
  if not exists(select 1 from public.orders where id=p_order_id and customer_id=(select auth.uid())) then
    raise exception 'order_not_owned';
  end if;
  update public.payments set metadata = metadata || jsonb_build_object('confirmed_at', now()), updated_at=now()
   where order_id=p_order_id and provider='CASH_ON_DELIVERY' and status='PROCESSING' and metadata->>'confirmed_at' is null;
  get diagnostics v_n = row_count;
  if v_n = 0 and not exists(select 1 from public.payments where order_id=p_order_id and provider='CASH_ON_DELIVERY' and metadata->>'confirmed_at' is not null) then
    raise exception 'not_cod_order';
  end if;
  return true;
end $f$;

create or replace function public.assign_package_to_courier(p_package_id uuid, p_courier_id uuid) returns uuid
language plpgsql security definer set search_path to 'pg_catalog','public' as $f$
declare v_id uuid;
begin
  if not exists ( select 1 from public.profiles pr join public.user_roles ur on ur.user_id = pr.id and ur.role = 'COURIER'::public.user_role where pr.id = p_courier_id and pr.status = 'ACTIVE'::public.account_status ) then raise exception 'courier_not_found'; end if;
  if private.cod_unconfirmed((select og.order_id from public.order_packages op join public.order_groups og on og.id=op.order_group_id where op.id=p_package_id)) then
    raise exception 'cod_not_confirmed';
  end if;
  if exists ( select 1 from public.delivery_assignments where package_id = p_package_id and status not in ('CANCELLED','DELIVERED') ) then raise exception 'package_already_assigned'; end if;
  update public.order_packages op set status = 'READY_FOR_PICKUP', updated_at = now() from public.order_groups og join public.orders o on o.id = og.order_id where op.id = p_package_id and op.order_group_id = og.id and op.status = 'CREATED' and o.status in ( 'PAID', 'CONFIRMED', 'PREPARING', 'READY_FOR_PICKUP', 'PARTIALLY_FULFILLED' ) and og.status in ( 'PAID', 'CONFIRMED', 'PREPARING', 'READY_FOR_PICKUP', 'PARTIALLY_FULFILLED' ) returning op.id into v_id;
  if v_id is null then raise exception 'package_not_ready_for_assignment'; end if;
  insert into public.delivery_assignments( package_id, courier_id, status, assigned_at ) values( p_package_id, p_courier_id, 'ASSIGNED', now() ) returning id into v_id;
  return v_id;
end $f$;

create or replace function public.courier_available_packages()
returns table(package_id uuid, shop_name text, shop_address text, city text, delivery_fee numeric, ready_since timestamp with time zone, shop_latitude double precision, shop_longitude double precision, delivery_latitude double precision, delivery_longitude double precision, delivery_sector text, delivery_province text, delivery_region text)
language plpgsql stable security definer set search_path to 'pg_catalog','public' as $f$
begin
  perform private.require_active_account();
  if not private.has_role('COURIER'::public.user_role) then raise exception 'courier_role_required' using errcode = '42501'; end if;
  if not coalesce((select ca.available from public.courier_applications ca where ca.user_id = (select auth.uid())), true) then return; end if;
  return query select op.id, sh.name, sh.address, o.delivery_address->>'city', o.delivery_fee, op.updated_at,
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
    and not private.cod_unconfirmed(o.id)
    and not exists (select 1 from public.delivery_assignments da where da.package_id = op.id and da.status not in ('CANCELLED','DELIVERED'))
  order by op.updated_at limit 50;
end $f$;

revoke all on function public.cod_confirmation_status(uuid), public.confirm_cod_order(uuid) from public, anon;
grant execute on function public.cod_confirmation_status(uuid), public.confirm_cod_order(uuid) to authenticated;
