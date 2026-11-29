begin;

create or replace function public.get_my_order_cancel_eligibility(p_order_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select exists (
    select 1
    from public.orders o
    where o.id = p_order_id
      and o.customer_id = (select auth.uid())
      and o.status::text in (
        'PENDING_PAYMENT','PAID','CONFIRMED','PREPARING','READY_FOR_PICKUP'
      )
      and not exists (
        select 1
        from public.order_groups og
        join public.order_packages op on op.order_group_id = og.id
        where og.order_id = o.id
          and op.status::text in (
            'PICKED_UP','IN_TRANSIT','DELIVERED','RETURNED','DAMAGED','LOST'
          )
      )
      and not exists (
        select 1
        from public.delivery_assignments da
        join public.order_packages op on op.id = da.package_id
        join public.order_groups og on og.id = op.order_group_id
        where og.order_id = o.id
          and da.status::text in (
            'PICKED_UP','IN_TRANSIT','DELIVERED','RETURNED','DAMAGED','LOST'
          )
      )
      and not exists (
        select 1
        from public.order_groups og
        join public.order_packages op on op.order_group_id = og.id
        join public.package_inventory_consumptions pic on pic.package_id = op.id
        where og.order_id = o.id
      )
  );
$function$;

revoke all on function public.get_my_order_cancel_eligibility(uuid)
  from public, anon;
grant execute on function public.get_my_order_cancel_eligibility(uuid)
  to authenticated;

create or replace function public.cancel_customer_order_before_pickup(
  p_order_id uuid,
  p_reason text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid := (select auth.uid());
  v_order public.orders%rowtype;
  v_item record;
  v_assignment record;
  v_payment record;
  v_refunded numeric;
  v_refund_inflight boolean;
  v_refund_remaining numeric;
  v_coupon_id uuid;
begin
  perform private.require_active_account();

  if v_user is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  if p_order_id is null
     or nullif(trim(p_reason), '') is null
     or length(trim(p_reason)) > 500 then
    raise exception 'cancellation_reason_required' using errcode = '22023';
  end if;

  if not exists (
    select 1 from public.orders
    where id = p_order_id and customer_id = v_user
  ) then
    raise exception 'order_not_found_or_not_owned' using errcode = '42501';
  end if;

  -- Lock in the same order used by payment webhooks and courier pickup:
  -- payment -> assignment -> package -> order. This avoids introducing a
  -- deadlock with a payment callback or a courier confirming pickup.
  perform 1
  from public.payments p
  where p.order_id = p_order_id
  order by p.id
  for update;

  perform 1
  from public.delivery_assignments da
  join public.order_packages op on op.id = da.package_id
  join public.order_groups og on og.id = op.order_group_id
  where og.order_id = p_order_id
  order by da.id
  for update of da;

  perform 1
  from public.order_packages op
  join public.order_groups og on og.id = op.order_group_id
  where og.order_id = p_order_id
  order by op.id
  for update of op;

  select * into v_order
  from public.orders
  where id = p_order_id
    and customer_id = v_user
  for update;

  if not found then
    raise exception 'order_not_found_or_not_owned' using errcode = '42501';
  end if;

  if v_order.status::text = 'CANCELLED' then
    return true;
  end if;

  if v_order.status::text = 'PENDING_PAYMENT' then
    return public.cancel_unpaid_order(p_order_id);
  end if;

  if v_order.status::text not in (
    'PAID','CONFIRMED','PREPARING','READY_FOR_PICKUP'
  ) then
    raise exception 'order_not_cancellable_at_current_status'
      using errcode = '22023';
  end if;

  if exists (
    select 1
    from public.order_groups og
    join public.order_packages op on op.order_group_id = og.id
    where og.order_id = p_order_id
      and op.status::text in (
        'PICKED_UP','IN_TRANSIT','DELIVERED','RETURNED','DAMAGED','LOST'
      )
  ) or exists (
    select 1
    from public.delivery_assignments da
    join public.order_packages op on op.id = da.package_id
    join public.order_groups og on og.id = op.order_group_id
    where og.order_id = p_order_id
      and da.status::text in (
        'PICKED_UP','IN_TRANSIT','DELIVERED','RETURNED','DAMAGED','LOST'
      )
  ) then
    raise exception 'order_already_picked_up_cannot_cancel'
      using errcode = '22023';
  end if;

  if exists (
    select 1
    from public.order_groups og
    join public.order_packages op on op.order_group_id = og.id
    join public.package_inventory_consumptions pic on pic.package_id = op.id
    where og.order_id = p_order_id
  ) then
    raise exception 'order_inventory_already_consumed_cannot_cancel'
      using errcode = '22023';
  end if;

  -- Lock and verify the payment before making any cancellation changes.
  if not exists (
    select 1
    from public.payments p
    where p.order_id = p_order_id
      and p.status in ('SUCCEEDED','PARTIALLY_REFUNDED')
    for update
  ) then
    raise exception 'successful_payment_not_found' using errcode = '22023';
  end if;

  for v_item in
    select
      oi.product_id,
      oi.variant_id,
      sum(oi.quantity)::integer as qty
    from public.order_items oi
    join public.order_groups og on og.id = oi.order_group_id
    where og.order_id = p_order_id
    group by oi.product_id, oi.variant_id
  loop
    if not public.release_variant_inventory(
      v_item.product_id,
      v_item.variant_id,
      v_item.qty
    ) then
      raise exception 'reserved_inventory_release_failed';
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
      and da.status::text in ('CREATED','ASSIGNED','ACCEPTED','READY_FOR_PICKUP')
    returning da.id
  )
  insert into public.delivery_assignment_events(
    assignment_id, actor_id, event_type, metadata
  )
  select
    id,
    v_user,
    'CANCELLED_BY_ORDER',
    jsonb_build_object('order_id', p_order_id, 'reason', trim(p_reason))
  from cancelled_assignments;

  update public.order_packages op
  set status = 'CANCELLED', updated_at = now()
  from public.order_groups og
  where og.id = op.order_group_id
    and og.order_id = p_order_id
    and op.status::text in ('CREATED','READY_FOR_PICKUP','ASSIGNED','ACCEPTED');

  update public.order_groups
  set status = 'CANCELLED'
  where order_id = p_order_id
    and status::text <> 'CANCELLED';

  -- Release any coupon reservation made by checkout.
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

  -- Refunds are queued in the established ledger. Provider completion is
  -- asynchronous and remains visible in the customer's refund history.
  for v_payment in
    select p.id, p.amount, p.currency
    from public.payments p
    where p.order_id = p_order_id
      and p.status in ('SUCCEEDED','PARTIALLY_REFUNDED')
    for update
  loop
    select
      coalesce(sum(r.amount) filter (where r.status = 'COMPLETED'), 0),
      coalesce(bool_or(r.status in ('REQUESTED','APPROVED','PENDING','PROCESSING')), false)
    into v_refunded, v_refund_inflight
    from public.refunds r
    where r.payment_id = v_payment.id
      and r.status not in ('REJECTED','CANCELLED');

    v_refund_remaining := greatest(0, v_payment.amount - v_refunded);
    if not v_refund_inflight and v_refund_remaining > 0 then
      insert into public.refunds(
        payment_id, order_id, amount, currency, reason, status
      )
      values(
        v_payment.id,
        p_order_id,
        v_refund_remaining,
        v_payment.currency,
        'Customer cancelled before courier pickup: ' || trim(p_reason),
        'REQUESTED'
      );
    end if;
  end loop;

  update public.group_buy_orders
  set status = case
    when status = 'PAID' then 'REFUND_PENDING'
    else 'CANCELLED'
  end
  where order_id = p_order_id
    and status in ('PENDING_PAYMENT','PAID');

  -- Recalculate buyer count after a paid group-buy member cancels.
  update public.group_buys gb
  set current_quantity = least(
        gb.target_quantity,
        coalesce((
          select sum(gbo.quantity)::integer
          from public.group_buy_orders gbo
          where gbo.group_buy_id = gb.id
            and gbo.status = 'PAID'
        ), 0)
      ),
      status = case
        when (
          select count(distinct gbo.customer_id)
          from public.group_buy_orders gbo
          where gbo.group_buy_id = gb.id
            and gbo.status = 'PAID'
        ) >= coalesce(gb.minimum_buyers, 4) then 'SUCCESS'
        else 'OPEN'
      end
  where gb.id in (
    select group_buy_id
    from public.group_buy_orders
    where order_id = p_order_id
  )
    and gb.status in ('OPEN','SUCCESS');

  update public.orders
  set status = 'CANCELLED',
      updated_at = now()
  where id = p_order_id;

  insert into public.order_events(order_id, actor_id, status, metadata)
  values(
    p_order_id,
    v_user,
    'CANCELLED',
    jsonb_build_object(
      'source', 'customer_cancel_before_pickup',
      'reason', trim(p_reason),
      'refund_state', 'REQUESTED'
    )
  );

  return true;
end;
$function$;

revoke all on function public.cancel_customer_order_before_pickup(uuid,text)
  from public, anon;
grant execute on function public.cancel_customer_order_before_pickup(uuid,text)
  to authenticated;

commit;
