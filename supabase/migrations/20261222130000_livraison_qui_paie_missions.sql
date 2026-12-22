-- Livraison : qui paie la course (client, fournisseur ou plateforme),
-- expiration des missions jamais acceptées, et suivi des missions en cours.

-- ---------------------------------------------------------------------------
-- 1. Qui paie la livraison
--   FREE   : gratuite pour le client, la plateforme paie le livreur.
--   RULES  : le client paie selon les tarifs.
--   SELLER : gratuite pour le client, le fournisseur paie (retenue sur ses ventes).
-- Dans les trois cas, le livreur gagne le prix des tarifs (courier_fee).
-- ---------------------------------------------------------------------------

alter table public.orders
  add column if not exists courier_fee numeric,
  add column if not exists delivery_paid_by text;

alter table public.orders drop constraint if exists orders_courier_fee_check;
alter table public.orders add constraint orders_courier_fee_check check (courier_fee is null or courier_fee >= 0);
alter table public.orders drop constraint if exists orders_delivery_paid_by_check;
alter table public.orders add constraint orders_delivery_paid_by_check
  check (delivery_paid_by is null or delivery_paid_by in ('CUSTOMER', 'SELLER', 'PLATFORM'));

create or replace function public.owner_set_delivery_fee_mode(p_mode text)
returns text
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
begin
  if not private.is_owner() then
    raise exception 'owner_only';
  end if;
  if p_mode not in ('FREE', 'RULES', 'SELLER') then
    raise exception 'invalid_mode';
  end if;
  insert into public.platform_settings(key, value, updated_by, updated_at)
  values ('delivery_fee_mode', jsonb_build_object('mode', p_mode), (select auth.uid()), now())
  on conflict (key) do update
    set value = excluded.value, updated_by = excluded.updated_by, updated_at = now();
  return p_mode;
end;
$function$;

revoke all on function public.owner_set_delivery_fee_mode(text) from public, anon;
grant execute on function public.owner_set_delivery_fee_mode(text) to authenticated, service_role;

create or replace function public.calculate_delivery_fee(p_cart_id uuid, p_delivery_address jsonb)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'pg_catalog', 'extensions', 'public'
as $function$
declare
  v_user uuid := (select auth.uid());
  v_lat double precision;
  v_lon double precision;
  v_distance numeric := 0;
  v_stop_count integer := 0;
  v_base_fee numeric := 0;
  v_per_km_fee numeric := 0;
  v_per_stop_fee numeric := 0;
  v_cost numeric := 0;
  v_rule_id uuid;
  v_mode text;
begin
  perform private.require_active_account();
  if v_user is null then
    raise exception 'not_authenticated';
  end if;

  if p_cart_id is null then
    raise exception 'cart_required';
  end if;

  perform 1
  from public.carts
  where id = p_cart_id
    and customer_id = v_user
    and status = 'ACTIVE';
  if not found then
    raise exception 'cart_not_active_or_not_owned';
  end if;

  v_lat := nullif(trim(p_delivery_address ->> 'latitude'), '')::double precision;
  v_lon := nullif(trim(p_delivery_address ->> 'longitude'), '')::double precision;

  if v_lat is not null and (v_lat < -90 or v_lat > 90) then
    raise exception 'latitude_invalid';
  end if;

  if v_lon is not null and (v_lon < -180 or v_lon > 180) then
    raise exception 'longitude_invalid';
  end if;

  select count(distinct p.shop_id)::integer
    into v_stop_count
  from public.cart_items ci
  join public.products p on p.id = ci.product_id
  where ci.cart_id = p_cart_id
    and p.status = 'ACTIVE';

  if v_lat is not null and v_lon is not null then
    select coalesce(max(st_distance(s.location,
             st_setsrid(st_makepoint(v_lon, v_lat), 4326)::geography, true) / 1000), 0)
    into v_distance
    from public.cart_items ci
    join public.products p on p.id = ci.product_id
    join public.shops s on s.id = p.shop_id
    where ci.cart_id = p_cart_id
      and p.status = 'ACTIVE'
      and s.location is not null;
  end if;

  v_mode := coalesce((select s.value ->> 'mode' from public.platform_settings s
                      where s.key = 'delivery_fee_mode'), 'FREE');
  if v_mode not in ('FREE', 'RULES', 'SELLER') then
    v_mode := 'FREE';
  end if;

  select id, base_fee, per_km_fee, per_stop_fee
    into v_rule_id, v_base_fee, v_per_km_fee, v_per_stop_fee
  from public.delivery_pricing_rules
  where active = true
    and min_distance_km <= v_distance
    and (max_distance_km is null or v_distance <= max_distance_km)
  order by min_distance_km desc
  limit 1;

  if v_rule_id is null then
    -- Le client ne peut pas payer un prix qui n'existe pas.
    if v_mode = 'RULES' then
      raise exception 'delivery_pricing_not_configured';
    end if;
    v_cost := 0;
  else
    v_cost := greatest(0, round(
      v_base_fee + (v_distance * v_per_km_fee) + greatest(v_stop_count - 1, 0) * v_per_stop_fee, 0));
  end if;

  return jsonb_build_object(
    'customer_fee', case when v_mode = 'RULES' then v_cost else 0 end,
    'delivery_cost', v_cost,
    'paid_by', case v_mode when 'RULES' then 'CUSTOMER' when 'SELLER' then 'SELLER' else 'PLATFORM' end,
    'distance_km', round(v_distance, 2),
    'stop_count', greatest(v_stop_count, 1),
    'pricing_rule_id', v_rule_id,
    'currency', 'XOF'
  );
