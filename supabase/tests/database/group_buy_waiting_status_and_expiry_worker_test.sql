begin;

select plan(8);

select ok(
  to_regprocedure('public.get_my_group_buy_order_status(uuid)') is not null,
  'group-buy order status RPC exists with product context'
);

select ok(
  has_function_privilege('authenticated','public.get_my_group_buy_order_status(uuid)','EXECUTE')
  and not has_function_privilege('anon','public.get_my_group_buy_order_status(uuid)','EXECUTE'),
  'group-buy order status is customer-authenticated only'
);

select ok(
  position('gbo.customer_id = (select auth.uid())' in
    pg_get_functiondef('public.get_my_group_buy_order_status(uuid)'::regprocedure)) > 0,
  'the order-status RPC returns only the requesting customer order'
);

select ok(
  to_regprocedure('private.expire_group_buy_campaigns_internal()') is not null
  and not has_function_privilege('authenticated','private.expire_group_buy_campaigns_internal()','EXECUTE'),
  'group-buy expiry worker is private'
);

select ok(
  position('interval ''48 hours''' in
    pg_get_functiondef('public.prepare_group_buy_order(uuid,uuid)'::regprocedure)) = 0
  and position('group_deadline_at' in
    pg_get_functiondef('private.record_paid_group_buy_order()'::regprocedure)) > 0,
  'the 48-hour deadline is initialized from the first successful paid-order transition'
);

select ok(
  position('refunds' in lower(pg_get_functiondef('private.expire_group_buy_campaigns_internal()'::regprocedure))) > 0
  and position('REQUESTED' in pg_get_functiondef('private.expire_group_buy_campaigns_internal()'::regprocedure)) > 0,
  'expiry queues full refunds in the existing refund ledger instead of claiming provider confirmation'
);

select ok(
  position('CONFIRMED' in pg_get_functiondef('private.expire_group_buy_campaigns_internal()'::regprocedure)) > 0
  and position('PREPARING' in pg_get_functiondef('private.expire_group_buy_campaigns_internal()'::regprocedure)) > 0
  and position('READY_FOR_PICKUP' in pg_get_functiondef('private.expire_group_buy_campaigns_internal()'::regprocedure)) > 0,
  'expiry cancels acknowledged and prepared orders before any courier pickup'
);

select ok(
  position('filter (where r.status = ''completed'')' in
    lower(pg_get_functiondef('private.expire_group_buy_campaigns_internal()'::regprocedure))) > 0
  and position(
    'r.statusin(''requested'',''approved'',''pending'',''processing'',''failed'')'
    in replace(
      lower(pg_get_functiondef('private.expire_group_buy_campaigns_internal()'::regprocedure)),
      ' ',
      ''
    )
  ) = 0
  and position(
    'r.statusin(''requested'',''approved'',''pending'',''processing'')'
    in replace(
      lower(pg_get_functiondef('private.expire_group_buy_campaigns_internal()'::regprocedure)),
      ' ',
      ''
    )
  ) > 0,
  'failed refund attempts are not mistaken for completed refunds or permanent in-flight requests'
);

select * from finish();
rollback;
