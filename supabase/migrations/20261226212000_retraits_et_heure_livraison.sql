-- Retraits vendeurs et heure de livraison souhaitée (26 déc. 2026).
--
-- 1. Retraits vendeurs : l'équipe voit les demandes de versement et note
--    elle-même ce qui a été payé hors de l'App (Orange Money, Wave, Moov).
--    Aucun argent n'est envoyé par l'App : on enregistre seulement.
--    • admin_list_seller_payouts(p_status) : liste pour l'écran de l'équipe ;
--    • seller_payouts.failure_reason : le vendeur voit pourquoi un versement
--      a échoué ;
--    • admin_mark_seller_payout_failed exige un motif et le garde ;
--    • le vendeur est prévenu quand son versement est payé ou échoue.
-- 2. Le livreur voit l'heure de livraison choisie par le client
--    (orders.requested_delivery_at) dans ses missions et dans les missions
--    disponibles.

-- ---------------------------------------------------------------------------
-- 1. Retraits vendeurs
-- ---------------------------------------------------------------------------
alter table public.seller_payouts add column if not exists failure_reason text;

create or replace function public.admin_list_seller_payouts(p_status text default null)
returns table(
  payout_id uuid,
  seller_id uuid,
  shop_name text,
  business_name text,
  seller_name text,
  phone text,
  amount numeric,
  currency text,
  provider text,
  provider_reference text,
  status text,
  failure_reason text,
  requested_at timestamptz,
  paid_at timestamptz
)
language plpgsql
stable
security definer
set search_path to 'pg_catalog', 'public'
as $$
declare
  v_status text := nullif(upper(trim(coalesce(p_status, ''))), '');
begin
  perform private.require_active_account();
  if not private.is_owner() then
    raise exception 'admin_access_required' using errcode = '42501';
  end if;
  if v_status is not null and v_status not in ('PENDING', 'PAID', 'FAILED') then
    raise exception 'payout_status_invalid';
  end if;

  return query
  select sp.id, sp.seller_id, sh.name, s.business_name,
    nullif(trim(coalesce(pr.display_name,
      concat_ws(' ', pr.first_name, pr.last_name))), ''),
    coalesce(nullif(trim(s.business_phone), ''), nullif(trim(sh.phone), ''),
             nullif(trim(pr.phone), '')),
    sp.amount, sp.currency, sp.provider, sp.provider_reference, sp.status,
    sp.failure_reason, sp.requested_at, sp.paid_at
  from public.seller_payouts sp
  join public.sellers s on s.id = sp.seller_id
  left join public.profiles pr on pr.id = s.user_id
  left join lateral (
    select x.name, x.phone from public.shops x
    where x.seller_id = s.id
    order by x.created_at
    limit 1
  ) sh on true
  where v_status is null or sp.status = v_status
  -- Les demandes en attente d'abord, de la plus ancienne à la plus récente.
  order by case when sp.status = 'PENDING' then 0 else 1 end,
    case when sp.status = 'PENDING' then sp.requested_at end asc,
    sp.requested_at desc
  limit 300;
end;
$$;

revoke all on function public.admin_list_seller_payouts(text) from public, anon;
grant execute on function public.admin_list_seller_payouts(text) to authenticated, service_role;

-- Versement noté payé : mêmes contrôles qu'avant, et le vendeur est prévenu.
create or replace function public.admin_mark_seller_payout_paid(p_payout_id uuid, p_provider_reference text)
returns boolean
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $$
declare
  v_payout public.seller_payouts%rowtype;
  v_user uuid;
