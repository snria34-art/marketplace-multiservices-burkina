-- Achat groupé : paiement à la livraison accepté.
--
-- Règle (décision du propriétaire, 17 déc. 2026) :
--  * Un acheteur qui choisit le paiement à la livraison compte dans l'objectif dès que sa
--    commande est confirmée (commande passée en PAID, somme à encaisser par le livreur).
--  * Groupe complet à la date limite : les commandes suivent leur cours normal.
--  * Groupe non complet à la date limite : les commandes à la livraison sont annulées sans
--    frais, car rien n'a été encaissé. Les paiements en ligne restent remboursés.
--  * Un groupe déjà fermé ou annulé ne reçoit plus de commande à la livraison.
--
-- Modifications :
--  1. private.cancel_cod_group_order (nouvelle) : annule une commande à la livraison d'un
--     groupe échoué (stock libéré, livraisons en attente annulées, commande en CANCELLED).
--     Elle n'est pas exécutable par les rôles clients.
--  2. private.close_expired_group_buys : les participants payés à la livraison sont annulés
--     au lieu d'être remboursés ; les autres participants sont remboursés comme avant.
--  3. public.choose_cash_on_delivery : le refus « cod_not_for_group_buy » est retiré ; la
--     commande est refusée si le groupe est fermé (« group_buy_unavailable »).
--
-- Seules des fonctions changent, aucune donnée n'est modifiée.
-- Retour arrière : recréer ces trois fonctions à partir de leur définition précédente
-- (migrations 20261202191252 et 20261204051753).

begin;

create or replace function private.cancel_cod_group_order(p_order_id uuid)
returns void
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_order public.orders%rowtype;
  v_item record;
  v_released boolean;
begin
  select * into v_order from public.orders where id = p_order_id for update;
  if not found or v_order.status = 'CANCELLED' then
    return;
  end if;

  -- Une commande déjà prise en charge (colis parti, livraison en cours, stock consommé)
  -- n'est pas annulée automatiquement : la situation est notée dans son historique.
  if v_order.status <> 'PAID'
     or exists (
       select 1
       from public.order_packages op
       join public.order_groups og on og.id = op.order_group_id
       where og.order_id = p_order_id
         and (
           op.status in ('PICKED_UP', 'IN_TRANSIT', 'DELIVERED', 'RETURNED', 'DAMAGED', 'LOST')
           or exists (
             select 1 from public.package_inventory_consumptions pic
             where pic.package_id = op.id
           )
         )
     )
     or exists (
       select 1
       from public.delivery_assignments da
       join public.order_packages op on op.id = da.package_id
       join public.order_groups og on og.id = op.order_group_id
       where og.order_id = p_order_id
         and da.status in ('PICKED_UP', 'IN_TRANSIT', 'DELIVERED', 'RETURNED', 'DAMAGED', 'LOST')
     ) then
    insert into public.order_events(order_id, actor_id, status, metadata)
    values (p_order_id, null, v_order.status, jsonb_build_object(
      'source', 'group_buy_failed',
      'cancel_skipped', true,
      'reason', 'order_not_cancellable_after_group_failure'
    ));
    return;
  end if;

  -- Stock réservé pour l'achat : libéré comme pour une annulation avant paiement.
  for v_item in
    select oi.product_id, oi.variant_id, sum(oi.quantity)::integer as qty
    from public.order_items oi
    join public.order_groups og on og.id = oi.order_group_id
    where og.order_id = p_order_id
    group by oi.product_id, oi.variant_id
  loop
    v_released := public.release_variant_inventory(v_item.product_id, v_item.variant_id, v_item.qty);
    if not coalesce(v_released, false) then
      insert into public.order_events(order_id, actor_id, status, metadata)
      values (p_order_id, null, v_order.status, jsonb_build_object(
        'source', 'group_buy_failed',
        'inventory_release_failed', true,
        'product_id', v_item.product_id,
        'variant_id', v_item.variant_id,
        'quantity', v_item.qty
      ));
    end if;
  end loop;

  with cancelled_assignments as (
    update public.delivery_assignments da
       set status = 'CANCELLED'
     where da.package_id in (
             select op.id
             from public.order_packages op
             join public.order_groups og on og.id = op.order_group_id
             where og.order_id = p_order_id
           )
       and da.status in ('CREATED', 'ASSIGNED', 'ACCEPTED', 'READY_FOR_PICKUP')
    returning da.id
  )
  insert into public.delivery_assignment_events(assignment_id, actor_id, event_type, metadata)
  select id, null::uuid, 'CANCELLED_BY_ORDER',
         jsonb_build_object('order_id', p_order_id, 'reason', 'group_buy_failed', 'actor_type', 'SYSTEM')
  from cancelled_assignments;

  update public.order_packages op
     set status = 'CANCELLED', updated_at = now()
    from public.order_groups og
   where og.id = op.order_group_id
     and og.order_id = p_order_id
     and op.status <> 'CANCELLED';

  update public.order_groups
     set status = 'CANCELLED'
   where order_id = p_order_id
     and status <> 'CANCELLED';

  with released_coupon_usage as (
    delete from public.coupon_usage
     where order_id = p_order_id
    returning coupon_id
  ),
  released_coupon_counts as (
    select coupon_id, count(*)::integer as usage_count
    from released_coupon_usage
    group by coupon_id
  )
  update public.coupons c
     set used_count = greatest(0, c.used_count - rc.usage_count)
    from released_coupon_counts rc
   where c.id = rc.coupon_id;

  update public.orders
     set status = 'CANCELLED', updated_at = now()
   where id = p_order_id;

  insert into public.order_events(order_id, actor_id, status, metadata)
  values (p_order_id, null, 'CANCELLED', jsonb_build_object(
    'source', 'group_buy_failed',
    'reason', 'group_buy_not_completed',
    'actor_type', 'SYSTEM'
  ));
