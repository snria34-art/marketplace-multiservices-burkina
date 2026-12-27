-- Relecture du code (27 déc. 2026)
-- 1. Plus d'écriture directe sur les articles, le stock et les anciennes
--    réservations de service : tout passe par les fonctions du serveur
--    (relecture des articles, journal du stock). L'App n'écrit jamais ces
--    tables directement.
-- 2. Remboursements : le code personnel est vérifié par le serveur.
-- 3. Billets de bus : un billet annulé, ou d'un autre départ, est refusé.
-- 4. Devis mécanicien expiré : refusé.
-- 5. Réservation d'un bus déjà parti : refusée.

-- 1 ------------------------------------------------------------------------
drop policy if exists products_owner_insert on public.products;
drop policy if exists products_owner_update on public.products;
drop policy if exists inventory_owner_update on public.inventory;
drop policy if exists booking_customer_own on public.service_bookings;

revoke insert, update, delete on public.products from anon, authenticated;
revoke insert, update, delete on public.inventory from anon, authenticated;
revoke insert, update, delete on public.service_bookings from anon, authenticated;

drop policy if exists booking_customer_read on public.service_bookings;
create policy booking_customer_read on public.service_bookings
  for select to authenticated
  using (customer_id = (select auth.uid()));

-- Petit outil : remplace un passage précis dans une fonction, et s'arrête
-- si le passage n'est pas trouvé (rien n'est changé à moitié).
create or replace function private.relecture_patch(p_fn regprocedure, p_old text, p_new text)
returns void language plpgsql set search_path = '' as $$
declare v_def text := pg_get_functiondef(p_fn);
begin
  if position(p_old in v_def) = 0 then
    raise exception 'relecture_patch: passage introuvable dans %', p_fn;
  end if;
  execute replace(v_def, p_old, p_new);
end $$;

-- 2 ------------------------------------------------------------------------
select private.relecture_patch('public.admin_approve_refund(uuid)'::regprocedure,
$o$  update public.refunds
  set status='APPROVED'$o$,
$n$  perform private.require_recent_code();

  update public.refunds
  set status='APPROVED'$n$);

select private.relecture_patch('public.admin_reject_refund(uuid,text)'::regprocedure,
$o$  update public.refunds
  set status='REJECTED'$o$,
$n$  perform private.require_recent_code();

  update public.refunds
  set status='REJECTED'$n$);

select private.relecture_patch('public.admin_begin_refund(uuid)'::regprocedure,
$o$  if p_refund_id is null then raise exception 'refund_id_required'; end if;$o$,
$n$  perform private.require_recent_code();
  if p_refund_id is null then raise exception 'refund_id_required'; end if;$n$);

select private.relecture_patch('public.admin_complete_manual_refund(uuid,text)'::regprocedure,
$o$  if nullif(trim(p_provider_reference),'') is null then
    raise exception 'provider_reference_required';$o$,
$n$  perform private.require_recent_code();
  if nullif(trim(p_provider_reference),'') is null then
    raise exception 'provider_reference_required';$n$);

-- 3 ------------------------------------------------------------------------
create or replace function public.validate_transport_ticket(p_ticket_id uuid)
returns boolean
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_user uuid := auth.uid();
  v_booking uuid;
  v_ticket_status text;
  v_trip uuid;
  v_trip_status text;
  v_departure timestamptz;
  v_company uuid;
begin
  if v_user is null then
    raise exception 'not_authenticated' using errcode='42501';
  end if;

  select t.booking_id, t.status
    into v_booking, v_ticket_status
  from public.transport_tickets t
  where t.id = p_ticket_id
  for update;

  if v_booking is null then
    raise exception 'ticket_not_found';
  end if;

  select tb.trip_id
    into v_trip
  from public.transport_bookings tb
  where tb.id = v_booking
    and tb.status in ('PAID','ISSUED');

  if v_trip is null then
    raise exception 'ticket_not_payable';
  end if;

  select tr.company_id, tt.status, tt.departure_at
    into v_company, v_trip_status, v_departure
  from public.transport_trips tt
  join public.transport_routes tr on tr.id = tt.route_id
  where tt.id = v_trip;

  if v_company is null then
    raise exception 'trip_company_not_found';
  end if;

  if not (
    private.is_admin()
    or exists (
      select 1 from public.transport_companies tc
      where tc.id = v_company and tc.owner_user_id = v_user and tc.active = true
    )
    or exists (
      select 1 from public.transport_drivers td
      where td.company_id = v_company and td.user_id = v_user and td.active = true
    )
  ) then
    raise exception 'ticket_validation_not_authorized' using errcode='42501';
  end if;

  -- Déjà scanné : même réponse qu'avant (faux).
  if exists (select 1 from public.transport_checkins where ticket_id = p_ticket_id) then
    return false;
  end if;

  -- Billet annulé ou expiré (départ annulé, remboursé…) : refusé.
  if v_ticket_status is distinct from 'ISSUED' then
    raise exception 'ticket_cancelled';
  end if;

  -- Départ annulé, déjà arrivé, ou d'hier : le billet n'est pas pour ce bus.
  if v_trip_status not in ('SCHEDULED','BOARDING')
     or v_departure < now() - interval '24 hours' then
    raise exception 'trip_not_boarding';
  end if;

  insert into public.transport_checkins(ticket_id, checked_by, method)
  values (p_ticket_id, v_user, 'QR');

  update public.transport_tickets set status = 'CHECKED_IN' where id = p_ticket_id;

  insert into public.transport_boarding_events(ticket_id, actor_id, event_type)
  values (p_ticket_id, v_user, 'CHECKED_IN');

  return true;
end;
$function$;

-- 4 ------------------------------------------------------------------------
select private.relecture_patch('public.accept_mechanic_quote(uuid)'::regprocedure,
$o$  where q.id = p_quote_id
    and q.status = 'PENDING'
  for update;$o$,
$n$  where q.id = p_quote_id
    and q.status = 'PENDING'
    and (q.expires_at is null or q.expires_at > now())
  for update;$n$);

-- 5 ------------------------------------------------------------------------
select private.relecture_patch('public.create_transport_booking_secure(uuid,integer,jsonb)'::regprocedure,
$o$  where tt.id = p_trip_id
    and tt.status = 'SCHEDULED'
  for update;$o$,
$n$  where tt.id = p_trip_id
    and tt.status = 'SCHEDULED'
    and tt.departure_at > now()
  for update;$n$);

drop function private.relecture_patch(regprocedure, text, text);