begin
  if not private.is_owner() then
    raise exception 'admin_access_required' using errcode='42501';
  end if;

  if p_payout_id is null or nullif(trim(p_provider_reference), '') is null then
    raise exception 'payout_reference_required';
  end if;

  if length(trim(p_provider_reference)) > 200 then
    raise exception 'payout_reference_too_long';
  end if;

  select *
    into v_payout
  from public.seller_payouts
  where id = p_payout_id
  for update;

  if not found then
    raise exception 'payout_not_found';
  end if;

  if v_payout.status = 'PAID' then
    return true;
  end if;

  if v_payout.status <> 'PENDING' then
    raise exception 'payout_not_pending';
  end if;

  update public.seller_payouts
  set status = 'PAID',
      provider_reference = trim(p_provider_reference),
      paid_at = now()
  where id = p_payout_id;

  insert into public.admin_change_log(
    actor_id, entity_type, entity_id, action, after_data
  )
  values(
    auth.uid(),
    'seller_payout',
    p_payout_id,
    'PAID',
    jsonb_build_object(
      'provider_reference', trim(p_provider_reference),
      'amount', v_payout.amount,
      'currency', v_payout.currency
    )
  );

  select s.user_id into v_user from public.sellers s where s.id = v_payout.seller_id;
  if v_user is not null then
    insert into public.notifications(user_id, type, title, body, data)
    values (v_user, 'payout_paid', 'Versement payé',
      'Votre demande de versement de ' || private.format_amount(v_payout.amount) || ' FCFA a été payée.',
      jsonb_build_object('payout_id', p_payout_id, 'seller', true));
  end if;

  return true;
end;
$$;

-- Versement noté échoué : motif obligatoire, gardé pour le vendeur ; l'argent
-- revient sur son solde (comme avant).
create or replace function public.admin_mark_seller_payout_failed(p_payout_id uuid, p_reason text)
returns boolean
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $$
declare
  v_payout public.seller_payouts%rowtype;
  v_reason text := left(nullif(trim(coalesce(p_reason, '')), ''), 500);
  v_user uuid;
begin
  if not private.is_owner() then
    raise exception 'admin_access_required' using errcode='42501';
  end if;

  select *
    into v_payout
  from public.seller_payouts
  where id = p_payout_id
  for update;

  if not found then
    raise exception 'payout_not_found';
  end if;

  if v_payout.status = 'FAILED' then
    return true;
  end if;

  if v_payout.status <> 'PENDING' then
    raise exception 'payout_not_pending';
  end if;

  if v_reason is null then
    raise exception 'payout_reason_required';
  end if;

  update public.seller_payouts
  set status = 'FAILED',
      failure_reason = v_reason
  where id = p_payout_id;

  insert into public.seller_ledger(
    seller_id,
    entry_type,
    amount,
    currency,
    reference_id
  )
  values(
    v_payout.seller_id,
    'PAYOUT_REVERSAL',
    v_payout.amount,
    'XOF',
    p_payout_id
  );

  insert into public.admin_change_log(
    actor_id, entity_type, entity_id, action, after_data
  )
  values(
    auth.uid(),
    'seller_payout',
    p_payout_id,
    'FAILED',
    jsonb_build_object(
      'reason', v_reason,
      'amount', v_payout.amount,
      'currency', v_payout.currency
    )
  );

  select s.user_id into v_user from public.sellers s where s.id = v_payout.seller_id;
  if v_user is not null then
    insert into public.notifications(user_id, type, title, body, data)
    values (v_user, 'payout_failed', 'Versement échoué',
      'Votre demande de versement de ' || private.format_amount(v_payout.amount)
        || ' FCFA n’a pas pu être payée : ' || v_reason || '. Le montant revient sur votre solde.',
      jsonb_build_object('payout_id', p_payout_id, 'seller', true));
  end if;

  return true;
end;
$$;

