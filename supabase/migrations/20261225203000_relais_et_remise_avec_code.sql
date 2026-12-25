-- Point relais : le dépôt du livreur attend la confirmation du relais ;
-- encaissement noté au nom de l'opérateur du relais.
-- Fin de course (colis, course au marché, course d'entreprise) : code de
-- remise à 4 chiffres exigé, comme le code QR des commandes.

-- =============================================================================
-- 1. Point relais
-- =============================================================================

-- Dépôt fait par le livreur, en attente de la confirmation du relais.
-- relay_received_at garde son sens : colis reçu (confirmé) par le relais.
alter table public.order_packages add column if not exists relay_dropped_at timestamptz;

-- 1a. Le livreur dépose : le colis attend la confirmation du relais.
--     Plus de mission « livrée » ni de gain à ce moment-là.
create or replace function public.courier_drop_at_relay(p_package_id uuid)
 returns uuid
 language plpgsql
 security definer
 set search_path to 'pg_catalog', 'public'
as $function$
declare v_user uuid := (select auth.uid()); v_operator uuid; v_ref text;
begin
  perform private.require_active_account();
  if not private.has_role('COURIER'::public.user_role) then raise exception 'courier_role_required' using errcode = '42501'; end if;
  perform 1 from public.order_packages
   where id = p_package_id and pickup_point_id is not null
     and status::text = 'IN_TRANSIT' and relay_received_at is null and relay_dropped_at is null
   for update;
  if not found then
    raise exception 'relay_drop_not_allowed';
  end if;
  if not exists (select 1 from public.delivery_evidence de
                 join public.delivery_assignments da on da.id = de.assignment_id
                 where de.package_id = p_package_id and de.courier_id = v_user and de.evidence_type = 'DELIVERY'
                   and de.media_type = 'IMAGE' and da.courier_id = v_user and da.package_id = p_package_id
                   and da.status::text = 'IN_TRANSIT') then
    raise exception 'delivery_photo_required';
  end if;
  update public.order_packages set relay_dropped_at = now(), updated_at = now() where id = p_package_id;
  select pp.operator_user_id, public.order_ref(o.order_number) into v_operator, v_ref
    from public.order_packages op
    join public.pickup_points pp on pp.id = op.pickup_point_id
    join public.order_groups og on og.id = op.order_group_id
    join public.orders o on o.id = og.order_id
   where op.id = p_package_id;
  perform private.vertical_notify(v_operator, 'relay_drop_to_confirm', 'Colis déposé : confirmez la réception',
    'Commande ' || coalesce(v_ref, '') || ' : vérifiez le colis puis confirmez la réception.', '/relais',
    jsonb_build_object('package_id', p_package_id));
  return p_package_id;
end $function$;

revoke all on function public.courier_drop_at_relay(uuid) from public, anon;
grant execute on function public.courier_drop_at_relay(uuid) to authenticated, service_role;

-- 1b. L'opérateur du relais confirme : la mission du livreur est close (gain
--     enregistré par trg_record_courier_earning) et le client est prévenu.
create or replace function public.relay_confirm_received(p_package_id uuid)
 returns uuid
 language plpgsql
 security definer
 set search_path to 'pg_catalog', 'public'
as $function$
declare v_user uuid := (select auth.uid()); v_customer uuid; v_ref text; v_courier uuid;
begin
  perform private.require_active_account();
  if v_user is null then raise exception 'not_authenticated' using errcode = '42501'; end if;
  perform 1
    from public.order_packages op
    join public.pickup_points pp on pp.id = op.pickup_point_id
   where op.id = p_package_id and pp.operator_user_id = v_user and pp.active
     and op.relay_dropped_at is not null and op.relay_received_at is null and op.relay_collected_at is null
     and op.status::text = 'IN_TRANSIT'
   for update of op;
  if not found then
    raise exception 'relay_confirm_not_allowed';
  end if;

  update public.order_packages set relay_received_at = now(), updated_at = now() where id = p_package_id;
  select da.courier_id into v_courier from public.delivery_assignments da
   where da.package_id = p_package_id and da.status::text = 'IN_TRANSIT'
   order by da.assigned_at desc limit 1;
  update public.delivery_assignments set status = 'DELIVERED', completed_at = now()
   where package_id = p_package_id and status::text = 'IN_TRANSIT';

  select o.customer_id, public.order_ref(o.order_number) into v_customer, v_ref
    from public.order_packages op join public.order_groups og on og.id = op.order_group_id
    join public.orders o on o.id = og.order_id where op.id = p_package_id;
  insert into public.notifications(user_id, type, title, body, data)
  values (v_customer, 'relay_ready', 'Votre colis est au point relais',
          'Commande ' || v_ref || ' : présentez votre code de livraison au point relais.',
          jsonb_build_object('package_id', p_package_id));
  perform private.vertical_notify(v_courier, 'relay_drop_confirmed', 'Dépôt confirmé',
    'Commande ' || coalesce(v_ref, '') || ' : le point relais a confirmé la réception. Votre gain est enregistré.',
    '/courier', jsonb_build_object('package_id', p_package_id));
  return p_package_id;