end;
$function$;

create or replace function public.apply_checkout_delivery_fee()
returns trigger
language plpgsql
security definer
set search_path to 'pg_catalog', 'public', 'extensions'
as $function$
declare
  v_cart_id uuid;
  v_quote jsonb;
begin
  if new.status <> 'PENDING_PAYMENT' then
    return new;
  end if;

  select id
    into v_cart_id
  from public.carts
  where customer_id = new.customer_id
    and status = 'ACTIVE'
  order by updated_at desc
  limit 1;

  if v_cart_id is null then
    return new;
  end if;

  v_quote := public.calculate_delivery_fee(v_cart_id, new.delivery_address);
  new.delivery_fee := coalesce((v_quote ->> 'customer_fee')::numeric, 0);
  new.courier_fee := coalesce((v_quote ->> 'delivery_cost')::numeric, new.delivery_fee);
  new.delivery_paid_by := coalesce(v_quote ->> 'paid_by', 'CUSTOMER');
  new.total := new.subtotal + new.delivery_fee - new.discount_total;

  return new;
end;
$function$;

-- Prix de la course pour le livreur : le prix des tarifs, sinon ce que le client a payé.
create or replace function private.order_courier_fee(p_order_id uuid)
returns numeric
language sql
stable
security definer
set search_path to ''
as $function$
  select coalesce(o.courier_fee, o.delivery_fee, 0) from public.orders o where o.id = p_order_id;
$function$;

revoke all on function private.order_courier_fee(uuid) from public, anon, authenticated;

create or replace function private.package_courier_gain(p_package_id uuid)
returns numeric
language sql
stable
security definer
set search_path to ''
as $function$
  select round(private.order_courier_fee(o.id) / greatest((
           select count(*) from public.order_packages op2
           join public.order_groups og2 on og2.id = op2.order_group_id
           where og2.order_id = o.id), 1), 0)
  from public.order_packages op
  join public.order_groups og on og.id = op.order_group_id
  join public.orders o on o.id = og.order_id
  where op.id = p_package_id;
$function$;

revoke all on function private.package_courier_gain(uuid) from public, anon, authenticated;

create or replace function private.record_courier_earning()
returns trigger
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_fee numeric;
  v_packages integer;
  v_order uuid;
  v_paid_by text;
begin
  if new.status::text <> 'DELIVERED' or old.status is not distinct from new.status then
    return null;
  end if;

  select o.id, private.order_courier_fee(o.id), coalesce(o.delivery_paid_by, 'CUSTOMER')
    into v_order, v_fee, v_paid_by
  from public.order_packages op
  join public.order_groups og on og.id = op.order_group_id
  join public.orders o on o.id = og.order_id
  where op.id = new.package_id;
  if v_order is null then return null; end if;

  -- Le prix de la course est payé une fois par commande : il est partagé
  -- entre les colis de la commande.
  select count(*)::integer into v_packages
  from public.order_packages op
  join public.order_groups og on og.id = op.order_group_id
  where og.order_id = v_order;

  insert into public.courier_earnings(courier_id, delivery_assignment_id, amount, currency, status, metadata)
  values (new.courier_id, new.id,
          round(v_fee / greatest(coalesce(v_packages, 1), 1), 0), 'XOF', 'PENDING',
          jsonb_build_object('package_id', new.package_id, 'order_id', v_order,
                             'order_delivery_fee', v_fee, 'packages_in_order', v_packages,
                             'paid_by', v_paid_by))
  on conflict (delivery_assignment_id) where delivery_assignment_id is not null do nothing;
  return null;
