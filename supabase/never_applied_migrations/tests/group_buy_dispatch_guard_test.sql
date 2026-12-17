begin;

select plan(6);

select ok(
  to_regprocedure('private.guard_group_buy_dispatch()') is not null,
  'group-buy dispatch guard trigger function exists'
);

select ok(
  not has_function_privilege('authenticated','private.guard_group_buy_dispatch()','EXECUTE')
  and not has_function_privilege('anon','private.guard_group_buy_dispatch()','EXECUTE'),
  'dispatch guard cannot be called directly by API clients'
);

select ok(
  exists (
    select 1 from pg_trigger
    where tgname='guard_group_buy_order_dispatch' and not tgisinternal
  ),
  'orders cannot transition to preparation or dispatch without a successful group'
);

select ok(
  exists (
    select 1 from pg_trigger
    where tgname='guard_group_buy_group_dispatch' and not tgisinternal
  ),
  'seller order-group transitions are guarded'
);

select ok(
  exists (
    select 1 from pg_trigger
    where tgname='guard_group_buy_package_dispatch' and not tgisinternal
  )
  and exists (
    select 1 from pg_trigger
    where tgname='guard_group_buy_assignment_dispatch' and not tgisinternal
  ),
  'package and courier assignment transitions are guarded'
);

select ok(
  position('group_buy_waiting_for_four_paid_buyers' in
    pg_get_functiondef('private.guard_group_buy_dispatch()'::regprocedure)) > 0
  and position('gbo.status <> ''PAID''' in
    pg_get_functiondef('private.guard_group_buy_dispatch()'::regprocedure)) > 0
  and position('gb.status <> ''SUCCESS''' in
    pg_get_functiondef('private.guard_group_buy_dispatch()'::regprocedure)) > 0,
  'dispatch requires both paid customer order and a successful campaign'
);

select * from finish();
rollback;
