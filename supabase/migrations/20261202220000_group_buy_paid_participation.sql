-- Achat groupé : seuls les acheteurs qui ont PAYÉ comptent.
--
-- Règles du propriétaire :
--  * Un groupe existe déjà sur le produit : l'acheteur le rejoint en commandant
--    au prix groupé. Il ne compte qu'une fois le paiement confirmé.
--  * Aucun groupe : l'acheteur en lance un en commandant. Le groupe reste
--    invisible (PENDING) tant que son paiement n'est pas confirmé, puis il
--    s'ouvre (OPEN) pour la durée fixée par le vendeur et l'acheteur le partage.
--  * Le groupe est réussi (SUCCESS) quand le nombre d'acheteurs payés atteint
--    l'objectif. Tant qu'il n'est pas réussi, le vendeur ne peut pas préparer
--    ni expédier ces commandes.
--  * Groupe expiré sans atteindre l'objectif : chaque acheteur payé reçoit une
--    demande de remboursement intégral (file des remboursements admin).
--
-- Corrige le défaut d'audit : join_group_buy comptait un participant sans
-- paiement et pouvait déclarer le groupe réussi.

-- 1. Offre d'achat groupé définie par le vendeur, sur le produit ---------------
alter table public.products
  add column if not exists group_price numeric(14,2),
  add column if not exists group_target integer not null default 2,
  add column if not exists group_duration_hours integer not null default 24;

alter table public.products drop constraint if exists products_group_offer_valid;
alter table public.products add constraint products_group_offer_valid check (
  group_target between 2 and 50
  and group_duration_hours between 1 and 168
  and (group_price is null or (group_price > 0 and group_price < price))
);

comment on column public.products.group_price is
  'Prix unitaire en achat groupé (FCFA). NULL = pas d''achat groupé sur ce produit.';
comment on column public.products.group_target is
  'Nombre d''acheteurs payés nécessaires pour réussir le groupe.';
comment on column public.products.group_duration_hours is
  'Durée d''un groupe à partir du paiement de celui qui le lance.';

-- 2. Groupes et participants -----------------------------------------------
alter table public.group_buys drop constraint if exists group_buys_status_check;
alter table public.group_buys add constraint group_buys_status_check
  check (status in ('DRAFT','PENDING','OPEN','SUCCESS','FAILED','CANCELLED'));

alter table public.group_buys
  add column if not exists created_by uuid references auth.users(id),
  add column if not exists duration_hours integer,
  add column if not exists closed_at timestamptz;

alter table public.group_buy_members
  add column if not exists order_id uuid references public.orders(id),
  add column if not exists status text not null default 'PAID',
  add column if not exists paid_at timestamptz;

alter table public.group_buy_members drop constraint if exists group_buy_members_status_check;
alter table public.group_buy_members add constraint group_buy_members_status_check
  check (status in ('PENDING','PAID','CANCELLED','REFUND_PENDING'));

create unique index if not exists group_buy_members_order_id_key
  on public.group_buy_members(order_id) where order_id is not null;
create index if not exists group_buy_members_group_status_idx
  on public.group_buy_members(group_buy_id, status);
create index if not exists group_buys_product_status_idx
  on public.group_buys(product_id, status);
create index if not exists group_buys_created_by_idx
  on public.group_buys(created_by);

-- 3. Frais de livraison pour une seule boutique (même barème que le panier) ----
create or replace function private.single_shop_delivery_fee(
  p_shop_id uuid, p_lat double precision, p_lon double precision)
returns numeric
language plpgsql
stable
security definer
set search_path = pg_catalog, extensions, public
as $$
declare
  v_distance numeric := 0;
  v_rule record;
begin
  if p_lat is not null and (p_lat < -90 or p_lat > 90) then
    raise exception 'latitude_invalid';
  end if;
  if p_lon is not null and (p_lon < -180 or p_lon > 180) then
    raise exception 'longitude_invalid';
  end if;

  if p_lat is not null and p_lon is not null then
    select coalesce(st_distance(
             s.location,
             st_setsrid(st_makepoint(p_lon, p_lat), 4326)::geography,
             true) / 1000, 0)
      into v_distance
    from public.shops s
    where s.id = p_shop_id and s.location is not null;
    v_distance := coalesce(v_distance, 0);
  end if;

  select base_fee, per_km_fee into v_rule
  from public.delivery_pricing_rules
  where active = true
    and min_distance_km <= v_distance
    and (max_distance_km is null or v_distance <= max_distance_km)
  order by min_distance_km desc
  limit 1;

  if not found then
    raise exception 'delivery_pricing_not_configured';
  end if;

  return greatest(0, round(coalesce(v_rule.base_fee,0)
                           + v_distance * coalesce(v_rule.per_km_fee,0), 0));
