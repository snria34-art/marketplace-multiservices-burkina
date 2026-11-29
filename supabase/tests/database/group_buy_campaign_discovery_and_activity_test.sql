begin;

select plan(7);

select ok(
  to_regprocedure('public.create_group_buy_campaign(uuid,numeric)') is not null,
  'seller group-buy campaign RPC exists'
);

select ok(
  has_function_privilege('authenticated','public.create_group_buy_campaign(uuid,numeric)','EXECUTE')
  and not has_function_privilege('anon','public.create_group_buy_campaign(uuid,numeric)','EXECUTE'),
  'campaign creation is authenticated-only'
);

select ok(
  has_function_privilege('anon','public.get_open_group_buys(uuid)','EXECUTE')
  and has_function_privilege('authenticated','public.get_open_group_buys(uuid)','EXECUTE'),
  'public catalogue can discover open group-buy offers'
);

select ok(
  to_regprocedure('public.get_my_group_buy_order_status(uuid)') is not null
  and has_function_privilege('authenticated','public.get_my_group_buy_order_status(uuid)','EXECUTE')
  and not has_function_privilege('anon','public.get_my_group_buy_order_status(uuid)','EXECUTE'),
  'only authenticated customers can query their own order progress'
);

select ok(
  position('gbo.customer_id = (select auth.uid())' in
    pg_get_functiondef('public.get_my_group_buy_order_status(uuid)'::regprocedure)) > 0,
  'order progress is scoped to the requesting customer'
);

select ok(
  position('Acheteur confirmé' in
    pg_get_functiondef('public.get_my_group_buy_order_status(uuid)'::regprocedure)) > 0
  and position('Acheteur confirmé' in
    pg_get_functiondef('public.get_open_group_buys(uuid)'::regprocedure)) > 0,
  'both customer and public activity feeds expose generic buyer labels, not identities'
);

select ok(
  exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'group_buys'
  ),
  'group-buy progress is published for realtime product updates'
);

select * from finish();
rollback;