end;
$function$;

revoke all on function private.record_courier_earning() from public, anon, authenticated;

-- Retenue sur les ventes du fournisseur quand c'est lui qui paie la livraison.
alter table public.seller_ledger drop constraint if exists seller_ledger_entry_type_check;
alter table public.seller_ledger add constraint seller_ledger_entry_type_check
  check (entry_type = any (array['SALE'::text, 'COMMISSION'::text, 'REFUND'::text, 'PAYOUT'::text,
    'ADJUSTMENT'::text, 'COMMISSION_REVERSAL'::text, 'SALE_REVERSAL'::text, 'PAYOUT_REVERSAL'::text,
    'COUPON'::text, 'DELIVERY'::text]));

create or replace function private.ledger_on_seller_entry()
returns trigger
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_abs numeric := abs(new.amount);
  v_other text;
  v_order uuid;
begin
  v_other := case new.entry_type
    when 'SALE' then 'CUSTOMER_FUNDS_HELD'
    when 'SALE_REVERSAL' then 'CUSTOMER_FUNDS_HELD'
    when 'REFUND' then 'CUSTOMER_FUNDS_HELD'
    when 'COUPON' then 'CUSTOMER_FUNDS_HELD'
    when 'COMMISSION' then 'PLATFORM_COMMISSION'
    when 'COMMISSION_REVERSAL' then 'PLATFORM_COMMISSION'
    when 'PAYOUT' then 'PAYOUTS_IN_TRANSIT'
    when 'PAYOUT_REVERSAL' then 'PAYOUTS_IN_TRANSIT'
    when 'DELIVERY' then 'DELIVERY_FEES'
    else 'PLATFORM_ADJUSTMENTS' end;

  select og.order_id into v_order from public.order_groups og where og.id = new.order_group_id;

  perform private.post_journal('SELLER_' || new.entry_type, 'seller_ledger', new.id::text,
    case when new.amount > 0 then jsonb_build_array(
        jsonb_build_object('account', v_other, 'debit', v_abs),
        jsonb_build_object('account','SELLER_PAYABLE','credit', v_abs, 'seller_id', new.seller_id))
    else jsonb_build_array(
        jsonb_build_object('account','SELLER_PAYABLE','debit', v_abs, 'seller_id', new.seller_id),
        jsonb_build_object('account', v_other, 'credit', v_abs)) end,
    v_order, new.order_group_id, new.seller_id, new.entry_type);
  return null;
end $function$;

-- Part de la course payée par une boutique : le prix partagé entre les boutiques de la commande.
create or replace function private.seller_delivery_share(p_order_group_id uuid)
returns numeric
language sql
stable
security definer
set search_path to ''
as $function$
  select case when o.delivery_paid_by = 'SELLER' then
           round(coalesce(o.courier_fee, 0) / greatest((
             select count(*) from public.order_groups og2 where og2.order_id = o.id), 1), 0)
         else 0 end
  from public.order_groups og
  join public.orders o on o.id = og.order_id
  where og.id = p_order_group_id;
$function$;

revoke all on function private.seller_delivery_share(uuid) from public, anon, authenticated;

create or replace function private.settle_order(p_order_id uuid)
returns integer
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_order public.orders%rowtype;
  v_group record;
  v_count integer := 0;
  v_share numeric;
