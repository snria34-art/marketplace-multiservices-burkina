begin;

drop function if exists public.get_my_group_buy_order_status(uuid);
create function public.get_my_group_buy_order_status(p_order_id uuid)
returns table(
  order_id uuid,
  order_status text,
  group_buy_id uuid,
  product_id uuid,
  group_title text,
  group_price numeric,
  minimum_buyers integer,
  paid_buyers bigint,
  group_status text,
  group_deadline_at timestamptz,
  activity jsonb
)
language sql
stable
security definer
set search_path = ''
as $function$
  select
    o.id,
    o.status::text,
    gb.id,
    gb.product_id,
    gb.title,
    gb.group_price,
    coalesce(gb.minimum_buyers, 4),
    (
      select count(distinct gbo2.customer_id)
      from public.group_buy_orders gbo2
      where gbo2.group_buy_id = gb.id
        and gbo2.status = 'PAID'
    ),
    gb.status,
    gb.group_deadline_at,
    coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'label', 'Acheteur confirmé',
          'paid_at', recent.paid_at
        )
        order by recent.paid_at desc
      )
      from (
        select gbo3.paid_at
        from public.group_buy_orders gbo3
        where gbo3.group_buy_id = gb.id
          and gbo3.status = 'PAID'
        order by gbo3.paid_at desc
        limit 6
      ) recent
    ), '[]'::jsonb)
  from public.group_buy_orders gbo
  join public.orders o on o.id = gbo.order_id
  join public.group_buys gb on gb.id = gbo.group_buy_id
  where gbo.order_id = p_order_id
    and gbo.customer_id = (select auth.uid())
  limit 1;
$function$;

revoke all on function public.get_my_group_buy_order_status(uuid)
  from public, anon;
grant execute on function public.get_my_group_buy_order_status(uuid)
  to authenticated;

-- Expire incomplete groups and queue full refunds through the existing refund
-- ledger. The external payment refund remains asynchronous and is not claimed
-- complete until the payment provider confirms it.
create or replace function private.expire_group_buy_campaigns_internal()
returns integer
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_campaign_id uuid;
  v_campaign public.group_buys%rowtype;
  v_link record;
  v_order_id uuid;
  v_item record;
  v_payment record;
  v_refunded numeric;
  v_refund_inflight boolean;
  v_refund_remaining numeric;
  v_buyer_count integer;
  v_paid_quantity integer;
  v_expired integer := 0;