end;
$function$;

revoke all on function private.cancel_cod_group_order(uuid) from public, anon, authenticated;

create or replace function private.close_expired_group_buys()
returns integer
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_group record;
  v_member record;
  v_closed integer := 0;
begin
  for v_group in
    select id from public.group_buys
    where status = 'OPEN' and ends_at <= now()
    for update skip locked
  loop
    update public.group_buys set status = 'FAILED', closed_at = now()
     where id = v_group.id;

    for v_member in
      select m.id, m.order_id,
             exists (
               select 1 from public.payments pa
               where pa.order_id = m.order_id
                 and pa.provider = 'CASH_ON_DELIVERY'
                 and pa.status = 'PROCESSING'
             ) as is_cod
      from public.group_buy_members m
      where m.group_buy_id = v_group.id and m.status = 'PAID'
      for update of m
    loop
      if v_member.is_cod then
        -- Paiement à la livraison : rien n'a été encaissé, donc aucun remboursement.
        update public.group_buy_members set status = 'CANCELLED'
         where id = v_member.id;
        perform private.cancel_cod_group_order(v_member.order_id);
      else
        update public.group_buy_members set status = 'REFUND_PENDING'
         where id = v_member.id;
        perform private.queue_group_buy_refund(v_member.order_id,
          'Achat groupé non complété : remboursement intégral');
      end if;
    end loop;
    v_closed := v_closed + 1;
  end loop;

  update public.group_buys g
     set status = 'CANCELLED', closed_at = now()
   where g.status = 'PENDING'
     and g.starts_at < now() - interval '2 hours'
     and not exists (select 1 from public.group_buy_members m
                     where m.group_buy_id = g.id and m.status = 'PAID');

  return v_closed;
end;
$function$;

create or replace function public.choose_cash_on_delivery(p_order_id uuid)
returns uuid
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_user uuid := (select auth.uid());
  v_order public.orders%rowtype;
  v_settings jsonb := public.cod_settings();
  v_payment uuid;
  v_group_status text;
  v_group_ends timestamptz;
begin
  perform private.require_active_account();
  if v_user is null then raise exception 'not_authenticated' using errcode = '42501'; end if;
  if not coalesce((v_settings ->> 'enabled')::boolean, false) then raise exception 'cod_disabled'; end if;
  if not exists (select 1 from public.orders where id = p_order_id and customer_id = v_user) then
    raise exception 'order_not_owned';
  end if;

  -- Achat groupé : le groupe est verrouillé avant la commande (même ordre que la clôture).
  -- Une commande ne peut être confirmée que si le groupe accepte encore des participants.
  select g.status, g.ends_at into v_group_status, v_group_ends
    from public.group_buy_members m
    join public.group_buys g on g.id = m.group_buy_id
   where m.order_id = p_order_id
   for update of g;
  if found and not (
       v_group_status in ('PENDING', 'SUCCESS')
       or (v_group_status = 'OPEN' and v_group_ends > now())
     ) then
    raise exception 'group_buy_unavailable';
  end if;

  select * into v_order from public.orders where id = p_order_id and customer_id = v_user for update;
  if not found then raise exception 'order_not_owned'; end if;
  if v_order.status <> 'PENDING_PAYMENT' then raise exception 'order_not_payable'; end if;
  if (select count(*) from public.delivery_incidents di
        join public.order_packages op on op.id = di.package_id
        join public.order_groups og on og.id = op.order_group_id
        join public.orders o2 on o2.id = og.order_id
       where o2.customer_id = v_user and di.reason in ('CUSTOMER_REFUSED', 'CUSTOMER_ABSENT')
         and di.created_at > now() - interval '90 days') >= 3 then
    raise exception 'cod_blocked_failed_deliveries';
  end if;
  if v_order.total > (v_settings ->> 'max_amount')::numeric then raise exception 'cod_amount_too_high'; end if;
  if (select count(*) from public.order_groups where order_id = p_order_id) <> 1 then
    raise exception 'cod_single_shop_only';
  end if;
  if (select count(*) from public.payments pa join public.orders o on o.id = pa.order_id
       where o.customer_id = v_user and pa.provider = 'CASH_ON_DELIVERY' and pa.status = 'PROCESSING')
     >= (v_settings ->> 'max_open_orders')::int then
    raise exception 'cod_too_many_open';
  end if;

  update public.payments set status = 'CANCELLED', updated_at = now()
   where order_id = p_order_id and status = 'PENDING';
  insert into public.payments(order_id, provider, amount, currency, status, metadata)
  values (p_order_id, 'CASH_ON_DELIVERY', v_order.total, 'XOF', 'PROCESSING',
          jsonb_build_object('gateway', 'CASH_ON_DELIVERY', 'chosen_at', now()))
  returning id into v_payment;

  update public.orders set status = 'PAID', updated_at = now() where id = p_order_id;
  update public.order_groups set status = 'PAID' where order_id = p_order_id and status = 'PENDING_PAYMENT';
  insert into public.order_events(order_id, actor_id, status, metadata)
  values (p_order_id, v_user, 'PAID', jsonb_build_object('payment_id', v_payment, 'cash_on_delivery', true));
  return v_payment;
end;
$function$;

commit;
