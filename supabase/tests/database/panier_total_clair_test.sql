-- Panier : vrai total avant de commander, coupon d'une autre boutique refusé (25 déc. 2026).
begin;
select plan(9);

-- Client démo (…0001), vendeur démo (…0002), restaurant démo (…0004).
update public.profiles set status = 'ACTIVE'::public.account_status
where id in ('10000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002');

create or replace function pg_temp.as_user(p_id text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_id, 'role', 'authenticated')::text, true);
$$;
create temporary table t_ctx (k text primary key, v text);

-- Livraison payée par le client : 900 F.
update public.delivery_pricing_rules set active = false;
insert into public.delivery_pricing_rules(name, min_distance_km, max_distance_km, base_fee, per_km_fee, per_stop_fee)
values ('Test aperçu', 0, null, 900, 0, 0);
insert into public.platform_settings(key, value) values ('delivery_fee_mode', '{"mode":"RULES"}'::jsonb)
on conflict (key) do update set value = excluded.value;

create temporary table t as
select gen_random_uuid() as product_id, gen_random_uuid() as dish_id, gen_random_uuid() as menu_id,
       gen_random_uuid() as menu_item_id, gen_random_uuid() as group_id, gen_random_uuid() as option_id,
       gen_random_uuid() as address_id, gen_random_uuid() as cart_id, gen_random_uuid() as cart2_id,
       (select sh.id from public.shops sh join public.sellers s on s.id = sh.seller_id
         where s.user_id = '10000000-0000-4000-8000-000000000002' limit 1) as shop_id,
       (select sh.id from public.shops sh join public.sellers s on s.id = sh.seller_id
         where s.user_id = '10000000-0000-4000-8000-000000000004' limit 1) as resto_shop_id,
       (select s.id from public.sellers s where s.user_id = '10000000-0000-4000-8000-000000000004' limit 1) as resto_seller_id;

-- Un article (2 000 F) et un plat (1 500 F) avec un supplément de 300 F.
alter table public.products disable trigger user;
insert into public.products(id, shop_id, name, slug, price, status)
select product_id, shop_id, 'Article aperçu test', 'article-apercu-test-' || left(product_id::text, 8), 2000, 'ACTIVE' from t;
insert into public.products(id, shop_id, name, slug, price, status)
select dish_id, resto_shop_id, 'Plat aperçu test', 'plat-apercu-test-' || left(dish_id::text, 8), 1500, 'ACTIVE' from t;
alter table public.products enable trigger user;
insert into public.inventory(product_id, quantity, reserved_quantity)
select x.id, 10, 0 from t cross join lateral (values (t.product_id), (t.dish_id)) as x(id)
on conflict (product_id) do update set quantity = 10, reserved_quantity = 0;

insert into public.restaurant_menus(id, restaurant_id, name, active)
select t.menu_id, rp.id, 'Menu aperçu test', true
from t join public.restaurant_profiles rp on rp.shop_id = t.resto_shop_id;
insert into public.restaurant_menu_items(id, menu_id, product_id, name, price, active)
select menu_item_id, menu_id, dish_id, 'Plat aperçu test', 1500, true from t;
insert into public.restaurant_menu_item_option_groups(id, menu_item_id, name, selection_type, min_selections, max_selections, active)
select group_id, menu_item_id, 'Accompagnement', 'MULTIPLE', 0, 2, true from t;
insert into public.restaurant_menu_item_options(id, option_group_id, name, price_delta, active)
select option_id, group_id, 'Alloco', 300, true from t;

insert into public.delivery_addresses(id, customer_id, recipient_name, phone, address_line, city)
select address_id, '10000000-0000-4000-8000-000000000001', 'Client test', '70000001', 'Rue test', 'Ouagadougou' from t;

update public.carts set status = 'CHECKED_OUT'
where customer_id = '10000000-0000-4000-8000-000000000001' and status = 'ACTIVE';
insert into public.carts(id, customer_id, status) select cart_id, '10000000-0000-4000-8000-000000000001', 'ACTIVE' from t;
-- Prix figé à l'ajout (1 000 F) plus bas que le prix actuel (2 000 F) : c'est le prix actuel qui compte.
insert into public.cart_items(cart_id, product_id, quantity, unit_price) select cart_id, product_id, 2, 1000 from t;
insert into public.cart_items(cart_id, product_id, quantity, unit_price, restaurant_menu_item_id, restaurant_selections)
select cart_id, dish_id, 1, 1500, menu_item_id, jsonb_build_object(group_id::text, jsonb_build_array(option_id::text)) from t;

