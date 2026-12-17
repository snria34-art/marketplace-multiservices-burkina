-- Capture transport ticket cancellation requests without altering payments.
-- Approval/refund execution remains a separate, explicitly audited workflow.
begin;

create table if not exists public.transport_booking_cancellation_requests (
  id uuid primary key default gen_random_uuid(),
  booking_id uuid not null references public.transport_bookings(id) on delete restrict,
  customer_id uuid not null references auth.users(id) on delete restrict,
  reason text,
  status text not null default 'REQUESTED'
    check (status in ('REQUESTED','UNDER_REVIEW','APPROVED','REJECTED','WITHDRAWN')),
  decision_note text,
  reviewed_by uuid references auth.users(id),
  reviewed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint transport_booking_cancellation_reason_length
    check (reason is null or length(reason) <= 500),
  constraint transport_booking_cancellation_decision_length
    check (decision_note is null or length(decision_note) <= 1000)
);

create unique index if not exists
  uq_transport_booking_cancellation_active
on public.transport_booking_cancellation_requests (booking_id)
where status in ('REQUESTED','UNDER_REVIEW','APPROVED');

create index if not exists
  idx_transport_booking_cancellation_customer_created
on public.transport_booking_cancellation_requests (customer_id, created_at desc);

alter table public.transport_booking_cancellation_requests enable row level security;

drop policy if exists transport_booking_cancellation_read_own
  on public.transport_booking_cancellation_requests;

create policy transport_booking_cancellation_read_own
on public.transport_booking_cancellation_requests
for select to authenticated
using (
  customer_id = (select auth.uid())
  or (select private.is_admin())
);

revoke all on public.transport_booking_cancellation_requests from anon, authenticated;
grant select on public.transport_booking_cancellation_requests to authenticated;

create or replace function public.request_transport_booking_cancellation(
  p_booking_id uuid,
  p_reason text default null
)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public, private
as $function$
declare
  v_user_id uuid := auth.uid();
  v_booking public.transport_bookings%rowtype;
  v_departure_at timestamptz;
  v_request_id uuid;
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
begin
  perform private.require_active_account();

  if v_user_id is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  if p_booking_id is null then
    raise exception 'booking_id_required' using errcode = '22023';
  end if;

  if v_reason is not null and length(v_reason) > 500 then
    raise exception 'cancellation_reason_too_long' using errcode = '22023';
  end if;

  select *
    into v_booking
  from public.transport_bookings
  where id = p_booking_id
    and customer_id = v_user_id
  for update;

  if not found then
    raise exception 'booking_not_found' using errcode = 'P0002';
  end if;

  if v_booking.status not in ('PAID','ISSUED') then
    raise exception 'booking_not_cancellable' using errcode = '22023';
  end if;

  select tt.departure_at
    into v_departure_at
  from public.transport_trips tt
  where tt.id = v_booking.trip_id;

  if v_departure_at is null or v_departure_at <= now() then
    raise exception 'departure_already_started' using errcode = '22023';
  end if;

  if exists (
    select 1
    from public.transport_tickets t
    join public.transport_checkins c on c.ticket_id = t.id
    where t.booking_id = v_booking.id
  ) then
    raise exception 'ticket_already_checked_in' using errcode = '22023';
  end if;

  insert into public.transport_booking_cancellation_requests (
    booking_id,
    customer_id,
    reason
  )
  values (
    v_booking.id,
    v_user_id,
    v_reason
  )
  returning id into v_request_id;

  return v_request_id;
exception
  when unique_violation then
    raise exception 'cancellation_request_already_exists'
      using errcode = '23505';
end;
$function$;

revoke all on function public.request_transport_booking_cancellation(uuid,text)
  from public, anon, authenticated;
grant execute on function public.request_transport_booking_cancellation(uuid,text)
  to authenticated;

commit;