begin
  select * into v_order from public.orders where id = p_order_id for update;
  if not found or v_order.completed_at is null then
    return 0;
  end if;

  for v_group in
    select og.id, og.discount_amount, og.discount_funded_by, sh.seller_id
    from public.order_groups og join public.shops sh on sh.id = og.shop_id
    where og.order_id = p_order_id and og.status = 'DELIVERED'
      and not exists (select 1 from public.commissions c where c.order_group_id = og.id)
  loop
    if private.finalize_group_with_rules(v_group.id) then
      if v_group.discount_amount > 0 then
        if v_group.discount_funded_by = 'SELLER' then
          insert into public.seller_ledger(seller_id, order_group_id, entry_type, amount, currency, reference_id)
          values (v_group.seller_id, v_group.id, 'COUPON', -v_group.discount_amount, 'XOF', v_group.id);
        else
          perform private.post_journal('PLATFORM_COUPON', 'order_groups', v_group.id::text,
            jsonb_build_array(
              jsonb_build_object('account','PLATFORM_ADJUSTMENTS','debit', v_group.discount_amount),
              jsonb_build_object('account','CUSTOMER_FUNDS_HELD','credit', v_group.discount_amount)),
            p_order_id, v_group.id, null, 'Coupon plateforme');
        end if;
      end if;

      -- Le fournisseur paie sa part de la course.
      v_share := coalesce(private.seller_delivery_share(v_group.id), 0);
      if v_share > 0 and not exists (select 1 from public.seller_ledger sl
                                     where sl.order_group_id = v_group.id and sl.entry_type = 'DELIVERY') then
        insert into public.seller_ledger(seller_id, order_group_id, entry_type, amount, currency, reference_id)
        values (v_group.seller_id, v_group.id, 'DELIVERY', -v_share, 'XOF', v_group.id);
      end if;
    end if;
    v_count := v_count + 1;
  end loop;

  if coalesce(v_order.delivery_fee, 0) > 0 then
    perform private.post_journal('DELIVERY_FEE_EARNED', 'orders', p_order_id::text,
      jsonb_build_array(
        jsonb_build_object('account','CUSTOMER_FUNDS_HELD','debit', v_order.delivery_fee),
        jsonb_build_object('account','DELIVERY_FEES','credit', v_order.delivery_fee)),
      p_order_id, null, null, 'Frais de livraison');
  end if;
  return v_count;
end;
$function$;

revoke all on function private.settle_order(uuid) from public, anon, authenticated;

create or replace function public.my_seller_balance()
returns jsonb
language plpgsql
stable
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_seller uuid := private.owned_seller_id((select auth.uid()));
  v_ledger numeric;
  v_cod_pending numeric;
begin
  perform private.require_active_account();
  if v_seller is null then raise exception 'seller_required'; end if;
  select coalesce(sum(amount), 0) into v_ledger from public.seller_ledger where seller_id = v_seller;
  v_cod_pending := private.seller_cod_cash_pending(v_seller);
  return jsonb_build_object(
    'available', v_ledger,
    'payout_available', greatest(0, v_ledger - v_cod_pending),
    'cod_pending_remittance', v_cod_pending,
    'gross_sales', (select coalesce(sum(amount),0) from public.seller_ledger where seller_id = v_seller and entry_type in ('SALE','SALE_REVERSAL')),
    'commissions', (select coalesce(-sum(amount),0) from public.seller_ledger where seller_id = v_seller and entry_type in ('COMMISSION','COMMISSION_REVERSAL')),
    'refunds', (select coalesce(-sum(amount),0) from public.seller_ledger where seller_id = v_seller and entry_type = 'REFUND'),
    'coupons', (select coalesce(-sum(amount),0) from public.seller_ledger where seller_id = v_seller and entry_type = 'COUPON'),
    'deliveries', (select coalesce(-sum(amount),0) from public.seller_ledger where seller_id = v_seller and entry_type = 'DELIVERY'),
    'paid_out', (select coalesce(-sum(amount),0) from public.seller_ledger where seller_id = v_seller and entry_type in ('PAYOUT','PAYOUT_REVERSAL')),
    'pending', (select coalesce(sum(og.subtotal
                   - case when og.discount_funded_by = 'SELLER' then og.discount_amount else 0 end
                   - coalesce(private.seller_delivery_share(og.id), 0)),0)
                from public.order_groups og join public.shops sh on sh.id = og.shop_id and sh.seller_id = v_seller
                join public.orders o on o.id = og.order_id
                where og.status in ('PAID','CONFIRMED','PREPARING','READY_FOR_PICKUP','IN_TRANSIT','DELIVERED') and o.completed_at is null),
    'delivery_paid_by_seller', coalesce((select s.value ->> 'mode' from public.platform_settings s where s.key = 'delivery_fee_mode'), 'FREE') = 'SELLER',
    'currency', 'XOF'
  );
end;
$function$;

revoke all on function public.my_seller_balance() from public, anon;
grant execute on function public.my_seller_balance() to authenticated;

-- ---------------------------------------------------------------------------
-- 2. Mission confiée jamais acceptée : expiration, et l'équipe peut la reprendre
-- ---------------------------------------------------------------------------

alter table public.delivery_assignments
  add column if not exists late_alerted_at timestamptz;

-- Remet une mission non ramassée en attente et prévient les autres livreurs.
create or replace function private.reopen_package_for_couriers(p_package_id uuid, p_except uuid)
returns void
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_from text;
  v_to text;