end;
$$;

revoke all on function private.single_shop_delivery_fee(uuid, double precision, double precision) from public, anon, authenticated;

-- Adresse de livraison du client courant (copie figée pour la commande).
create or replace function private.my_delivery_address(p_delivery_address jsonb)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  v_id uuid;
  v_address jsonb;
begin
  if p_delivery_address is null or jsonb_typeof(p_delivery_address) <> 'object' then
    raise exception 'delivery_address_required';
  end if;
  v_id := nullif(trim(p_delivery_address ->> 'id'), '')::uuid;
  if v_id is null then
    raise exception 'delivery_address_id_required';
  end if;

  select jsonb_build_object(
           'id', da.id, 'customer_id', da.customer_id, 'label', da.label,
           'recipient_name', da.recipient_name, 'phone', da.phone,
           'address_line', da.address_line, 'city', da.city,
           'latitude', da.latitude, 'longitude', da.longitude,
           'is_default', da.is_default)
    into v_address
  from public.delivery_addresses da
  where da.id = v_id and da.customer_id = (select auth.uid());

  if v_address is null then
    raise exception 'delivery_address_not_owned';
  end if;
  return v_address;
end;
$$;

revoke all on function private.my_delivery_address(jsonb) from public, anon, authenticated;

-- 4. Devis avant de commander en groupe ------------------------------------
create or replace function public.quote_group_buy(
  p_product_id uuid,
  p_delivery_address jsonb,
  p_quantity integer default 1)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  v_product record;
  v_address jsonb;
  v_fee numeric;
begin
  perform private.require_active_account();
  if (select auth.uid()) is null then raise exception 'not_authenticated'; end if;
  if p_quantity is null or p_quantity < 1 or p_quantity > 100 then
    raise exception 'invalid_quantity';
  end if;

  select p.id, p.shop_id, p.price, p.group_price, p.status
    into v_product
  from public.products p where p.id = p_product_id;
  if not found or v_product.status <> 'ACTIVE' then
    raise exception 'product_unavailable';
  end if;
  if v_product.group_price is null then
    raise exception 'group_buy_not_offered';
  end if;

  v_address := private.my_delivery_address(p_delivery_address);
  v_fee := private.single_shop_delivery_fee(
    v_product.shop_id,
    nullif(v_address ->> 'latitude','')::double precision,
    nullif(v_address ->> 'longitude','')::double precision);

  return jsonb_build_object(
    'unit_price', v_product.group_price,
    'regular_price', v_product.price,
    'quantity', p_quantity,
    'subtotal', v_product.group_price * p_quantity,
    'customer_fee', v_fee,
    'total', v_product.group_price * p_quantity + v_fee,
    'currency', 'XOF');
end;
$$;

revoke all on function public.quote_group_buy(uuid, jsonb, integer) from public, anon;
grant execute on function public.quote_group_buy(uuid, jsonb, integer) to authenticated;

-- 5. Commander en achat groupé (rejoindre ou lancer) -------------------------
create or replace function public.checkout_group_buy(
  p_product_id uuid,
  p_delivery_address jsonb,
  p_idempotency_key text,
  p_group_buy_id uuid default null,
  p_quantity integer default 1,
  p_variant_id uuid default null)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := (select auth.uid());
  v_existing_order uuid;
  v_product record;
  v_variant record;
  v_group public.group_buys%rowtype;
  v_member public.group_buy_members%rowtype;
  v_address jsonb;
  v_fee numeric;
  v_subtotal numeric;
  v_order uuid;
  v_order_group uuid;
  v_started boolean := false;
