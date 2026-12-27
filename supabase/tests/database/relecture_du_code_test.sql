begin;
select plan(14);

-- Articles, stock, anciennes réservations : plus d'écriture directe.
select ok(not has_table_privilege('authenticated', 'public.products', 'UPDATE'),
  'a seller cannot edit a product row directly');
select ok(not has_table_privilege('authenticated', 'public.products', 'INSERT'),
  'a seller cannot insert a product row directly');
select ok(not has_table_privilege('authenticated', 'public.inventory', 'UPDATE'),
  'stock is only changed through the server functions');
select ok(not has_table_privilege('authenticated', 'public.service_bookings', 'INSERT'),
  'customers cannot write old service bookings');
select ok(has_table_privilege('authenticated', 'public.products', 'SELECT'),
  'products can still be read');

-- Remboursements : code personnel vérifié par le serveur.
select ok(position('require_recent_code' in pg_get_functiondef('public.admin_approve_refund(uuid)'::regprocedure)) > 0,
  'approving a refund needs the personal code');
select ok(position('require_recent_code' in pg_get_functiondef('public.admin_reject_refund(uuid,text)'::regprocedure)) > 0,
  'rejecting a refund needs the personal code');
select ok(position('require_recent_code' in pg_get_functiondef('public.admin_begin_refund(uuid)'::regprocedure)) > 0,
  'sending a refund needs the personal code');
select ok(position('require_recent_code' in pg_get_functiondef('public.admin_complete_manual_refund(uuid,text)'::regprocedure)) > 0,
  'recording a manual refund needs the personal code');

-- Billets, devis, réservations.
select ok(position('ticket_cancelled' in pg_get_functiondef('public.validate_transport_ticket(uuid)'::regprocedure)) > 0,
  'a cancelled bus ticket is refused');
select ok(position('trip_not_boarding' in pg_get_functiondef('public.validate_transport_ticket(uuid)'::regprocedure)) > 0,
  'a ticket for a cancelled or past trip is refused');
select ok(position('expires_at > now()' in pg_get_functiondef('public.accept_mechanic_quote(uuid)'::regprocedure)) > 0,
  'an expired mechanic quote cannot be accepted');
select ok(position('departure_at > now()' in pg_get_functiondef('public.create_transport_booking_secure(uuid,integer,jsonb)'::regprocedure)) > 0,
  'a bus that already left cannot be booked');
select ok(to_regprocedure('private.relecture_patch(regprocedure,text,text)') is null,
  'the patch helper is removed');

select * from finish();
rollback;