begin
  -- Prevent two cron invocations from processing the same campaigns at once.
  if not pg_try_advisory_xact_lock(29112026, 1510) then
    return 0;
  end if;

  for v_campaign_id in
    select gb.id
    from public.group_buys gb
    where gb.status = 'OPEN'
      and gb.group_deadline_at is not null
      and gb.group_deadline_at <= now()
    order by gb.group_deadline_at, gb.id
  loop
    -- Match the payment webhook/courier lock order: payment, assignment,
    -- package, order, group-buy order, then campaign. Never lock the campaign
    -- first, because the PAID-order trigger updates it after locking the order.
    for v_link in
      select gbo.order_id
      from public.group_buy_orders gbo
      where gbo.group_buy_id = v_campaign_id
        and gbo.status in ('PENDING_PAYMENT','PAID')
      order by gbo.order_id
    loop
      perform 1
      from public.payments p
      where p.order_id = v_link.order_id
      order by p.id
      for update;

      perform 1
      from public.delivery_assignments da
      join public.order_packages op on op.id = da.package_id
      join public.order_groups og on og.id = op.order_group_id
      where og.order_id = v_link.order_id
      order by da.id
      for update of da;

      perform 1
      from public.order_packages op
      join public.order_groups og on og.id = op.order_group_id
      where og.order_id = v_link.order_id
      order by op.id
      for update of op;

      perform 1
      from public.orders o
      where o.id = v_link.order_id
      for update;

      perform 1
      from public.group_buy_orders gbo
      where gbo.group_buy_id = v_campaign_id
        and gbo.order_id = v_link.order_id
      for update;
    end loop;

    select * into v_campaign
    from public.group_buys
    where id = v_campaign_id
    for update;

    if not found
       or v_campaign.status <> 'OPEN'
       or v_campaign.group_deadline_at is null
       or v_campaign.group_deadline_at > now() then
      continue;
    end if;

    select
      count(distinct gbo.customer_id),
      coalesce(sum(gbo.quantity), 0)::integer
    into v_buyer_count, v_paid_quantity
    from public.group_buy_orders gbo
    where gbo.group_buy_id = v_campaign_id
      and gbo.status = 'PAID';

    if v_buyer_count >= coalesce(v_campaign.minimum_buyers, 4) then
      update public.group_buys
      set current_quantity = least(target_quantity, v_paid_quantity),
          status = 'SUCCESS'
      where id = v_campaign_id;
      continue;
    end if;

    -- An already collected parcel is never cancelled or recalled by the
    -- expiry job; it is left for the operations team to reconcile.
    if exists (
      select 1
      from public.group_buy_orders gbo
      join public.order_groups og on og.order_id = gbo.order_id
      join public.order_packages op on op.order_group_id = og.id
      where gbo.group_buy_id = v_campaign_id
        and op.status::text in (
          'PICKED_UP','IN_TRANSIT','DELIVERED','RETURNED','DAMAGED','LOST'
        )
    ) then
      continue;
    end if;

    update public.group_buys
    set status = 'FAILED'
    where id = v_campaign_id;

    for v_link in
      select gbo.id as link_id, gbo.order_id, gbo.status as link_status
      from public.group_buy_orders gbo
      where gbo.group_buy_id = v_campaign_id
        and gbo.status in ('PENDING_PAYMENT','PAID')
      order by gbo.order_id
      for update
    loop
      select * into v_campaign
      from public.group_buys
      where id = v_campaign_id;

      for v_item in
        select oi.product_id, oi.variant_id, sum(oi.quantity)::integer as qty
        from public.order_items oi
        join public.order_groups og on og.id = oi.order_group_id
        where og.order_id = v_link.order_id
        group by oi.product_id, oi.variant_id
      loop
        if not public.release_variant_inventory(
          v_item.product_id,
          v_item.variant_id,
          v_item.qty
        ) then
          raise exception 'group_buy_inventory_release_failed';
        end if;
      end loop;

      with cancelled_assignments as (
        update public.delivery_assignments da
        set status = 'CANCELLED'
        where da.package_id in (
          select op.id
          from public.order_packages op
          join public.order_groups og on og.id = op.order_group_id
          where og.order_id = v_link.order_id
        )
          and da.status::text in ('CREATED','ASSIGNED','ACCEPTED','READY_FOR_PICKUP')
        returning da.id
      )
      insert into public.delivery_assignment_events(
        assignment_id, actor_id, event_type, metadata
      )
      select
        id,
        null,
        'CANCELLED_BY_ORDER',
        jsonb_build_object('group_buy_id', v_campaign_id)
      from cancelled_assignments;

      update public.order_packages op
      set status = 'CANCELLED', updated_at = now()
      from public.order_groups og
      where og.id = op.order_group_id
        and og.order_id = v_link.order_id
        and op.status::text in (
          'CREATED','READY_FOR_PICKUP','ASSIGNED','ACCEPTED'
        );

      update public.order_groups
      set status = 'CANCELLED'
      where order_id = v_link.order_id
        and status::text <> 'CANCELLED';

      if v_link.link_status = 'PAID' then
        for v_payment in
          select p.id, p.amount, p.currency
          from public.payments p
          where p.order_id = v_link.order_id
            and p.status in ('SUCCEEDED','PARTIALLY_REFUNDED')
          order by p.id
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
              v_link.order_id,
              v_refund_remaining,
              v_payment.currency,
              'Group-buy failed after 48 hours; outstanding full customer refund queued',
              'REQUESTED'
            );
          end if;
        end loop;

        update public.group_buy_orders
        set status = 'REFUND_PENDING'
        where id = v_link.link_id;
      else
        update public.group_buy_orders
        set status = 'CANCELLED'
        where id = v_link.link_id;
      end if;

      with released_coupon_usage as (
        delete from public.coupon_usage
        where order_id = v_link.order_id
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
      where id = v_link.order_id
        and status::text in (
          'PENDING_PAYMENT','PAID','CONFIRMED','PREPARING','READY_FOR_PICKUP'
        );

      insert into public.order_events(order_id, actor_id, status, metadata)
      values(
        v_link.order_id,
        null,
        'CANCELLED',
        jsonb_build_object(
          'source', 'group_buy_expiry',
          'group_buy_id', v_campaign_id,
          'refund_state',
            case when v_link.link_status = 'PAID' then 'REQUESTED' else 'NOT_REQUIRED' end
        )
      );
    end loop;

    v_expired := v_expired + 1;
  end loop;

  return v_expired;
end;
$function$;

alter function private.expire_group_buy_campaigns_internal() owner to postgres;
revoke all on function private.expire_group_buy_campaigns_internal()
  from public, anon, authenticated;

do $schedule$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    if not exists (
      select 1 from cron.job where jobname = 'expire-incomplete-group-buys'
    ) then
      perform cron.schedule(
        'expire-incomplete-group-buys',
        '* * * * *',
        'select private.expire_group_buy_campaigns_internal();'
      );
    end if;
  end if;
end;
$schedule$;

commit;