begin
  select concat_ws(', ', nullif(trim(sh.name), ''), nullif(trim(sh.address), '')),
         concat_ws(', ', nullif(trim(o.delivery_address->>'sector'), ''),
                         nullif(trim(o.delivery_address->>'city'), ''))
    into v_from, v_to
  from public.order_packages op
  join public.order_groups og on og.id = op.order_group_id
  join public.orders o on o.id = og.order_id
  join public.shops sh on sh.id = og.shop_id
  where op.id = p_package_id;

  insert into public.notifications(user_id, type, title, body, data)
  select ur.user_id, 'courier_new_mission', 'Nouvelle mission disponible',
         'Retrait : ' || coalesce(nullif(v_from, ''), 'boutique') ||
         ' → Livraison : ' || coalesce(nullif(v_to, ''), 'adresse du client'),
         jsonb_build_object('type', 'courier_new_mission', 'package_id', p_package_id::text)
  from public.user_roles ur
  left join public.courier_applications ca on ca.user_id = ur.user_id
  where ur.role = 'COURIER'::public.user_role
    and ur.user_id is distinct from p_except
    and coalesce(ca.available, true)
  limit 200;
end;
$function$;

revoke all on function private.reopen_package_for_couriers(uuid, uuid) from public, anon, authenticated;

-- Une mission confiée par l'équipe et pas acceptée en 30 minutes est annulée.
create or replace function private.expire_unaccepted_assignments()
returns integer
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_row record;
  v_count integer := 0;
begin
  for v_row in
    update public.delivery_assignments da
       set status = 'CANCELLED', completed_at = now()
     where da.status = 'ASSIGNED'
       and da.assigned_at < now() - interval '30 minutes'
       and exists (select 1 from public.order_packages op
                   where op.id = da.package_id and op.status in ('CREATED', 'READY_FOR_PICKUP'))
    returning da.id, da.package_id, da.courier_id
  loop
    insert into public.delivery_assignment_events(assignment_id, actor_id, event_type, metadata)
    values (v_row.id, null, 'EXPIRED_NOT_ACCEPTED', jsonb_build_object('package_id', v_row.package_id));

    perform private.reopen_package_for_couriers(v_row.package_id, v_row.courier_id);

    insert into public.notifications(user_id, type, title, body, data)
    select au.user_id, 'admin_mission_expired', 'Mission pas acceptée',
           'Un livreur n’a pas accepté la mission confiée en 30 minutes. Elle est de nouveau proposée aux livreurs.',
           jsonb_build_object('type', 'admin_mission_expired', 'package_id', v_row.package_id)
    from public.admin_users au where au.active;
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$function$;

revoke all on function private.expire_unaccepted_assignments() from public, anon, authenticated;

-- L'équipe reprend une mission pas encore ramassée, pour la confier à un autre livreur.
create or replace function public.admin_take_back_mission(p_assignment_id uuid)
returns uuid
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_package uuid;
  v_courier uuid;
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'not_authorized' using errcode = '42501'; end if;

  update public.delivery_assignments da
     set status = 'CANCELLED', completed_at = now()
   where da.id = p_assignment_id
     and da.status in ('ASSIGNED', 'ACCEPTED')
     and exists (select 1 from public.order_packages op
                 where op.id = da.package_id and op.status in ('CREATED', 'READY_FOR_PICKUP'))
  returning da.package_id, da.courier_id into v_package, v_courier;

  if v_package is null then
    raise exception 'mission_not_takeable';
  end if;

  insert into public.delivery_assignment_events(assignment_id, actor_id, event_type, metadata)
  values (p_assignment_id, (select auth.uid()), 'ADMIN_TOOK_BACK', jsonb_build_object('package_id', v_package));

  return v_package;
end;
$function$;

revoke all on function public.admin_take_back_mission(uuid) from public, anon;
grant execute on function public.admin_take_back_mission(uuid) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 3. Suivi des missions en cours et retards
--   Acceptée mais pas ramassée après 2 h, ou ramassée mais pas livrée après 3 h.
-- ---------------------------------------------------------------------------

create or replace function private.assignment_late_reason(p_status text, p_accepted_at timestamptz,
                                                          p_picked_up_at timestamptz)
returns text
language sql
stable
set search_path to ''
as $function$
  select case
    when p_status = 'ACCEPTED' and p_accepted_at < now() - interval '2 hours' then 'NOT_PICKED_UP'
    when p_status in ('PICKED_UP', 'IN_TRANSIT')
         and coalesce(p_picked_up_at, p_accepted_at) < now() - interval '3 hours' then 'NOT_DELIVERED'
    else null end;