end $function$;

revoke all on function public.relay_confirm_received(uuid) from public, anon;
grant execute on function public.relay_confirm_received(uuid) to authenticated, service_role;

-- 1c. Le relais refuse le colis : la mission reste au livreur, l'équipe est prévenue.
create or replace function public.relay_refuse_package(p_package_id uuid, p_reason text default null)
 returns uuid
 language plpgsql
 security definer
 set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_user uuid := (select auth.uid());
  v_reason text := nullif(left(trim(coalesce(p_reason, '')), 300), '');
  v_ref text;
  v_point text;
  v_courier uuid;
begin
  perform private.require_active_account();
  if v_user is null then raise exception 'not_authenticated' using errcode = '42501'; end if;
  perform 1
    from public.order_packages op
    join public.pickup_points pp on pp.id = op.pickup_point_id
   where op.id = p_package_id and pp.operator_user_id = v_user and pp.active
     and op.relay_dropped_at is not null and op.relay_received_at is null and op.relay_collected_at is null
     and op.status::text = 'IN_TRANSIT'
   for update of op;
  if not found then
    raise exception 'relay_refuse_not_allowed';
  end if;

  update public.order_packages set relay_dropped_at = null, updated_at = now() where id = p_package_id;
  select da.courier_id into v_courier from public.delivery_assignments da
   where da.package_id = p_package_id and da.status::text = 'IN_TRANSIT'
   order by da.assigned_at desc limit 1;
  select public.order_ref(o.order_number), pp.name into v_ref, v_point
    from public.order_packages op
    join public.pickup_points pp on pp.id = op.pickup_point_id
    join public.order_groups og on og.id = op.order_group_id
    join public.orders o on o.id = og.order_id
   where op.id = p_package_id;

  perform private.vertical_notify(v_courier, 'relay_refused', 'Le point relais a refusé le colis',
    'Commande ' || coalesce(v_ref, '') || ' : reprenez le colis au point relais ' || coalesce(v_point, '') || '.'
      || coalesce(' Motif : ' || v_reason, ''),
    '/courier', jsonb_build_object('package_id', p_package_id));
  insert into public.notifications(user_id, type, title, body, data)
  select au.user_id, 'admin_relay_refused', 'Point relais : colis refusé',
         'Commande ' || coalesce(v_ref, '') || ' refusée par le point relais ' || coalesce(v_point, '') || '.'
           || coalesce(' Motif : ' || v_reason, ''),
         jsonb_build_object('type', 'admin_relay_refused', 'package_id', p_package_id, 'courier_id', v_courier)
    from public.admin_users au where au.active;
  return p_package_id;
end $function$;

revoke all on function public.relay_refuse_package(uuid, text) from public, anon;
grant execute on function public.relay_refuse_package(uuid, text) to authenticated, service_role;

-- 1d. Écran du relais : colis déposés à confirmer et montant à encaisser.
create or replace function public.my_relay_packages()
 returns jsonb
 language plpgsql
 stable security definer
 set search_path to 'pg_catalog', 'public'
