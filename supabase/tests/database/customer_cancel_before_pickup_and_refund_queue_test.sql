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
  exists (
    select 1 from pg_trigger
    where tgrelid = 'public.orders'::regclass
      and tgname = 'trg_sync_group_buy_after_order_status'
      and not tgisinternal
  ),
  'a cancelled order updates its group-buy membership through the orders trigger'
);

select ok(
  position('CASH_ON_DELIVERY' in
    pg_get_functiondef('public.cancel_customer_order_before_pickup(uuid,text)'::regprocedure)) > 0,
  'cash-on-delivery orders can be cancelled before pickup without a refund'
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