$function$;

revoke all on function private.assignment_late_reason(text, timestamptz, timestamptz) from public, anon, authenticated;

create or replace function public.admin_active_missions()
returns table(assignment_id uuid, package_id uuid, order_ref text, courier_id uuid, courier_name text,
              courier_phone text, shop_name text, city text, status text, assigned_at timestamptz,
              accepted_at timestamptz, picked_up_at timestamptz, late_reason text, can_take_back boolean)
language plpgsql
stable
security definer
set search_path to 'pg_catalog', 'public'
as $function$
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'not_authorized' using errcode = '42501'; end if;
  return query
    select da.id, da.package_id, public.order_ref(o.order_number), da.courier_id,
           coalesce(pr.display_name, pr.first_name, 'Livreur'), pr.phone, sh.name,
           o.delivery_address->>'city', da.status::text, da.assigned_at, da.accepted_at, op.picked_up_at,
           private.assignment_late_reason(da.status::text, da.accepted_at, op.picked_up_at),
           (da.status::text in ('ASSIGNED', 'ACCEPTED') and op.status::text in ('CREATED', 'READY_FOR_PICKUP'))
    from public.delivery_assignments da
    join public.order_packages op on op.id = da.package_id
    join public.order_groups og on og.id = op.order_group_id
    join public.orders o on o.id = og.order_id
    join public.shops sh on sh.id = og.shop_id
    left join public.profiles pr on pr.id = da.courier_id
    where da.status::text in ('ASSIGNED', 'ACCEPTED', 'PICKED_UP', 'IN_TRANSIT')
    order by (private.assignment_late_reason(da.status::text, da.accepted_at, op.picked_up_at) is null),
             da.assigned_at
    limit 200;
end;
$function$;

revoke all on function public.admin_active_missions() from public, anon;
grant execute on function public.admin_active_missions() to authenticated, service_role;

-- Prévient une fois l'équipe et le livreur d'une mission en retard.
create or replace function private.alert_late_deliveries()
returns integer
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_row record;
  v_count integer := 0;
begin
  for v_row in
    select da.id, da.package_id, da.courier_id,
           private.assignment_late_reason(da.status::text, da.accepted_at, op.picked_up_at) as reason
    from public.delivery_assignments da
    join public.order_packages op on op.id = da.package_id
    where da.status::text in ('ACCEPTED', 'PICKED_UP', 'IN_TRANSIT')
      and da.late_alerted_at is null
      and private.assignment_late_reason(da.status::text, da.accepted_at, op.picked_up_at) is not null
    limit 200
  loop
    update public.delivery_assignments set late_alerted_at = now() where id = v_row.id;

    insert into public.notifications(user_id, type, title, body, data)
    select au.user_id, 'admin_mission_late', 'Livraison en retard',
           case v_row.reason when 'NOT_PICKED_UP'
             then 'Un livreur a accepté une mission il y a plus de 2 heures sans aller chercher le colis.'
             else 'Un colis ramassé il y a plus de 3 heures n’est pas encore livré.' end,
           jsonb_build_object('type', 'admin_mission_late', 'package_id', v_row.package_id, 'reason', v_row.reason)
    from public.admin_users au where au.active;

    insert into public.notifications(user_id, type, title, body, data)
    values (v_row.courier_id, 'courier_mission_late', 'Mission en retard',
            case v_row.reason when 'NOT_PICKED_UP'
              then 'Allez chercher le colis à la boutique, ou rendez la mission si vous ne pouvez pas.'
              else 'Livrez le colis au plus vite, ou signalez un problème dans l’espace livreur.' end,
            jsonb_build_object('type', 'courier_mission_late', 'package_id', v_row.package_id::text,
                               'reason', v_row.reason));
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$function$;

revoke all on function private.alert_late_deliveries() from public, anon, authenticated;

create or replace function private.watch_delivery_missions()
returns integer
language sql
security definer
set search_path to ''
as $function$
  select private.expire_unaccepted_assignments() + private.alert_late_deliveries();
$function$;

revoke all on function private.watch_delivery_missions() from public, anon, authenticated;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    if exists (select 1 from cron.job where jobname = 'watch-delivery-missions') then
      perform cron.unschedule('watch-delivery-missions');
    end if;
    perform cron.schedule('watch-delivery-missions', '*/5 * * * *',
                          'select private.watch_delivery_missions();');
  end if;
end $$;
