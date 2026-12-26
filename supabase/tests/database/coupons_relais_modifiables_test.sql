-- Coupons et points relais modifiables (26 déc. 2026).
-- Comptes démo (seed.test.sql) : 0001 client, 0002 vendeur, 0009 équipe (propriétaire).
begin;
select plan(23);

update public.profiles set status = 'ACTIVE'::public.account_status
where id in ('10000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002',
             '10000000-0000-4000-8000-000000000009');
insert into public.admin_roles(name)
select 'Propriétaire'
where not exists (select 1 from public.admin_roles where name = 'Propriétaire');
insert into public.admin_users(user_id, admin_role_id, active)
select '10000000-0000-4000-8000-000000000009', id, true from public.admin_roles where name = 'Propriétaire'
on conflict (user_id) do update set admin_role_id = excluded.admin_role_id, active = true;
delete from private.code_elevations where user_id = '10000000-0000-4000-8000-000000000009';

create or replace function pg_temp.as_user(p_id text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_id, 'role', 'authenticated')::text, true);
$$;

create temporary table t_ids (k text primary key, id uuid) on commit drop;

-- 1. Coupon de boutique ------------------------------------------------------
select pg_temp.as_user('10000000-0000-4000-8000-000000000002');
insert into t_ids
select 'seller', public.create_seller_coupon('EDITVENDEUR26', 'PERCENT', 10, 0, 5, now(), now() + interval '10 days');

select lives_ok($$select public.update_seller_coupon((select id from t_ids where k = 'seller'),
    15, 5000, 20, now(), now() + interval '20 days')$$,
  'the seller edits their own coupon');
select is((select discount_value::int || '/' || min_order_amount::int || '/' || max_uses || '/' || code::text || '/' || discount_type
             from public.coupons where id = (select id from t_ids where k = 'seller')),
  '15/5000/20/EDITVENDEUR26/PERCENT', 'value, minimum and max uses change; code and type stay');
select ok((select ends_at > now() + interval '19 days' from public.coupons where id = (select id from t_ids where k = 'seller')),
  'the end date changes');

select throws_ok($$select public.update_seller_coupon((select id from t_ids where k = 'seller'), 120, 0, null, null, null)$$,
  'P0001', 'percent_too_high', 'a percent above 100 is refused');
select throws_ok($$select public.update_seller_coupon((select id from t_ids where k = 'seller'), 0, 0, null, null, null)$$,
  'P0001', 'discount_value_invalid', 'a zero discount is refused');
select throws_ok($$select public.update_seller_coupon((select id from t_ids where k = 'seller'), 10, -1, null, null, null)$$,
  'P0001', 'min_order_invalid', 'a negative minimum is refused');
select throws_ok($$select public.update_seller_coupon((select id from t_ids where k = 'seller'), 10, 0, null, now(), now() - interval '1 day')$$,
  'P0001', 'coupon_dates_invalid', 'an end before the start is refused');

update public.coupons set used_count = 4 where id = (select id from t_ids where k = 'seller');
select throws_ok($$select public.update_seller_coupon((select id from t_ids where k = 'seller'), 10, 0, 3, null, null)$$,
  'P0001', 'max_uses_below_used', 'max uses cannot go below the uses already made');
select lives_ok($$select public.update_seller_coupon((select id from t_ids where k = 'seller'), 10, 0, 4, null, null)$$,
  'max uses equal to the uses already made is accepted');

select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select throws_ok($$select public.update_seller_coupon((select id from t_ids where k = 'seller'), 50, 0, null, null, null)$$,
  'P0001', 'coupon_not_owned', 'another account cannot edit the seller coupon');

-- 2. Coupon plateforme -------------------------------------------------------
with c as (
  insert into public.coupons(seller_id, code, discount_type, discount_value, min_order_amount, max_uses, used_count, starts_at, ends_at, active)
  values (null, 'EDITPLATEFORME26', 'FIXED', 1000, 5000, 10, 2, now(), now() + interval '10 days', true)
  returning id
)
insert into t_ids select 'platform', id from c;

