begin;

select plan(7);

select ok(
  (select relrowsecurity from pg_class where oid = 'public.sellers'::regclass),
  'seller table remains protected by row-level security'
);

select ok(
  has_column_privilege('anon', 'public.sellers', 'id', 'SELECT')
  and not has_column_privilege('anon', 'public.sellers', 'user_id', 'SELECT')
  and not has_column_privilege('anon', 'public.sellers', 'business_name', 'SELECT')
  and not has_column_privilege('anon', 'public.sellers', 'business_phone', 'SELECT')
  and not has_column_privilege('anon', 'public.sellers', 'verification_status', 'SELECT')
  and not has_column_privilege('anon', 'public.sellers', 'created_at', 'SELECT')
  and not has_column_privilege('anon', 'public.sellers', 'updated_at', 'SELECT'),
  'anonymous catalog clients can reference seller IDs but cannot read seller identity or contact columns'
);

select ok(
  has_column_privilege('authenticated', 'public.sellers', 'id', 'SELECT')
  and has_column_privilege('authenticated', 'public.sellers', 'user_id', 'SELECT')
  and has_column_privilege('authenticated', 'public.sellers', 'business_name', 'SELECT')
  and has_column_privilege('authenticated', 'public.sellers', 'business_phone', 'SELECT')
  and not has_table_privilege('authenticated', 'public.sellers', 'INSERT'),
  'authenticated seller profile reads are column-scoped and do not grant table writes'
);

select ok(
  (select prosecdef from pg_proc where oid = 'private.auth_user_owns_shop(uuid)'::regprocedure)
  and pg_get_userbyid((select proowner from pg_proc where oid = 'private.auth_user_owns_shop(uuid)'::regprocedure)) = 'postgres'
  and exists (
    select 1
    from pg_proc p, unnest(coalesce(p.proconfig, array[]::text[])) cfg
    where p.oid = 'private.auth_user_owns_shop(uuid)'::regprocedure
      and cfg = 'search_path=""'
  )
  and has_function_privilege('authenticated', 'private.auth_user_owns_shop(uuid)', 'EXECUTE')
  and not has_function_privilege('anon', 'private.auth_user_owns_shop(uuid)', 'EXECUTE'),
  'shop ownership helper is a locked-down security definer available only to authenticated policy evaluation'
);

select ok(
  exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'shops'
      and policyname = 'shops_public_read' and 'anon' = any(roles)
  )
  and exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'shops'
      and policyname = 'shops_authenticated_read'
      and 'authenticated' = any(roles)
      and qual like '%auth_user_owns_shop%'
  )
  and not exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'shops'
      and policyname = 'shops_owner_read'
  ),
  'shop read policies separate public visibility from authenticated ownership checks'
);

select ok(
  exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'products'
      and policyname = 'products_read' and 'anon' = any(roles)
  )
  and exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'products'
      and policyname = 'products_authenticated_read'
      and 'authenticated' = any(roles)
      and qual like '%auth_user_owns_shop%'
  )
  and not exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'products'
      and policyname = 'products_owner_read'
  ),
  'product read policies use the private ownership helper instead of client reads from sellers'
);

select ok(
  exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'products'
      and policyname = 'products_owner_insert'
      and with_check like '%auth_user_owns_shop%'
  )
  and exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'products'
      and policyname = 'products_owner_update'
      and qual like '%auth_user_owns_shop%'
      and with_check like '%auth_user_owns_shop%'
  )
  and exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'shops'
      and policyname = 'shops_owner_update'
      and qual like '%auth_user_owns_shop%'
      and with_check like '%auth_user_owns_shop%'
  ),
  'seller product and shop mutations also use the scoped ownership helper'
);

select * from finish();
rollback;