-- Coupon plateforme -10 % et coupon réservé au restaurant.
insert into public.coupons(code, discount_type, discount_value, min_order_amount, starts_at, ends_at, active)
values ('APERCUTEST10', 'PERCENT', 10, 0, now() - interval '1 day', now() + interval '1 day', true);
insert into public.coupons(seller_id, code, discount_type, discount_value, min_order_amount, starts_at, ends_at, active)
select resto_seller_id, 'RESTOAPERCUTEST', 'FIXED', 500, 0, now() - interval '1 day', now() + interval '1 day', true from t;

-- 1. Droits.
select ok(has_function_privilege('authenticated', 'public.checkout_preview(uuid,uuid,text)', 'EXECUTE')
          and not has_function_privilege('anon', 'public.checkout_preview(uuid,uuid,text)', 'EXECUTE'),
  'signed-in customers can preview their total, visitors cannot');

-- 2. Aperçu : articles 5 500, suppléments 300, livraison 900, réduction 550, total 6 150.
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
insert into t_ctx
select 'preview', public.checkout_preview((select cart_id from t), (select address_id from t), 'APERCUTEST10')::text;
select is(
  (select jsonb_build_object('items', (v::jsonb->>'items_total')::numeric, 'extras', (v::jsonb->>'extras_total')::numeric,
                             'fee', (v::jsonb->>'delivery_fee')::numeric, 'discount', (v::jsonb->>'discount')::numeric,
                             'total', (v::jsonb->>'total')::numeric, 'error', v::jsonb->'coupon_error')
     from t_ctx where k = 'preview'),
  jsonb_build_object('items', 5500, 'extras', 300, 'fee', 900, 'discount', 550, 'total', 6150, 'error', null),
  'the preview gives items, extras, delivery, discount and total');

-- 3. Le panier d'un autre client est refusé.
select pg_temp.as_user('10000000-0000-4000-8000-000000000002');
select throws_ok(
  format($$select public.checkout_preview(%L, %L, null)$$, (select cart_id from t), (select address_id from t)),
  'P0001', 'cart_not_active_or_not_owned', 'another customer cannot preview this cart');

-- 4. La commande créée coûte exactement le total annoncé.
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
insert into t_ctx
select 'order', public.checkout_cart((select cart_id from t), jsonb_build_object('id', (select address_id from t)),
                                     0, 'APERCUTEST10', 'apercu-test-0001')::text;
select is(
  (select total from public.orders where id = (select v::uuid from t_ctx where k = 'order')),
  (select (v::jsonb->>'total')::numeric from t_ctx where k = 'preview'),
  'the order total is the one shown before ordering');
select is(
  (select discount_total from public.orders where id = (select v::uuid from t_ctx where k = 'order')),
  (select (v::jsonb->>'discount')::numeric from t_ctx where k = 'preview'),
  'the order discount is the one shown before ordering');

-- 5. Coupon d'une autre boutique : aperçu sans réduction, commande refusée, coupon intact.
reset role;
insert into public.carts(id, customer_id, status) select cart2_id, '10000000-0000-4000-8000-000000000001', 'ACTIVE' from t;
insert into public.cart_items(cart_id, product_id, quantity, unit_price) select cart2_id, product_id, 1, 2000 from t;
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select is(
  public.checkout_preview((select cart2_id from t), (select address_id from t), 'RESTOAPERCUTEST')->>'coupon_error',
  'coupon_not_applicable',
  'the preview says the coupon does not apply to this cart');
select is(
  (public.checkout_preview((select cart2_id from t), (select address_id from t), 'RESTOAPERCUTEST')->>'total')::numeric,
  2900::numeric,
  'a refused coupon gives no discount in the preview');
select throws_ok(
  format($$select public.checkout_cart(%L, %L::jsonb, 0, 'RESTOAPERCUTEST', 'apercu-test-0002')$$,
         (select cart2_id from t), jsonb_build_object('id', (select address_id from t))::text),
  'P0001', 'coupon_not_applicable', 'a coupon from another shop is not used up for 0 F');
select is(
  (select used_count from public.coupons where code = 'RESTOAPERCUTEST'),
  0, 'the shop coupon is still unused');

select * from finish();
rollback;
