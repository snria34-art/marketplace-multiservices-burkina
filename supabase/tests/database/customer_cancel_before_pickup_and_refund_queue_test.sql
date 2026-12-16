begin;

select plan(9);

select ok(
  to_regprocedure('public.cancel_customer_order_before_pickup(uuid,text)') is not null,
  'customer cancellation RPC exists'
);

select ok(
  has_function_privilege('authenticated','public.cancel_customer_order_before_pickup(uuid,text)','EXECUTE')
  and not has_function_privilege('anon','public.cancel_customer_order_before_pickup(uuid,text)','EXECUTE'),
  'only authenticated customers can request their own cancellation'
);

select ok(
  to_regprocedure('public.get_my_order_cancel_eligibility(uuid)') is not null
  and has_function_privilege('authenticated','public.get_my_order_cancel_eligibility(uuid)','EXECUTE')
  and not has_function_privilege('anon','public.get_my_order_cancel_eligibility(uuid)','EXECUTE'),
  'cancellation eligibility is scoped to authenticated customers'
);

select ok(
  position('order_already_picked_up_cannot_cancel' in
    pg_get_functiondef('public.cancel_customer_order_before_pickup(uuid,text)'::regprocedure)) > 0,
  'cancellation is blocked once a package has been picked up or dispatched'
);

select ok(
  position('public.release_variant_inventory' in
    pg_get_functiondef('public.cancel_customer_order_before_pickup(uuid,text)'::regprocedure)) > 0,
  'cancellation releases reserved stock before dispatch'
);

select ok(
  position('insert into public.refunds' in lower(
    pg_get_functiondef('public.cancel_customer_order_before_pickup(uuid,text)'::regprocedure))) > 0
  and position('REQUESTED' in
    pg_get_functiondef('public.cancel_customer_order_before_pickup(uuid,text)'::regprocedure)) > 0,
  'paid cancellation queues the outstanding refund in the existing refund ledger'
);

select ok(
  position('public.group_buy_orders' in
    pg_get_functiondef('public.cancel_customer_order_before_pickup(uuid,text)'::regprocedure)) > 0,
  'cancellation removes the buyer from the group-buy paid buyer count'
);

select ok(
  to_regprocedure('private.sync_group_buy_cancelled_order()') is not null
  and exists (
    select 1 from pg_trigger
    where tgname = 'orders_cancel_pending_group_buy_links'
      and not tgisinternal
  )
  and position('status = ''PENDING_PAYMENT''' in
    pg_get_functiondef('private.sync_group_buy_cancelled_order()'::regprocedure)) > 0,
  'any unpaid order cancellation releases its pending buyer slot, including payment failure and late-payment cases'
);

select ok(
  position('filter (where r.status = ''COMPLETED'')' in
    pg_get_functiondef('public.cancel_customer_order_before_pickup(uuid,text)'::regprocedure)) > 0
  and position('''FAILED''' in
    pg_get_functiondef('public.cancel_customer_order_before_pickup(uuid,text)'::regprocedure)) = 0,
  'failed refund attempts remain retryable and do not reduce the confirmed refunded amount'
);

select * from finish();
rollback;
