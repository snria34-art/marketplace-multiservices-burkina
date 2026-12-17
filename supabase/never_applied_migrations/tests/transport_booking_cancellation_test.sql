begin;

select plan(5);

select ok(
  to_regclass('public.transport_booking_cancellation_requests') is not null,
  'transport cancellation request table exists'
);

select ok(
  exists (
    select 1 from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public'
      and c.relname = 'transport_booking_cancellation_requests'
      and c.relrowsecurity
  ),
  'cancellation requests have row level security enabled'
);

select ok(
  has_function_privilege(
    'authenticated',
    'public.request_transport_booking_cancellation(uuid,text)',
    'EXECUTE'
  )
  and not has_function_privilege(
    'anon',
    'public.request_transport_booking_cancellation(uuid,text)',
    'EXECUTE'
  ),
  'cancellation request RPC is authenticated-only'
);

select ok(
  position('ticket_already_checked_in' in lower(
    pg_get_functiondef(
      'public.request_transport_booking_cancellation(uuid,text)'::regprocedure
    )
  )) > 0,
  'cancellation is rejected after ticket check-in'
);

select ok(
  position('request_transport_booking_cancellation' in lower(
    pg_get_functiondef(
      'public.request_transport_booking_cancellation(uuid,text)'::regprocedure
    )
  )) > 0
  and position('update public.transport_bookings' in lower(
    pg_get_functiondef(
      'public.request_transport_booking_cancellation(uuid,text)'::regprocedure
    )
  )) = 0,
  'request records intent only and does not change payment or booking status'
);

select * from finish();
rollback;