revoke all on function public.admin_mark_seller_payout_paid(uuid, text) from public, anon;
revoke all on function public.admin_mark_seller_payout_failed(uuid, text) from public, anon;
grant execute on function public.admin_mark_seller_payout_paid(uuid, text) to authenticated, service_role;
grant execute on function public.admin_mark_seller_payout_failed(uuid, text) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 2. Heure de livraison souhaitée, vue par le livreur
-- ---------------------------------------------------------------------------
-- Le type de retour change : on supprime puis on recrée, mêmes paramètres
-- (aucun) et mêmes droits qu'avant.
drop function if exists public.get_courier_assignments();
create function public.get_courier_assignments()
returns table(
  assignment_id uuid, package_id uuid, status delivery_status, assigned_at timestamp with time zone,
  shop_name text, shop_address text, shop_phone text, recipient_name text, recipient_phone text,
  delivery_address_line text, delivery_city text, delivery_latitude text, delivery_longitude text,
  shop_latitude text, shop_longitude text, delivery_sector text, delivery_province text, delivery_region text,
  issue_reason text, issue_at timestamp with time zone, issue_resolution text, issue_note text,
  courier_gain numeric, requested_delivery_at timestamp with time zone
)
language plpgsql
stable
security definer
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
    o.delivery_address->>'sector', o.delivery_address->>'province', o.delivery_address->>'region',
    i.reason, i.created_at, i.resolution, i.handled_note,
    private.package_courier_gain(da.package_id),
    o.requested_delivery_at
  from public.delivery_assignments da
  join public.order_packages op on op.id = da.package_id
  join public.order_groups og on og.id = op.order_group_id
  join public.shops sh on sh.id = og.shop_id
  join public.orders o on o.id = og.order_id
  left join lateral (
    select di.reason, di.created_at, di.resolution, di.handled_note
    from public.delivery_incidents di
    where di.package_id = da.package_id and di.courier_id = da.courier_id
      and di.created_at >= da.assigned_at
    order by di.created_at desc
    limit 1
  ) i on true
  where da.courier_id=v_user
    and da.status in ('ASSIGNED','ACCEPTED','PICKED_UP','IN_TRANSIT')
    and op.status in ('READY_FOR_PICKUP','PICKED_UP','IN_TRANSIT')
    and op.relay_dropped_at is null
    and og.status <> 'CANCELLED'
    and o.status not in ('CANCELLED','REFUNDED')
  order by da.assigned_at desc;
end;
$function$;

revoke all on function public.get_courier_assignments() from public, anon;
grant execute on function public.get_courier_assignments() to authenticated, service_role;

drop function if exists public.courier_available_packages();
create function public.courier_available_packages()
returns table(
  package_id uuid, shop_name text, shop_address text, city text, delivery_fee numeric,
  ready_since timestamp with time zone, shop_latitude double precision, shop_longitude double precision,
  delivery_latitude double precision, delivery_longitude double precision, delivery_sector text,
  delivery_province text, delivery_region text, zone_rank integer, courier_gain numeric,
  requested_delivery_at timestamp with time zone
)
language plpgsql
stable
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_zone text;
begin
  perform private.require_active_account();
  if not private.has_role('COURIER'::public.user_role) then raise exception 'courier_role_required' using errcode = '42501'; end if;
  if not coalesce((select ca.available from public.courier_applications ca where ca.user_id = (select auth.uid())), true) then return; end if;
  select ca.zone into v_zone from public.courier_applications ca where ca.user_id = (select auth.uid());
  return query select op.id, sh.name, sh.address, o.delivery_address->>'city', o.delivery_fee, op.updated_at,
    case when sh.location is null then null else st_y(sh.location::geometry) end,
    case when sh.location is null then null else st_x(sh.location::geometry) end,
    case when (o.delivery_address->>'latitude') ~ '^-?[0-9]+(\.[0-9]+)?$' then (o.delivery_address->>'latitude')::double precision end,
    case when (o.delivery_address->>'longitude') ~ '^-?[0-9]+(\.[0-9]+)?$' then (o.delivery_address->>'longitude')::double precision end,
    o.delivery_address->>'sector', o.delivery_address->>'province', o.delivery_address->>'region',
    private.courier_zone_rank(v_zone, o.delivery_address),
    private.package_courier_gain(op.id),
    o.requested_delivery_at
  from public.order_packages op
  join public.order_groups og on og.id = op.order_group_id and og.status = 'READY_FOR_PICKUP'
  join public.orders o on o.id = og.order_id
  join public.shops sh on sh.id = og.shop_id
  where op.status in ('CREATED','READY_FOR_PICKUP')
    and not private.cod_unconfirmed(o.id)
    and not exists (select 1 from public.delivery_assignments da where da.package_id = op.id and da.status not in ('CANCELLED','DELIVERED'))
  order by private.courier_zone_rank(v_zone, o.delivery_address) desc, op.updated_at
  limit 50;
end $function$;

revoke all on function public.courier_available_packages() from public, anon;
grant execute on function public.courier_available_packages() to authenticated, service_role;
