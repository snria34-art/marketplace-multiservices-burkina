-- Lot 1 : l'argent (28 déc. 2026).
-- Comptes démo (seed.test.sql) : 0002 vendeur (Boutique Démo), 0003 livreur,
-- 0009 administrateur (propriétaire ici).
begin;
select plan(17);

update public.profiles set status = 'ACTIVE'::public.account_status
where id in ('10000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000003',
             '10000000-0000-4000-8000-000000000009');
insert into public.admin_roles(name)
select 'Propriétaire'
where not exists (select 1 from public.admin_roles where name = 'Propriétaire');
insert into public.admin_users(user_id, admin_role_id, active)
select '10000000-0000-4000-8000-000000000009', id, true from public.admin_roles where name = 'Propriétaire'
on conflict (user_id) do update set admin_role_id = excluded.admin_role_id, active = true;
insert into public.courier_applications(user_id, vehicle_type, zone, phone, status, available)
values ('10000000-0000-4000-8000-000000000003', 'MOTO', 'Gounghin', '70000003', 'APPROVED', true)
on conflict (user_id) do update set status = 'APPROVED', available = true, payout_phone = null, payout_provider = null;
delete from private.code_elevations
where user_id in ('10000000-0000-4000-8000-000000000003', '10000000-0000-4000-8000-000000000009');

create or replace function pg_temp.as_user(p_id text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_id, 'role', 'authenticated')::text, true);
$$;
create or replace function pg_temp.as_system() returns void language sql as $$
  select set_config('request.jwt.claims', '', true);
$$;

create temporary table t as
select gen_random_uuid() as product_id,
       (select sh.id from public.shops sh join public.sellers s on s.id = sh.seller_id
         where s.user_id = '10000000-0000-4000-8000-000000000002' order by sh.created_at limit 1) as shop_id;
create temporary table t_ctx (k text primary key, v text);

alter table public.products disable trigger user;
insert into public.products(id, shop_id, category_id, name, slug, price, status)
select product_id, shop_id, coalesce((select id from public.categories where slug = 'epicerie-et-alimentation--viandes-et-poissons'), (select id from public.categories order by created_at limit 1)),
       'Article lot 1', 'lot1-test-' || left(product_id::text, 8), 2000, 'ACTIVE' from t;
alter table public.products enable trigger user;
insert into public.inventory(product_id, quantity, reserved_quantity)
select product_id, 10, 0 from t
on conflict (product_id) do update set quantity = 10, reserved_quantity = 0;
update public.promotions set active = false where shop_id = (select shop_id from t);

-- =============================================================================
-- 1. Promotions : 90 % de réduction au plus
-- =============================================================================
select pg_temp.as_user('10000000-0000-4000-8000-000000000002');
select throws_ok($$select public.create_seller_promotion((select shop_id from t), 'Tout gratuit', 'PERCENT', 100,
                                                         now(), now() + interval '1 day')$$,
  'P0001', 'percent_too_high', 'a 100 % promotion is refused');
select throws_ok($$select public.create_seller_promotion((select shop_id from t), 'Flash folle', 'FLASH', 1000,
                                                         now(), now() + interval '1 day')$$,
  'P0001', 'percent_too_high', 'a flash promotion above 90 % is refused');
select lives_ok($$select public.create_seller_promotion((select shop_id from t), 'Grosse remise', 'PERCENT', 90,
                                                        now() - interval '1 hour', now() + interval '1 day')$$,
  'a 90 % promotion is accepted');
select is(private.promotion_unit_price((select product_id from t), 2000), 200::numeric,
  'a 90 % promotion brings 2 000 F to 200 F');

select pg_temp.as_system();
update public.promotions set active = false where shop_id = (select shop_id from t);
insert into public.promotions(seller_id, shop_id, name, promotion_type, value, starts_at, ends_at, active)
select s.id, t.shop_id, 'Rabais fixe', 'FIXED', 5000, now() - interval '1 day', now() + interval '1 day', true
from t, public.sellers s where s.user_id = '10000000-0000-4000-8000-000000000002';
select is(private.promotion_unit_price((select product_id from t), 2000), 200::numeric,
  'a fixed discount larger than the price stops at 10 % of the price');
