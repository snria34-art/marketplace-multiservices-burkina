-- Restore durable ticket issuance for bus reservations.
-- This migration is additive and does not initiate payments or refunds.
begin;

alter table public.transport_tickets
  drop constraint if exists transport_tickets_status_check;

alter table public.transport_tickets
  add constraint transport_tickets_status_check
  check (status in (
    'RESERVED',
    'ISSUED',
    'CHECKED_IN',
    'BOARDED',
    'USED',
    'CANCELLED',
    'EXPIRED'
  ));

create or replace function public.create_transport_booking_secure(
  p_trip_id uuid,
  p_quantity integer,
  p_passenger jsonb
)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public, private, pg_temp
as $function$
declare
  v_user_id uuid := auth.uid();
  v_booking_id uuid;
  v_price numeric;
  v_capacity integer;
  v_reserved integer;
  v_passenger_name text;
begin
  perform private.require_active_account();

  if v_user_id is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  if p_trip_id is null
     or p_quantity is null
     or p_quantity < 1
     or p_quantity > 20 then
    raise exception 'quantity_invalid' using errcode = '22023';
  end if;

  if p_passenger is null or jsonb_typeof(p_passenger) <> 'object' then
    raise exception 'passenger_invalid' using errcode = '22023';
  end if;

  v_passenger_name := nullif(btrim(coalesce(p_passenger ->> 'name', '')), '');

  if v_passenger_name is null or length(v_passenger_name) > 150 then
    raise exception 'passenger_name_invalid' using errcode = '22023';
  end if;

  -- Lock the trip row so concurrent reservations cannot oversell its seats.
  select tt.price, tv.seat_count
    into v_price, v_capacity
  from public.transport_trips tt
  join public.transport_vehicles tv on tv.id = tt.vehicle_id
  where tt.id = p_trip_id
    and tt.status = 'SCHEDULED'
    and tv.active = true
  for update of tt;

  if v_price is null or v_capacity is null then
    raise exception 'trip_unavailable';
  end if;

  select coalesce(sum(tb.quantity), 0)
    into v_reserved
  from public.transport_bookings tb
  where tb.trip_id = p_trip_id
    and tb.status in (
      'RESERVED',
      'PAID',
      'ISSUED',
      'CHECKED_IN',
      'BOARDED',
      'USED'
    );

  if v_reserved + p_quantity > v_capacity then
    raise exception 'capacity_exceeded';
  end if;

  insert into public.transport_bookings (
    trip_id,
    customer_id,
    quantity,
    total_amount,
    status
  )
  values (
    p_trip_id,
    v_user_id,
    p_quantity,
    v_price * p_quantity,
    'RESERVED'
  )
  returning id into v_booking_id;

  -- The current app API supplies one passenger name. Preserve that contract
  -- while creating one durable ticket row per reserved seat.
  insert into public.transport_tickets (
    booking_id,
    passenger_name,
    status
  )
  select
    v_booking_id,
    v_passenger_name,
    'RESERVED'
  from generate_series(1, p_quantity);

  return v_booking_id;
end;
$function$;

revoke all on function public.create_transport_booking_secure(uuid, integer, jsonb)
  from public, anon, authenticated;
grant execute on function public.create_transport_booking_secure(uuid, integer, jsonb)
  to authenticated;

commit;
