-- Poids gardé dans les commandes et à la caisse (27 déc. 2026).
-- Comptes démo (seed.test.sql) : 0001 client, 0002 vendeur (Boutique Démo).
begin;
select plan(12);

update public.profiles set status = 'ACTIVE'::public.account_status
where id in ('10000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002');

create or replace function pg_temp.as_user(p_id text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_id, 'role', 'authenticated')::text, true);
$$;
create or replace function pg_temp.as_system() returns void language sql as $$
  select set_config('request.jwt.claims', '', true);
$$;
create or replace function pg_temp.cat(p_slug text) returns uuid language sql as $$
  select id from public.categories where slug = p_slug;
$$;
create temporary table t_ctx (k text primary key, v text);

create temporary table t as
select gen_random_uuid() as meat_id, gen_random_uuid() as dress_id, gen_random_uuid() as sheep_id,
       gen_random_uuid() as fish_id, gen_random_uuid() as fish_variant_id,
       gen_random_uuid() as order_id, gen_random_uuid() as group_id,
       (select sh.id from public.shops sh join public.sellers s on s.id = sh.seller_id
         where s.user_id = '10000000-0000-4000-8000-000000000002' order by sh.created_at limit 1) as shop_id;

-- Articles : viande au poids (500 g la part), robe (poids d'envoi seulement),
-- mouton (vendu à la tête), poisson en conditionnement (vendu à l'unité).
alter table public.products disable trigger user;
insert into public.products(id, shop_id, category_id, name, slug, price, status, weight_grams)
select x.id, t.shop_id, pg_temp.cat(x.cat), x.name, 'poids-test-' || left(x.id::text, 8), x.price, 'ACTIVE', x.g
from t, lateral (values
  (t.meat_id, 'epicerie-et-alimentation--viandes-et-poissons', 'Viande de bœuf test', 1500, 500),
  (t.dress_id, 'mode-et-habillement--vetements-femme', 'Robe poids test', 5000, 300),
  (t.sheep_id, 'agriculture-elevage-et-peche--betail', 'Mouton test', 60000, 30000),
  (t.fish_id, 'agriculture-elevage-et-peche--peche', 'Poisson test', 2000, 1000)) x(id, cat, name, price, g);
alter table public.products enable trigger user;
insert into public.product_variants(id, product_id, name, active)
select fish_variant_id, fish_id, 'Carton', true from t;
insert into public.inventory(product_id, quantity, reserved_quantity)
select x.id, 20, 0 from t cross join lateral (values (t.meat_id), (t.dress_id)) as x(id)
on conflict (product_id) do update set quantity = 20, reserved_quantity = 0;

select has_column('public', 'order_items', 'weight_grams', 'order lines keep a weight');
select ok(not has_function_privilege('authenticated', 'private.fill_line_weight()', 'EXECUTE')
          and not has_function_privilege('anon', 'private.sold_by_weight_grams(uuid,uuid)', 'EXECUTE'),
  'the weight helpers are not callable from the app');

-- =============================================================================
-- 1. Commande en ligne
-- =============================================================================
alter table public.orders disable trigger user;
alter table public.order_groups disable trigger user;
insert into public.orders(id, customer_id, status, subtotal, total, delivery_fee)
select order_id, '10000000-0000-4000-8000-000000000001'::uuid, 'PAID'::public.order_status, 74000, 74000, 0 from t;
insert into public.order_groups(id, order_id, shop_id, status, subtotal)
select group_id, order_id, shop_id, 'PAID'::public.order_status, 74000 from t;
alter table public.orders enable trigger user;
alter table public.order_groups enable trigger user;

insert into public.order_items(order_group_id, product_id, variant_id, product_name, quantity, unit_price, total_price)
select t.group_id, x.p, x.v, x.name, x.q, x.price, x.price * x.q
from t, lateral (values
  (t.meat_id, null::uuid, 'Viande de bœuf test', 3, 1500),
  (t.dress_id, null::uuid, 'Robe poids test', 1, 5000),
  (t.sheep_id, null::uuid, 'Mouton test', 1, 60000),
  (t.fish_id, t.fish_variant_id, 'Poisson test — Carton', 1, 2000)) x(p, v, name, q, price);

select is((select weight_grams from public.order_items where product_id = (select meat_id from t)), 500,
  'an order line for meat sold by weight keeps the weight of one piece');
select is((select weight_grams from public.order_items where product_id = (select dress_id from t)), null::integer,
  'an ordinary product keeps no weight on the order');
select is((select weight_grams from public.order_items where product_id = (select sheep_id from t)), null::integer,
  'livestock sold per head keeps no weight on the order');
select is((select weight_grams from public.order_items where product_id = (select fish_id from t)), null::integer,
  'a packaged option is sold per unit, without weight');

-- Le poids reste celui du moment de l'achat.
alter table public.products disable trigger user;
update public.products set weight_grams = 700 where id = (select meat_id from t);
select is((select weight_grams from public.order_items where product_id = (select meat_id from t)), 500,
  'changing the product weight later does not change the order');
update public.products set weight_grams = 500 where id = (select meat_id from t);
alter table public.products enable trigger user;

select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select is((select (i->>'weight_grams')::integer
             from jsonb_array_elements(public.order_receipt((select order_id from t))->'shops') s,
                  jsonb_array_elements(s->'items') i
            where i->>'name' = 'Viande de bœuf test'), 500,
  'the customer receipt shows the weight');

-- =============================================================================
-- 2. Caisse
-- =============================================================================
select pg_temp.as_user('10000000-0000-4000-8000-000000000002');
select is((select (p->>'weight_grams')::integer
             from jsonb_array_elements(public.counter_catalog((select shop_id from t))) p
            where p->>'id' = (select meat_id::text from t)), 500,
  'the counter catalogue gives the weight of meat');
select is((select p->'weight_grams'
             from jsonb_array_elements(public.counter_catalog((select shop_id from t))) p
            where p->>'id' = (select dress_id::text from t)), 'null'::jsonb,
  'the counter catalogue gives no weight for an ordinary product');

insert into t_ctx
select 'sale', public.record_counter_sale((select shop_id from t),
  jsonb_build_array(jsonb_build_object('product_id', (select meat_id from t), 'quantity', 3),
                    jsonb_build_object('product_id', (select dress_id from t), 'quantity', 1)),
  'OTHER')::text;
select is((select (i->>'weight_grams')::integer from t_ctx, jsonb_array_elements(v::jsonb->'items') i
            where k = 'sale' and i->>'name' = 'Viande de bœuf test'), 500,
  'the counter receipt shows the weight');

select pg_temp.as_system();
select is((select array_agg(ci.weight_grams order by ci.product_name)
             from public.counter_sale_items ci
            where ci.sale_id = (select (v::jsonb->>'id')::uuid from t_ctx where k = 'sale')),
  array[null, 500]::integer[],
  'a counter sale stores the weight only for the product sold by weight');

select * from finish();
rollback;