begin
  perform private.require_active_account();
  if v_user is null then raise exception 'not_authenticated'; end if;
  if p_idempotency_key is null or length(trim(p_idempotency_key)) < 8 then
    raise exception 'idempotency_key_required';
  end if;
  if p_quantity is null or p_quantity < 1 or p_quantity > 100 then
    raise exception 'invalid_quantity';
  end if;

  -- Même demande renvoyée (double appui, réseau) : même commande.
  select order_id into v_existing_order
  from public.checkout_requests
  where user_id = v_user and idempotency_key = p_idempotency_key
  for update;
  if v_existing_order is not null then
    select * into v_member from public.group_buy_members where order_id = v_existing_order;
    return jsonb_build_object('order_id', v_existing_order,
                              'group_buy_id', v_member.group_buy_id,
                              'started', false);
  end if;

  select p.id, p.shop_id, p.name, p.price, p.group_price, p.group_target,
         p.group_duration_hours, p.status, p.is_expirable, p.expiry_date,
         s.seller_id
    into v_product
  from public.products p
  join public.shops s on s.id = p.shop_id
  where p.id = p_product_id
  for update of p;

  if not found or v_product.status <> 'ACTIVE' then
    raise exception 'product_unavailable';
  end if;
  if v_product.is_expirable
     and (v_product.expiry_date is null or v_product.expiry_date < current_date) then
    raise exception 'product_expired';
  end if;
  if v_product.group_price is null then
    raise exception 'group_buy_not_offered';
  end if;

  if p_variant_id is not null then
    select pv.product_id, pv.price into v_variant
    from public.product_variants pv where pv.id = p_variant_id;
    if not found or v_variant.product_id <> p_product_id then
      raise exception 'invalid_variant';
    end if;
    -- Le prix groupé est fixé pour le produit : une variante plus chère n'y a pas droit.
    if v_variant.price is not null and v_variant.price <> v_product.price then
      raise exception 'group_buy_variant_not_eligible';
    end if;
  end if;

  if p_group_buy_id is not null then
    select * into v_group from public.group_buys where id = p_group_buy_id for update;
    if not found
       or v_group.product_id <> p_product_id
       or v_group.status <> 'OPEN'
       or v_group.ends_at <= now() then
      raise exception 'group_buy_unavailable';
    end if;
  else
    -- Pas de groupe choisi : rejoindre le groupe ouvert le plus proche de la fin,
    -- sinon en lancer un nouveau.
    select * into v_group
    from public.group_buys
    where product_id = p_product_id and status = 'OPEN' and ends_at > now()
      and not exists (select 1 from public.group_buy_members m
                      where m.group_buy_id = group_buys.id and m.user_id = v_user
                        and m.status in ('PENDING','PAID'))
    order by ends_at
    limit 1
    for update;

    if not found then
      insert into public.group_buys(
        product_id, seller_id, title, target_quantity, current_quantity,
        group_price, starts_at, ends_at, status, created_by, duration_hours)
      values (
        p_product_id, v_product.seller_id, v_product.name, v_product.group_target, 0,
        v_product.group_price, now(),
        now() + make_interval(hours => v_product.group_duration_hours),
        'PENDING', v_user, v_product.group_duration_hours)
      returning * into v_group;
      v_started := true;
    end if;
  end if;

  select * into v_member
  from public.group_buy_members
  where group_buy_id = v_group.id and user_id = v_user
  for update;

  if found and v_member.status = 'PAID' then
    raise exception 'group_buy_already_joined';
  end if;
  if found and v_member.status = 'PENDING' then
    raise exception 'group_buy_payment_pending';
  end if;

  v_address := private.my_delivery_address(p_delivery_address);
  v_fee := private.single_shop_delivery_fee(
    v_product.shop_id,
    nullif(v_address ->> 'latitude','')::double precision,
    nullif(v_address ->> 'longitude','')::double precision);
  v_subtotal := v_group.group_price * p_quantity;

  insert into public.orders(customer_id, status, subtotal, delivery_fee,
                            discount_total, total, currency, delivery_address)
  values (v_user, 'PENDING_PAYMENT', v_subtotal, v_fee, 0, v_subtotal + v_fee,
          'XOF', v_address)
  returning id into v_order;

  insert into public.order_groups(order_id, shop_id, status, subtotal)
  values (v_order, v_product.shop_id, 'PENDING_PAYMENT', v_subtotal)
  returning id into v_order_group;

  insert into public.order_packages(order_group_id, status)
  values (v_order_group, 'CREATED');

  insert into public.order_items(order_group_id, product_id, variant_id,
                                 product_name, quantity, unit_price, total_price)
  values (v_order_group, p_product_id, p_variant_id, v_product.name, p_quantity,
          v_group.group_price, v_subtotal);

  if not public.reserve_variant_inventory(p_product_id, p_variant_id, p_quantity) then
    raise exception 'insufficient_inventory';
  end if;

  if v_member.id is not null then
    -- Ancienne tentative annulée (paiement échoué) : on la réactive.
    update public.group_buy_members
       set status = 'PENDING', order_id = v_order, quantity = p_quantity,
           joined_at = now(), paid_at = null
     where id = v_member.id;
  else
    insert into public.group_buy_members(group_buy_id, user_id, quantity, order_id, status)
    values (v_group.id, v_user, p_quantity, v_order, 'PENDING');
  end if;

  insert into public.order_events(order_id, actor_id, status, metadata)
  values (v_order, v_user, 'PENDING_PAYMENT',
          jsonb_build_object('source', 'group_buy',
                             'group_buy_id', v_group.id,
                             'started_group', v_started));

  insert into public.checkout_requests(user_id, idempotency_key, order_id)
  values (v_user, p_idempotency_key, v_order);

  return jsonb_build_object('order_id', v_order,
                            'group_buy_id', v_group.id,
                            'started', v_started);