insert into public.promotions(seller_id, shop_id, name, promotion_type, value, starts_at, ends_at, active)
select s.id, t.shop_id, 'Ancienne promo', 'PERCENT', 100, now() - interval '1 day', now() + interval '1 day', true
from t, public.sellers s where s.user_id = '10000000-0000-4000-8000-000000000002';
select is(private.promotion_unit_price((select product_id from t), 2000), 200::numeric,
  'an old 100 % promotion never makes the product free');
update public.promotions set active = false where shop_id = (select shop_id from t);

-- =============================================================================
-- 2. Caisse : une vente renvoyée n'est comptée qu'une fois
-- =============================================================================
select pg_temp.as_user('10000000-0000-4000-8000-000000000002');
insert into t_ctx
select 'sale1', public.record_counter_sale_once((select shop_id from t),
  jsonb_build_array(jsonb_build_object('product_id', (select product_id from t), 'quantity', 2)),
  'OTHER', null, null, null, 'caisse-test-0001')::text;
insert into t_ctx
select 'sale2', public.record_counter_sale_once((select shop_id from t),
  jsonb_build_array(jsonb_build_object('product_id', (select product_id from t), 'quantity', 2)),
  'OTHER', null, null, null, 'caisse-test-0001')::text;
select is((select v::jsonb->>'id' from t_ctx where k = 'sale2'), (select v::jsonb->>'id' from t_ctx where k = 'sale1'),
  'the same sale sent twice returns the same receipt');
select is((select (v::jsonb->>'already_recorded')::boolean from t_ctx where k = 'sale2'), true,
  'the second answer says the sale was already recorded');
select pg_temp.as_system();
select is((select quantity from public.inventory where product_id = (select product_id from t)), 8,
  'the stock goes down only once');
select pg_temp.as_user('10000000-0000-4000-8000-000000000002');
insert into t_ctx
select 'sale3', public.record_counter_sale_once((select shop_id from t),
  jsonb_build_array(jsonb_build_object('product_id', (select product_id from t), 'quantity', 1)),
  'OTHER')::text;
select isnt((select v::jsonb->>'id' from t_ctx where k = 'sale3'), (select v::jsonb->>'id' from t_ctx where k = 'sale1'),
  'a sale without a reference is still recorded as before');
select ok(not has_function_privilege('anon', 'public.record_counter_sale_once(uuid,jsonb,text,numeric,text,text,text)', 'EXECUTE')
          and has_function_privilege('authenticated', 'public.record_counter_sale_once(uuid,jsonb,text,numeric,text,text,text)', 'EXECUTE')
          and has_function_privilege('authenticated', 'public.record_counter_sale(uuid,jsonb,text,numeric,text,text)', 'EXECUTE'),
  'the new counter sale has the right rights and the old one still works for old apps');

-- =============================================================================
-- 3. Numéro de retrait du livreur
-- =============================================================================
select pg_temp.as_user('10000000-0000-4000-8000-000000000003');
select lives_ok($$select public.courier_set_payout('ORANGE_MONEY', '70000003')$$,
  'the first payout number is saved without a code');
select lives_ok($$select public.courier_set_payout('ORANGE_MONEY', '70000003')$$,
  'saving the same number again needs no code');
select throws_ok($$select public.courier_set_payout('WAVE', '70999999')$$,
  'P0001', 'personal_code_required', 'changing the payout number needs a recent personal code');
select pg_temp.as_system();
insert into private.code_elevations(user_id, expires_at)
values ('10000000-0000-4000-8000-000000000003', now() + interval '5 minutes')
on conflict (user_id) do update set expires_at = excluded.expires_at;
select pg_temp.as_user('10000000-0000-4000-8000-000000000003');
select lives_ok($$select public.courier_set_payout('WAVE', '70999999')$$,
  'with the code, the courier changes his payout number');

-- =============================================================================
-- 4. Administration : livreur payé, espèces reçues
-- =============================================================================
select pg_temp.as_user('10000000-0000-4000-8000-000000000009');
select throws_ok($$select public.admin_mark_courier_earnings_paid('10000000-0000-4000-8000-000000000003')$$,
  'P0001', 'personal_code_required', 'marking a courier paid needs a recent personal code');
select throws_ok($$select public.admin_mark_cod_remitted('10000000-0000-4000-8000-000000000003')$$,
  'P0001', 'personal_code_required', 'marking cash received needs a recent personal code');

select * from finish();
rollback;