as $function$
declare v_user uuid := (select auth.uid()); v_point public.pickup_points%rowtype;
begin
  perform private.require_active_account();
  select * into v_point from public.pickup_points where operator_user_id = v_user and active limit 1;
  if not found then raise exception 'not_relay_operator' using errcode = '42501'; end if;
  return jsonb_build_object(
    'point', jsonb_build_object('id', v_point.id, 'name', v_point.name, 'address', v_point.address),
    'packages', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', op.id, 'order_ref', public.order_ref(o.order_number), 'shop', sh.name,
        'status', op.status, 'dropped_at', op.relay_dropped_at,
        'received_at', op.relay_received_at, 'collected_at', op.relay_collected_at,
        'cash_to_collect', case when op.relay_collected_at is null then
          (select sum(pa.amount) from public.payments pa
            where pa.order_id = o.id and pa.provider = 'CASH_ON_DELIVERY' and pa.status = 'PROCESSING') end)
        order by coalesce(op.relay_received_at, op.relay_dropped_at, op.created_at) desc)
      from public.order_packages op
      join public.order_groups og on og.id = op.order_group_id
      join public.orders o on o.id = og.order_id
      join public.shops sh on sh.id = og.shop_id
      where op.pickup_point_id = v_point.id
        and (op.relay_collected_at is null or op.relay_collected_at > now() - interval '7 days')
        and op.status::text not in ('CANCELLED')), '[]'::jsonb));
end $function$;

-- Savoir si le compte tient un point relais (ligne dans Paramètres).
create or replace function public.my_relay_point()
 returns jsonb
 language plpgsql
 stable security definer
 set search_path to 'pg_catalog', 'public'
as $function$
declare v_user uuid := (select auth.uid()); v jsonb;
begin
  perform private.require_active_account();
  if v_user is null then return null; end if;
  select jsonb_build_object('id', pp.id, 'name', pp.name) into v
    from public.pickup_points pp where pp.operator_user_id = v_user and pp.active limit 1;
  return v;
end $function$;

revoke all on function public.my_relay_point() from public, anon;
grant execute on function public.my_relay_point() to authenticated, service_role;

-- 1e. Le livreur ne voit plus dans ses missions en cours un colis déposé au
--     relais en attente de confirmation (il revient si le relais refuse).
create or replace function public.get_courier_assignments()
 returns table(assignment_id uuid, package_id uuid, status delivery_status, assigned_at timestamp with time zone, shop_name text, shop_address text, shop_phone text, recipient_name text, recipient_phone text, delivery_address_line text, delivery_city text, delivery_latitude text, delivery_longitude text, shop_latitude text, shop_longitude text, delivery_sector text, delivery_province text, delivery_region text, issue_reason text, issue_at timestamp with time zone, issue_resolution text, issue_note text, courier_gain numeric)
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
    o.delivery_address->>'sector', o.delivery_address->>'province', o.delivery_address->>'region',
    i.reason, i.created_at, i.resolution, i.handled_note,
    private.package_courier_gain(da.package_id)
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

-- 1f. Paiement à la livraison : au relais, c'est l'opérateur qui encaisse.
create or replace function private.settle_cash_on_delivery()
 returns trigger
 language plpgsql
 security definer
 set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_courier uuid;
  v_point uuid;
  v_operator uuid;
begin
  if old.status is not distinct from new.status then return null; end if;
  if new.status = 'DELIVERED' then
    -- Colis remis au point relais : l'argent est encaissé par son opérateur.
    select pp.id, pp.operator_user_id into v_point, v_operator
      from public.order_packages op
      join public.order_groups og on og.id = op.order_group_id
      join public.pickup_points pp on pp.id = op.pickup_point_id
     where og.order_id = new.id and op.relay_collected_at is not null
     order by op.relay_collected_at desc limit 1;
    if v_point is null then
      select da.courier_id into v_courier
        from public.delivery_assignments da
        join public.order_packages op on op.id = da.package_id
        join public.order_groups og on og.id = op.order_group_id
       where og.order_id = new.id and da.status::text not in ('CANCELLED')
       order by da.completed_at desc nulls last limit 1;
    end if;
    update public.payments
       set status = 'SUCCEEDED', updated_at = now(),
           metadata = coalesce(metadata, '{}'::jsonb)
             || jsonb_build_object('collected_at', now(),
                                   'collected_by', case when v_point is not null then v_operator else v_courier end)
             || case when v_point is not null then jsonb_build_object('collected_at_relay', v_point)
                     else '{}'::jsonb end
     where order_id = new.id and provider = 'CASH_ON_DELIVERY' and status = 'PROCESSING';
  elsif new.status = 'CANCELLED' then
    update public.payments set status = 'CANCELLED', updated_at = now()
     where order_id = new.id and provider = 'CASH_ON_DELIVERY' and status = 'PROCESSING';
  end if;
  return null;
end;
$function$;

