begin;

select plan(5);

select ok(
  to_regclass('public.transport_tickets') is not null,
  'transport ticket table exists'
);

select ok(
  exists (
    select 1
    from pg_constraint c
    join pg_class t on t.oid = c.conrelid
    join pg_namespace n on n.oid = t.relnamespace
    where n.nspname = 'public'
      and t.relname = 'transport_tickets'
      and c.conname = 'transport_tickets_status_check'
      and pg_get_constraintdef(c.oid) like '%RESERVED%'
  ),
  'transport tickets accept the RESERVED pre-payment state'
);

select ok(
  position('insert into public.transport_tickets' in lower(
    pg_get_functiondef(
      'public.create_transport_booking_secure(uuid,integer,jsonb)'::regprocedure
    )
  )) > 0
  and position('generate_series(1, p_quantity)' in lower(
    pg_get_functiondef(
      'public.create_transport_booking_secure(uuid,integer,jsonb)'::regprocedure
    )
  )) > 0,
  'secure booking creates one ticket row for each reserved seat'
);

select ok(
  position('private.require_active_account()' in lower(
    pg_get_functiondef(
      'public.create_transport_booking_secure(uuid,integer,jsonb)'::regprocedure
    )
  )) > 0
  and position('for update of tt' in lower(
    pg_get_functiondef(
      'public.create_transport_booking_secure(uuid,integer,jsonb)'::regprocedure
    )
  )) > 0,
  'secure booking requires an active account and serializes seat reservations'
);

select ok(
  has_function_privilege(
    'authenticated',
    'public.create_transport_booking_secure(uuid,integer,jsonb)',
    'EXECUTE'
  )
  and not has_function_privilege(
    'anon',
    'public.create_transport_booking_secure(uuid,integer,jsonb)',
    'EXECUTE'
  ),
  'secure booking is executable by authenticated users only'
);

select * from finish();
rollback;
