begin;
select plan(5);

select ok(
  not exists (
    select 1
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.proname in ('ad_daily_price', 'quote_restaurant_menu_item', 'snapshot_restaurant_item_customizations')
      and has_function_privilege('anon', p.oid, 'EXECUTE')
  ),
  'anon cannot execute the internal restaurant and ad price functions'
);

select ok(
  not exists (
    select 1
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and (p.proname like 'admin\_%' or p.proname like 'owner\_%' or p.proname like 'get\_admin%')
      and has_function_privilege('anon', p.oid, 'EXECUTE')
  ),
  'no administration or owner function is executable by anon'
);

select is(
  (
    select count(*)::int
    from (
      select tablename
      from pg_policies
      where schemaname = 'public'
        and cmd = 'SELECT'
        and 'authenticated'::name = any(roles)
        and tablename in (
          'bf_quartiers',
          'restaurant_menu_item_option_groups',
          'restaurant_menu_item_options',
          'restaurant_menu_items',
          'restaurant_menus',
          'restaurant_profiles'
        )
      group by tablename
      having count(*) > 1
    ) d
  ),
  0,
  'no restaurant or geography table keeps duplicate SELECT policies for authenticated'
);

select ok(
  (
    select count(*)
    from pg_policies
    where schemaname = 'public'
      and tablename = 'bf_quartiers'
      and policyname in ('bf_quartiers_admin_insert', 'bf_quartiers_admin_update', 'bf_quartiers_admin_delete')
  ) = 3,
  'bf_quartiers keeps administrator-only write policies'
);

select ok(
  exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'restaurant_menus' and policyname = 'restaurant_menus_read_anon'
  )
  and exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'restaurant_profiles' and policyname = 'restaurant_profiles_read_anon'
  ),
  'public restaurant reads remain available to anonymous visitors'
);

select * from finish();
rollback;
