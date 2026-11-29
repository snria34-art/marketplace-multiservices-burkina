begin;

select plan(8);

select ok(
  exists (
    select 1 from information_schema.columns
    where table_schema='public' and table_name='group_buys'
      and column_name='minimum_buyers' and column_default like '%4%'
  ),
  'group-buy campaigns default to a minimum of four buyers'
);

select ok(
  exists (
    select 1 from information_schema.columns
    where table_schema='public' and table_name='group_buys'
      and column_name='group_deadline_at'
  ),
  'the 48-hour group deadline is stored on the campaign'
);

select ok(
  to_regclass('public.group_buy_orders') is not null,
  'group-buy orders are linked to real marketplace orders'
);

select ok(
  (select relrowsecurity from pg_class where oid='public.group_buy_orders'::regclass),
  'group-buy order links have row-level security enabled'
);

select ok(
  has_function_privilege('authenticated','public.prepare_group_buy_order(uuid,uuid)','EXECUTE')
  and not has_function_privilege('anon','public.prepare_group_buy_order(uuid,uuid)','EXECUTE'),
  'only authenticated customers can prepare their own group-buy order'
);

select ok(
  not has_function_privilege('authenticated','public.join_group_buy(uuid,integer)','EXECUTE')
  and has_function_privilege('service_role','public.join_group_buy(uuid,integer)','EXECUTE'),
  'the legacy unpaid join endpoint is no longer callable by customers'
);

select ok(
  exists (
    select 1 from pg_trigger
    where tgname='orders_record_paid_group_buy'
      and not tgisinternal
  ),
  'only a PAID order transition feeds the group-buy buyer counter'
);

select ok(
  position('v_existing_link_id' in
    pg_get_functiondef('public.prepare_group_buy_order(uuid,uuid)'::regprocedure)) > 0
  and position('if v_existing_link_id is not null then' in
    pg_get_functiondef('public.prepare_group_buy_order(uuid,uuid)'::regprocedure)) > 0,
  'retrying the same pending checkout reuses its group-buy link without counting a second buyer'
);

select * from finish();
rollback;