end;
$$;

revoke all on function public.checkout_group_buy(uuid, jsonb, text, uuid, integer, uuid) from public, anon;
grant execute on function public.checkout_group_buy(uuid, jsonb, text, uuid, integer, uuid) to authenticated;

-- L'ancienne voie « rejoindre sans payer » est fermée.
create or replace function public.join_group_buy(p_group_buy_id uuid, p_quantity integer default 1)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  raise exception 'group_buy_requires_payment'
    using hint = 'Utilisez checkout_group_buy : seuls les acheteurs payés comptent.';
end;
$$;

-- 6. Paiement confirmé / commande annulée -> état du groupe ---------------------
create or replace function private.sync_group_buy_after_order_status()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_member public.group_buy_members%rowtype;
  v_group public.group_buys%rowtype;
  v_count integer;
begin
  if new.status is not distinct from old.status then
    return null;
  end if;

  select * into v_member from public.group_buy_members
  where order_id = new.id for update;
  if not found then
    return null;
  end if;

  select * into v_group from public.group_buys
  where id = v_member.group_buy_id for update;

  if old.status = 'PENDING_PAYMENT' and new.status = 'PAID'
     and v_member.status = 'PENDING' then

    if v_group.status = 'PENDING'
       or (v_group.status = 'OPEN' and v_group.ends_at > now())
       or v_group.status = 'SUCCESS' then

      update public.group_buy_members
         set status = 'PAID', paid_at = now()
       where id = v_member.id;

      select count(*) into v_count
      from public.group_buy_members
      where group_buy_id = v_group.id and status = 'PAID';

      update public.group_buys
         set current_quantity = least(target_quantity, v_count),
             starts_at = case when status = 'PENDING' then now() else starts_at end,
             ends_at = case when status = 'PENDING'
                            then now() + make_interval(hours => coalesce(duration_hours, 24))
                            else ends_at end,
             status = case
                        when v_count >= target_quantity then 'SUCCESS'
                        when status = 'PENDING' then 'OPEN'
                        else status end,
             closed_at = case when v_count >= target_quantity and closed_at is null
                              then now() else closed_at end
       where id = v_group.id;
    else
      -- Groupe déjà échoué ou expiré : le paiement arrivé trop tard est remboursé.
      update public.group_buy_members set status = 'REFUND_PENDING', paid_at = now()
       where id = v_member.id;
      perform private.queue_group_buy_refund(new.id,
        'Achat groupé terminé avant votre paiement : remboursement intégral');
    end if;

  elsif new.status = 'CANCELLED' and v_member.status = 'PENDING' then
    update public.group_buy_members set status = 'CANCELLED' where id = v_member.id;

    if v_group.status = 'PENDING' and not exists (
         select 1 from public.group_buy_members
         where group_buy_id = v_group.id and status in ('PENDING','PAID')) then
      update public.group_buys set status = 'CANCELLED', closed_at = now()
       where id = v_group.id;
    end if;
  end if;

  return null;
end;
$$;