-- 1g. Le livreur n'a rien à encaisser pour un colis déposé au relais.
create or replace function public.courier_cash_to_collect(p_package_ids uuid[])
 returns jsonb
 language plpgsql
 stable security definer
 set search_path to 'pg_catalog', 'public'
as $function$
declare v_user uuid := (select auth.uid());
begin
  perform private.require_active_account();
  return coalesce((select jsonb_object_agg(op.id::text, pa.amount)
    from public.order_packages op
    join public.order_groups og on og.id = op.order_group_id
    join public.payments pa on pa.order_id = og.order_id
      and pa.provider = 'CASH_ON_DELIVERY' and pa.status = 'PROCESSING'
    where op.id = any(coalesce(p_package_ids, '{}'))
      and op.pickup_point_id is null
      and exists (select 1 from public.delivery_assignments da
                  where da.package_id = op.id and da.courier_id = v_user)), '{}'::jsonb);
end;
$function$;

-- =============================================================================
-- 2. Code de remise à 4 chiffres (colis, course au marché, course d'entreprise)
-- =============================================================================

-- Le client doit pouvoir revoir son code à tout moment (et l'expéditeur le
-- transmettre au destinataire) : le code est gardé dans le schéma privé,
-- illisible par l'app. Sur 4 chiffres, une empreinte seule ne protégerait rien
-- (10 000 possibilités) : la protection vient de ce schéma et de la limite de
-- 5 essais faux (blocage 30 minutes).
create table if not exists private.handover_codes (
  source_type text not null check (source_type in ('PARCEL', 'MARKET_ERRAND', 'COMPANY_ORDER')),
  source_id uuid not null,
  code text not null check (code ~ '^[0-9]{4}$'),
  failures integer not null default 0,
  locked_until timestamptz,
  used_at timestamptz,
  created_at timestamptz not null default now(),
  primary key (source_type, source_id)
);
alter table private.handover_codes enable row level security;
revoke all on table private.handover_codes from public, anon, authenticated;

create or replace function private.random_four_digits()
 returns text
 language sql
 set search_path to 'pg_catalog', 'extensions'
as $function$
  select lpad(((('x' || encode(extensions.gen_random_bytes(4), 'hex'))::bit(32)::bigint) % 10000)::text, 4, '0');
$function$;
revoke all on function private.random_four_digits() from public, anon, authenticated;

create or replace function private.issue_handover_code(p_type text, p_id uuid)
 returns void
 language plpgsql
 security definer
 set search_path to 'pg_catalog', 'public'
as $function$
begin
  if p_id is null then return; end if;
  insert into private.handover_codes(source_type, source_id, code)
  values (p_type, p_id, private.random_four_digits())
  on conflict (source_type, source_id) do nothing;
end $function$;
revoke all on function private.issue_handover_code(text, uuid) from public, anon, authenticated;

-- true : bon code. false : code faux (essai compté ; 5 faux = blocage 30 min).
-- Ne lève pas d'erreur sur un code faux, pour que l'essai reste compté.
create or replace function private.check_handover_code(p_type text, p_id uuid, p_code text)
 returns boolean
 language plpgsql
 security definer
 set search_path to 'pg_catalog', 'public'
as $function$
declare v private.handover_codes%rowtype;
begin
  select * into v from private.handover_codes
   where source_type = p_type and source_id = p_id for update;
  if not found then
    -- Course commencée avant les codes : on en crée un, que le client voit tout de suite.
    perform private.issue_handover_code(p_type, p_id);
    return false;
  end if;

  if v.locked_until is not null and v.locked_until > now() then
    raise exception 'code_attempts_locked'
      using hint = 'Trop d''essais. Réessayez après ' || to_char(v.locked_until at time zone 'UTC', 'HH24:MI') || ' UTC.';
  end if;

  if coalesce(trim(p_code), '') = v.code then
    update private.handover_codes set failures = 0, locked_until = null, used_at = now()
     where source_type = p_type and source_id = p_id;
    return true;
  end if;

  update private.handover_codes
     set failures = case when locked_until is not null and locked_until <= now() then 1 else failures + 1 end,
         locked_until = case when locked_until is not null and locked_until <= now() then null else locked_until end
   where source_type = p_type and source_id = p_id
  returning * into v;

  if v.failures >= 5 then
    update private.handover_codes set locked_until = now() + interval '30 minutes'
     where source_type = p_type and source_id = p_id;
    insert into public.notifications(user_id, type, title, body, data)
    select au.user_id, 'admin_handover_code_locked', 'Code de remise : trop d''essais',
           case p_type when 'PARCEL' then 'Le code de remise d''un colis'
                       when 'MARKET_ERRAND' then 'Le code de remise d''une course au marché'
                       else 'Le code de remise d''une course d''entreprise' end
           || ' a été bloqué après 5 essais faux.',
           jsonb_build_object('type', 'admin_handover_code_locked', 'source_type', p_type,
                              'source_id', p_id, 'actor_id', (select auth.uid()))
      from public.admin_users au where au.active;
  end if;
  return false;
end $function$;
revoke all on function private.check_handover_code(text, uuid, text) from public, anon, authenticated;

-- Code créé dès qu'un transporteur / agent / livreur prend la course.
create or replace function private.ensure_handover_code()
 returns trigger
 language plpgsql
 security definer
 set search_path to 'pg_catalog', 'public'
as $function$
begin
  if tg_table_name = 'parcels' then
    if new.status in ('READY', 'PICKED_UP', 'IN_TRANSIT') then
      perform private.issue_handover_code('PARCEL', new.id);
    end if;
  elsif tg_table_name = 'market_errands' then
    if new.status in ('ACCEPTED', 'BOUGHT', 'PICKED_UP') then
      perform private.issue_handover_code('MARKET_ERRAND', new.id);
    end if;
  elsif tg_table_name = 'company_delivery_orders' then
    if new.status in ('ASSIGNED', 'ACCEPTED', 'PICKED_UP') then
      perform private.issue_handover_code('COMPANY_ORDER', new.id);
    end if;
  end if;
  return null;
end $function$;
revoke all on function private.ensure_handover_code() from public, anon, authenticated;

drop trigger if exists trg_handover_code on public.parcels;
create trigger trg_handover_code after insert or update of status on public.parcels
  for each row execute function private.ensure_handover_code();
drop trigger if exists trg_handover_code on public.market_errands;
create trigger trg_handover_code after insert or update of status on public.market_errands
  for each row execute function private.ensure_handover_code();
drop trigger if exists trg_handover_code on public.company_delivery_orders;
create trigger trg_handover_code after insert or update of status on public.company_delivery_orders
  for each row execute function private.ensure_handover_code();

-- Courses déjà en route : un code pour chacune.
insert into private.handover_codes(source_type, source_id, code)
select 'PARCEL', p.id, private.random_four_digits() from public.parcels p
 where p.status in ('READY', 'PICKED_UP', 'IN_TRANSIT')
on conflict (source_type, source_id) do nothing;
insert into private.handover_codes(source_type, source_id, code)
select 'MARKET_ERRAND', e.id, private.random_four_digits() from public.market_errands e
 where e.status in ('ACCEPTED', 'BOUGHT', 'PICKED_UP')
on conflict (source_type, source_id) do nothing;
insert into private.handover_codes(source_type, source_id, code)
select 'COMPANY_ORDER', o.id, private.random_four_digits() from public.company_delivery_orders o
 where o.status in ('ASSIGNED', 'ACCEPTED', 'PICKED_UP')
on conflict (source_type, source_id) do nothing;

-- Le client (l'expéditeur d'un colis, l'entreprise pour sa course) voit son code
-- tant que la course est en route. null sinon.
create or replace function public.my_handover_code(p_type text, p_id uuid)
 returns text
 language plpgsql
 security definer
 set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_user uuid := (select auth.uid());
  v_type text := upper(trim(coalesce(p_type, '')));
  v_ok boolean;
  v_code text;
begin
  perform private.require_active_account();
  if v_user is null then raise exception 'not_authenticated' using errcode = '42501'; end if;
  if v_type = 'PARCEL' then
    select true into v_ok from public.parcels
     where id = p_id and sender_id = v_user and status in ('READY', 'PICKED_UP', 'IN_TRANSIT');
  elsif v_type = 'MARKET_ERRAND' then
    select true into v_ok from public.market_errands
     where id = p_id and customer_id = v_user and status in ('ACCEPTED', 'BOUGHT', 'PICKED_UP');
  elsif v_type = 'COMPANY_ORDER' then
    select true into v_ok from public.company_delivery_orders o
      join public.delivery_companies c on c.id = o.company_id
     where o.id = p_id and c.owner_id = v_user and c.status = 'APPROVED'
       and o.status in ('ASSIGNED', 'ACCEPTED', 'PICKED_UP');
  else
    raise exception 'kind_invalid';
  end if;
  if not coalesce(v_ok, false) then return null; end if;
  perform private.issue_handover_code(v_type, p_id);
  select code into v_code from private.handover_codes where source_type = v_type and source_id = p_id;
  return v_code;
end $function$;
revoke all on function public.my_handover_code(text, uuid) from public, anon;
grant execute on function public.my_handover_code(text, uuid) to authenticated, service_role;

-- 2a. Colis : « livré » exige le code du destinataire. Renvoie false si le code est faux.
drop function if exists public.agent_update_parcel(uuid, text, double precision, double precision);
create or replace function public.agent_update_parcel(p_parcel_id uuid, p_status text,
  p_latitude double precision default null, p_longitude double precision default null, p_code text default null)
 returns boolean
 language plpgsql
 security definer
 set search_path to 'pg_catalog', 'public'
as $function$
declare p public.parcels%rowtype; v_status text := upper(trim(coalesce(p_status, '')));
begin
  perform private.require_transport_agent('PARCEL');
  select * into p from public.parcels where id = p_parcel_id for update;
  if not found or p.carrier_provider_id is distinct from private.my_provider_id() then
    raise exception 'not_authorized' using errcode = '42501';
  end if;
  if v_status = 'RELEASE' then
    if p.status <> 'READY' then raise exception 'status_invalid'; end if;
    update public.parcels set status = 'CREATED', carrier_provider_id = null, updated_at = now() where id = p.id;
    insert into public.parcel_events(parcel_id, actor_id, status, metadata)
    values (p.id, (select auth.uid()), 'CREATED', jsonb_build_object('event', 'carrier_released'));
    perform private.notify_transport_agents('PARCEL', coalesce(p.pickup_address->>'label', ''), 'Colis de nouveau disponible',
      coalesce(p.pickup_address->>'label', 'Départ') || ' → ' || coalesce(p.delivery_address->>'label', 'Arrivée') || '.',
      jsonb_build_object('parcel_id', p.id::text));
    return true;
  end if;
  if not ((p.status = 'READY' and v_status = 'PICKED_UP')
       or (p.status = 'PICKED_UP' and v_status = 'IN_TRANSIT')
       or (p.status in ('PICKED_UP', 'IN_TRANSIT') and v_status in ('DELIVERED', 'RETURNED'))) then
    raise exception 'status_invalid';
  end if;
  -- Le destinataire donne le code à 4 chiffres reçu de l'expéditeur.
  -- (deux « if » : SQL ne garantit pas l'ordre d'un « and », un faux essai
  --  ne doit jamais être compté pour « Rapporté »).
  if v_status = 'DELIVERED' then
    if not private.check_handover_code('PARCEL', p.id, p_code) then
      return false;
    end if;
  end if;
  update public.parcels set status = v_status, updated_at = now() where id = p.id;
  insert into public.parcel_events(parcel_id, actor_id, status, latitude, longitude, metadata)
  values (p.id, (select auth.uid()), v_status, p_latitude, p_longitude,
          case when v_status = 'DELIVERED' then jsonb_build_object('proof', 'CODE') else '{}'::jsonb end);
  if v_status = 'DELIVERED' then
    perform private.record_agent_earning((select auth.uid()), 'PARCEL', 'parcel', p.id, coalesce(p.fee, 0));
  end if;
  perform private.vertical_notify(p.sender_id, 'parcel_update',
    case v_status when 'PICKED_UP' then 'Colis récupéré' when 'IN_TRANSIT' then 'Colis en route'
                  when 'DELIVERED' then 'Colis livré' else 'Colis rapporté' end,
    'Colis ' || p.tracking_code || ' : ' ||
      case v_status when 'PICKED_UP' then 'le transporteur l’a récupéré.' when 'IN_TRANSIT' then 'en route.'
                    when 'DELIVERED' then 'remis au destinataire.' else 'rapporté au point de départ.' end,
    '/mes-transports', jsonb_build_object('parcel_id', p.id::text));
  return true;
end $function$;
revoke all on function public.agent_update_parcel(uuid, text, double precision, double precision, text) from public, anon;
grant execute on function public.agent_update_parcel(uuid, text, double precision, double precision, text) to authenticated, service_role;

-- 2b. Course au marché : « livré » exige le code du client. Renvoie false si le code est faux.
drop function if exists public.courier_market_update(uuid, text);
create or replace function public.courier_market_update(p_errand_id uuid, p_status text, p_code text default null)
 returns boolean
 language plpgsql
 security definer
 set search_path to 'pg_catalog', 'public'
as $function$
declare e public.market_errands%rowtype; v_status text := upper(trim(coalesce(p_status, '')));
begin
  perform private.require_approved_courier();
  select * into e from public.market_errands
   where id = p_errand_id and courier_user_id = (select auth.uid()) and courier_status = 'ACCEPTED' for update;
  if not found then raise exception 'not_found'; end if;
  if v_status = 'PICKED_UP' and e.status = 'BOUGHT' then
    update public.market_errands set status = 'PICKED_UP', updated_at = now() where id = e.id;
    perform private.market_notify(e.customer_id, 'market_list_update', 'Vos achats sont en route',
      'Le livreur a récupéré vos achats au marché.', '/marche', e.id);
  elsif v_status = 'DELIVERED' and e.status = 'PICKED_UP' then
    if not private.check_handover_code('MARKET_ERRAND', e.id, p_code) then
      return false;
    end if;
    update public.market_errands set status = 'DELIVERED', delivered_at = now(), updated_at = now() where id = e.id;
    perform private.record_agent_earning(e.agent_user_id, 'MARKET', 'MARKET_ERRAND', e.id, e.agent_fee);
    perform private.market_notify(e.customer_id, 'market_list_update', 'Achats livrés',
      'Total payé : ' || private.format_amount(e.spent_amount + e.agent_fee + coalesce(e.delivery_fee, 0))
        || ' F. Notez votre agent.', '/marche', e.id);
    perform private.market_notify(e.agent_user_id, 'market_agent_delivered', 'Liste livrée',
      'Le client a reçu ses achats.', '/agent-marche', e.id);
  else
    raise exception 'invalid_status';
  end if;
  return true;
end $function$;
revoke all on function public.courier_market_update(uuid, text, text) from public, anon;
grant execute on function public.courier_market_update(uuid, text, text) to authenticated, service_role;

-- 2c. Course d'entreprise : « livré » exige le code du destinataire.
--     Renvoie null si le code est faux.
drop function if exists public.courier_company_order_step(uuid, text);
create or replace function public.courier_company_order_step(p_order_id uuid, p_step text, p_code text default null)
 returns text
 language plpgsql
 security definer
 set search_path to 'pg_catalog', 'public'
as $function$
declare o public.company_delivery_orders; v_new text; v_owner uuid;
begin
  perform private.require_active_account();
  if not private.has_role('COURIER'::public.user_role) then raise exception 'courier_role_required' using errcode = '42501'; end if;
  select * into o from public.company_delivery_orders
   where id = p_order_id and courier_id = (select auth.uid()) for update;
  if o.id is null then raise exception 'order_not_found'; end if;
  if p_step = 'accept' and o.status = 'ASSIGNED' then
    v_new := 'ACCEPTED';
    update public.company_delivery_orders set status = v_new, accepted_at = now(), updated_at = now() where id = o.id;
  elsif p_step = 'pickup' and o.status = 'ACCEPTED' then
    v_new := 'PICKED_UP';
    update public.company_delivery_orders set status = v_new, picked_up_at = now(), updated_at = now() where id = o.id;
  elsif p_step = 'deliver' and o.status = 'PICKED_UP' then
    if not private.check_handover_code('COMPANY_ORDER', o.id, p_code) then
      return null;
    end if;
    v_new := 'DELIVERED';
    update public.company_delivery_orders set status = v_new, delivered_at = now(), updated_at = now() where id = o.id;
  else
    raise exception 'invalid_step';
  end if;
  select owner_id into v_owner from public.delivery_companies where id = o.company_id;
  perform private.company_notify(v_owner, 'company_order_update', 'Course ' || o.tracking_code,
    case v_new when 'ACCEPTED' then 'Le livreur a accepté la course.'
               when 'PICKED_UP' then 'Le colis a été récupéré.'
               else 'Le colis a été livré.' end,
    jsonb_build_object('order_id', o.id::text, 'status', v_new));
  return v_new;
end $function$;
revoke all on function public.courier_company_order_step(uuid, text, text) from public, anon;
grant execute on function public.courier_company_order_step(uuid, text, text) to authenticated, service_role;