select throws_ok($$select public.admin_update_platform_coupon((select id from t_ids where k = 'platform'), 500, 5000, null, null, null)$$,
  'P0001', 'admin_required', 'a customer cannot edit a platform coupon');

select pg_temp.as_user('10000000-0000-4000-8000-000000000009');
select throws_ok($$select public.admin_update_platform_coupon((select id from t_ids where k = 'platform'), 500, 5000, null, null, null)$$,
  'P0001', 'personal_code_required', 'editing a platform coupon needs the personal code');
insert into private.code_elevations(user_id, expires_at)
values ('10000000-0000-4000-8000-000000000009', now() + interval '5 minutes')
on conflict (user_id) do update set expires_at = excluded.expires_at;

select lives_ok($$select public.admin_update_platform_coupon((select id from t_ids where k = 'platform'), 1500, 6000, 30, null, now() + interval '40 days')$$,
  'the team edits a platform coupon');
select is((select discount_value::int || '/' || min_order_amount::int || '/' || max_uses from public.coupons where id = (select id from t_ids where k = 'platform')),
  '1500/6000/30', 'the platform coupon is updated');
select throws_ok($$select public.admin_update_platform_coupon((select id from t_ids where k = 'platform'), 7000, 6000, null, null, null)$$,
  'P0001', 'discount_above_minimum', 'a fixed discount must stay under the minimum');
select throws_ok($$select public.admin_update_platform_coupon((select id from t_ids where k = 'platform'), 1000, 5000, 1, null, null)$$,
  'P0001', 'max_uses_below_used', 'platform max uses cannot go below the uses already made');
select throws_ok($$select public.admin_update_platform_coupon((select id from t_ids where k = 'seller'), 10, 0, null, null, null)$$,
  'P0001', 'coupon_not_found', 'the team edit does not touch seller coupons');

-- 3. Points relais -----------------------------------------------------------
insert into t_ids
select 'point', public.owner_upsert_pickup_point(null, 'Relais test modif', 'Près du marché', 'Ouagadougou',
  null, null, '8h-18h', null, true);
select lives_ok($$select public.owner_upsert_pickup_point((select id from t_ids where k = 'point'), 'Relais test modifié',
    'Face à la pharmacie', 'Ouagadougou', 12.3714, -1.5197, '7h-19h', null, false)$$,
  'the owner edits an existing pickup point');
select is((select name || '/' || latitude || '/' || longitude || '/' || active from public.pickup_points where id = (select id from t_ids where k = 'point')),
  'Relais test modifié/12.3714/-1.5197/false', 'name, position and active flag are updated');
select throws_ok($$select public.owner_upsert_pickup_point((select id from t_ids where k = 'point'), 'Relais test',
    null, null, 120, -1.5, null, null, true)$$,
  'P0001', 'pickup_point_position_invalid', 'a latitude out of range is refused');
select ok(public.owner_list_pickup_points() @> jsonb_build_array(jsonb_build_object('id', (select id from t_ids where k = 'point'), 'active', false)),
  'the owner list includes closed points');

-- 4. Droits ------------------------------------------------------------------
select ok(not has_function_privilege('anon', 'public.update_seller_coupon(uuid,numeric,numeric,integer,timestamptz,timestamptz)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.admin_update_platform_coupon(uuid,numeric,numeric,integer,timestamptz,timestamptz)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.owner_list_pickup_points()', 'EXECUTE')
  and has_function_privilege('authenticated', 'public.update_seller_coupon(uuid,numeric,numeric,integer,timestamptz,timestamptz)', 'EXECUTE'),
  'only signed-in accounts can call the new functions');
select ok(exists(select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'shop_media_owner_read')
  and exists(select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'shop_media_admin_read'),
  'sellers and the team can read shop photos under review');

select * from finish();
rollback;