-- Demande de remboursement du montant encore remboursable d'une commande.
create or replace function private.queue_group_buy_refund(p_order_id uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_payment record;
  v_refunded numeric;
  v_inflight boolean;
begin
  select id, amount into v_payment
  from public.payments
  where order_id = p_order_id and status = 'SUCCEEDED'
  order by created_at desc
  limit 1;
  if not found then
    return;
  end if;

  select coalesce(sum(amount),0),
         coalesce(bool_or(status in ('REQUESTED','APPROVED','PENDING','PROCESSING','FAILED')), false)
    into v_refunded, v_inflight
  from public.refunds
  where payment_id = v_payment.id and status not in ('REJECTED','CANCELLED');

  if not v_inflight and v_payment.amount - v_refunded > 0 then
    insert into public.refunds(payment_id, order_id, amount, currency, reason, status)
    values (v_payment.id, p_order_id, v_payment.amount - v_refunded, 'XOF', p_reason, 'REQUESTED');
  end if;
end;
$$;

revoke all on function private.sync_group_buy_after_order_status() from public, anon, authenticated;
revoke all on function private.queue_group_buy_refund(uuid, text) from public, anon, authenticated;

drop trigger if exists trg_sync_group_buy_after_order_status on public.orders;
create trigger trg_sync_group_buy_after_order_status
  after update of status on public.orders
  for each row execute function private.sync_group_buy_after_order_status();

-- 7. Pas de préparation ni d'expédition avant la réussite du groupe -------------
create or replace function private.guard_group_buy_fulfilment()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_order uuid;
begin
  -- orders : la ligne est la commande ; order_groups : la commande parente.
  v_order := (to_jsonb(new) ->> case when tg_table_name = 'orders' then 'id' else 'order_id' end)::uuid;
  if new.status is distinct from old.status
     and new.status in ('CONFIRMED','PREPARING','READY_FOR_PICKUP',
                        'PARTIALLY_FULFILLED','IN_TRANSIT','DELIVERED')
     and exists (
       select 1
       from public.group_buy_members m
       join public.group_buys g on g.id = m.group_buy_id
       where m.order_id = v_order and g.status <> 'SUCCESS') then
    raise exception 'group_buy_not_complete'
      using hint = 'Cette commande attend que l''achat groupé soit complet.';
  end if;
  return new;
end;
$$;

revoke all on function private.guard_group_buy_fulfilment() from public, anon, authenticated;

drop trigger if exists trg_guard_group_buy_fulfilment on public.orders;
create trigger trg_guard_group_buy_fulfilment
  before update of status on public.orders
  for each row execute function private.guard_group_buy_fulfilment();

drop trigger if exists trg_guard_group_buy_fulfilment on public.order_groups;
create trigger trg_guard_group_buy_fulfilment
  before update of status on public.order_groups
  for each row execute function private.guard_group_buy_fulfilment();

-- 8. Fin des groupes (toutes les 5 minutes) --------------------------------------
create or replace function private.close_expired_group_buys()
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_group record;
  v_member record;
  v_closed integer := 0;
begin
  -- Groupe ouvert arrivé à échéance sans atteindre l'objectif : échec + remboursements.
  for v_group in
    select id from public.group_buys
    where status = 'OPEN' and ends_at <= now()
    for update skip locked
  loop
    update public.group_buys set status = 'FAILED', closed_at = now()
     where id = v_group.id;

    for v_member in
      select id, order_id from public.group_buy_members
      where group_buy_id = v_group.id and status = 'PAID'
      for update
    loop
      update public.group_buy_members set status = 'REFUND_PENDING'
       where id = v_member.id;
      perform private.queue_group_buy_refund(v_member.order_id,
        'Achat groupé non complété : remboursement intégral');
    end loop;
    v_closed := v_closed + 1;
  end loop;

  -- Groupe lancé mais jamais payé par son créateur.
  update public.group_buys g
     set status = 'CANCELLED', closed_at = now()
   where g.status = 'PENDING'
     and g.starts_at < now() - interval '2 hours'
     and not exists (select 1 from public.group_buy_members m
                     where m.group_buy_id = g.id and m.status = 'PAID');

  return v_closed;
end;
$$;

revoke all on function private.close_expired_group_buys() from public, anon, authenticated;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    if exists (select 1 from cron.job where jobname = 'close-expired-group-buys') then
      perform cron.unschedule('close-expired-group-buys');
    end if;
    perform cron.schedule('close-expired-group-buys', '*/5 * * * *',
                          'select private.close_expired_group_buys();');
  end if;
end;
$$;

-- 9. Aperçu public : seuls les acheteurs payés apparaissent -----------------------
create or replace function public.group_buy_public_previews(p_product_id uuid)
returns table (
  group_buy_id uuid,
  group_price numeric,
  ends_at timestamptz,
  participants jsonb
)
language sql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
  select
    g.id,
    g.group_price,
    g.ends_at,
    coalesce((
      select jsonb_agg(jsonb_build_object('name', x.name, 'avatar_url', x.avatar_url)
                       order by x.paid_at desc)
      from (
        select
          coalesce(m.paid_at, m.joined_at) as paid_at,
          case
            when coalesce(p.group_buy_visible, true) = false then 'Acheteur'
            else coalesce(
              nullif(
                case
                  when char_length(split_part(btrim(coalesce(p.first_name, p.display_name, '')), ' ', 1)) > 3
                    then left(split_part(btrim(coalesce(p.first_name, p.display_name, '')), ' ', 1), 3) || '…'
                  else split_part(btrim(coalesce(p.first_name, p.display_name, '')), ' ', 1)
                end, ''),
              'Acheteur')
          end as name,
          case when coalesce(p.group_buy_visible, true) then p.avatar_url end as avatar_url
        from public.group_buy_members m
        left join public.profiles p on p.id = m.user_id
        where m.group_buy_id = g.id
          and m.status = 'PAID'
        order by coalesce(m.paid_at, m.joined_at) desc
        limit 3
      ) x
    ), '[]'::jsonb)
  from public.group_buys g
  join public.products pr on pr.id = g.product_id and pr.status = 'ACTIVE'
  where g.product_id = p_product_id
    and g.status = 'OPEN'
    and g.starts_at <= now()
    and g.ends_at > now()
  order by g.ends_at
  limit 5;
$$;

revoke all on function public.group_buy_public_previews(uuid) from public;
grant execute on function public.group_buy_public_previews(uuid) to anon, authenticated;

-- 10. Mes achats groupés (pour partager le mien) ----------------------------------
create or replace function public.my_group_buys()
returns table (
  group_buy_id uuid,
  product_id uuid,
  product_name text,
  group_price numeric,
  status text,
  ends_at timestamptz,
  paid_count integer,
  target integer,
  my_status text,
  order_id uuid,
  started_by_me boolean
)
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select g.id, g.product_id, p.name, g.group_price, g.status, g.ends_at,
         g.current_quantity, g.target_quantity, m.status, m.order_id,
         g.created_by = (select auth.uid())
  from public.group_buy_members m
  join public.group_buys g on g.id = m.group_buy_id
  join public.products p on p.id = g.product_id
  where m.user_id = (select auth.uid())
  order by m.joined_at desc
  limit 50;
$$;

revoke all on function public.my_group_buys() from public, anon;
grant execute on function public.my_group_buys() to authenticated;

-- 11. Le fournisseur règle l'offre d'achat groupé de son produit (code personnel requis)
create or replace function public.set_product_group_offer(
  p_product_id uuid,
  p_group_price numeric,
  p_group_target integer default 2,
  p_duration_hours integer default 24)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := (select auth.uid());
begin
  perform private.require_active_account();
  if v_user is null then raise exception 'not_authenticated'; end if;

  if not exists (
    select 1 from public.products p
    join public.shops s on s.id = p.shop_id
    where p.id = p_product_id
      and s.seller_id = private.owned_seller_id(v_user)) then
    raise exception 'product_not_owned';
  end if;

  -- Un prix se change avec le code personnel, comme le prix normal.
  perform private.require_recent_code();

  if p_group_price is not null and (p_group_target is null or p_duration_hours is null) then
    raise exception 'group_offer_invalid';
  end if;

  update public.products
     set group_price = p_group_price,
         group_target = coalesce(p_group_target, group_target),
         group_duration_hours = coalesce(p_duration_hours, group_duration_hours),
         updated_at = now()
   where id = p_product_id;
end;
$$;

revoke all on function public.set_product_group_offer(uuid, numeric, integer, integer) from public, anon;
grant execute on function public.set_product_group_offer(uuid, numeric, integer, integer) to authenticated;
