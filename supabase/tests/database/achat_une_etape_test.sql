-- Achat en une étape : commander un article seul sans toucher au panier (28 déc. 2026).
begin;
select plan(12);

update public.profiles set status = 'ACTIVE'::public.account_status
where id in ('10000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002');

create or replace function pg_temp.as_user(p_id text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_id, 'role', 'authenticated')::text, true);
$$;
create temporary table t_ctx (k text primary key, v text);

-- Livraison payée par le client : 900 F.
update public.delivery_pricing_rules set active = false;
insert into public.delivery_pricing_rules(name, min_distance_km, max_distance_km, base_fee, per_km_fee, per_stop_fee)
values ('Test achat direct', 0, null, 900, 0, 0);
insert into public.platform_settings(key, value) values ('delivery_fee_mode', '{"mode":"RULES"}'::jsonb)
on conflict (key) do update set value = excluded.value;

create temporary table t as
select gen_random_uuid() as in_cart_id, gen_random_uuid() as buy_id,
       gen_random_uuid() as address_id, gen_random_uuid() as cart_id,
       (select sh.id from public.shops sh join public.sellers s on s.id = sh.seller_id
         where s.user_id = '10000000-0000-4000-8000-000000000002' limit 1) as shop_id;

-- Article déjà au panier (2 000 F × 3) et article acheté seul (5 000 F).
alter table public.products disable trigger user;
insert into public.products(id, shop_id, name, slug, price, status)
select in_cart_id, shop_id, 'Article du panier test', 'article-panier-test-' || left(in_cart_id::text, 8), 2000, 'ACTIVE' from t;
insert into public.products(id, shop_id, name, slug, price, status)
select buy_id, shop_id, 'Article achat direct test', 'article-direct-test-' || left(buy_id::text, 8), 5000, 'ACTIVE' from t;
alter table public.products enable trigger user;
insert into public.inventory(product_id, quantity, reserved_quantity)
select x.id, 10, 0 from t cross join lateral (values (t.in_cart_id), (t.buy_id)) as x(id)
on conflict (product_id) do update set quantity = 10, reserved_quantity = 0;

insert into public.delivery_addresses(id, customer_id, recipient_name, phone, address_line, city)
select address_id, '10000000-0000-4000-8000-000000000001', 'Client test', '70000001', 'Rue test', 'Ouagadougou' from t;

update public.carts set status = 'CHECKED_OUT'
where customer_id = '10000000-0000-4000-8000-000000000001' and status = 'ACTIVE';
insert into public.carts(id, customer_id, status) select cart_id, '10000000-0000-4000-8000-000000000001', 'ACTIVE' from t;
insert into public.cart_items(cart_id, product_id, quantity, unit_price) select cart_id, in_cart_id, 3, 2000 from t;

create or replace function pg_temp.cart_state() returns text language sql as $$
  select coalesce(string_agg(c.id::text || ':' || c.status || ':' || ci.product_id::text || 'x' || ci.quantity, ',' order by c.id), '')
  from public.carts c left join public.cart_items ci on ci.cart_id = c.id
  where c.customer_id = '10000000-0000-4000-8000-000000000001' and c.status = 'ACTIVE';
$$;
insert into t_ctx select 'cart_before', pg_temp.cart_state();
insert into t_ctx select 'carts_count', count(*)::text from public.carts
where customer_id = '10000000-0000-4000-8000-000000000001';

-- 1. Droits.
select ok(has_function_privilege('authenticated', 'public.buy_now_preview(uuid,uuid,integer,uuid,text)', 'EXECUTE')
          and not has_function_privilege('anon', 'public.buy_now_preview(uuid,uuid,integer,uuid,text)', 'EXECUTE')
          and has_function_privilege('authenticated', 'public.buy_now_checkout(uuid,uuid,integer,uuid,text,text,timestamptz)', 'EXECUTE')
          and not has_function_privilege('anon', 'public.buy_now_checkout(uuid,uuid,integer,uuid,text,text,timestamptz)', 'EXECUTE'),
  'signed-in customers can buy one item directly, visitors cannot');

-- 2. Aperçu : 2 × 5 000 + 900 de livraison, sans les articles du panier.
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
insert into t_ctx
select 'preview', public.buy_now_preview((select buy_id from t), null, 2, (select address_id from t), null)::text;
select is(
  (select jsonb_build_object('items', (v::jsonb->>'items_total')::numeric, 'fee', (v::jsonb->>'delivery_fee')::numeric,
                             'total', (v::jsonb->>'total')::numeric)
     from t_ctx where k = 'preview'),
  jsonb_build_object('items', 10000, 'fee', 900, 'total', 10900),
  'the preview counts only the item bought now');

-- 3. L'aperçu ne laisse rien : même panier, aucun panier de plus.
select is(pg_temp.cart_state(), (select v from t_ctx where k = 'cart_before'),
  'the preview leaves the cart as it was');
select is((select count(*)::text from public.carts where customer_id = '10000000-0000-4000-8000-000000000001'),
  (select v from t_ctx where k = 'carts_count'),
  'the preview leaves no extra cart');

-- 4. Commande : seulement l'article, au total annoncé.
insert into t_ctx
select 'order', public.buy_now_checkout((select buy_id from t), null, 2, (select address_id from t), null,
                                        'achat-direct-test-0001', null)::text;
select is(
  (select total from public.orders where id = (select v::uuid from t_ctx where k = 'order')),
  10900::numeric,
  'the order total is the one shown in the window');
select is(
  (select delivery_fee from public.orders where id = (select v::uuid from t_ctx where k = 'order')),
  900::numeric,
  'the delivery fee is computed for the item alone');
select is(
  (select string_agg(oi.product_id::text || 'x' || oi.quantity, ',')
     from public.order_items oi join public.order_groups og on og.id = oi.order_group_id
    where og.order_id = (select v::uuid from t_ctx where k = 'order')),
  (select buy_id::text || 'x2' from t),
  'the order holds only the item bought now');

-- 5. Le panier revient tel quel.
select is(pg_temp.cart_state(), (select v from t_ctx where k = 'cart_before'),
  'the cart keeps its items after a direct purchase');

-- 6. Même clé : même commande, rien de plus.
select is(
  public.buy_now_checkout((select buy_id from t), null, 2, (select address_id from t), null,
                          'achat-direct-test-0001', null)::text,
  (select v from t_ctx where k = 'order'),
  'the same key returns the same order');
select is(
  (select count(*)::int from public.orders where customer_id = '10000000-0000-4000-8000-000000000001'
     and id in (select og.order_id from public.order_groups og join public.order_items oi on oi.order_group_id = og.id
                where oi.product_id = (select buy_id from t))),
  1, 'a double tap does not order twice');

-- 7. Stock insuffisant : refus clair, panier intact.
select throws_ok(
  format($$select public.buy_now_checkout(%L, null, 50, %L, null, 'achat-direct-test-0002', null)$$,
         (select buy_id from t), (select address_id from t)),
  'P0001', 'insufficient_stock', 'too many items are refused');
select is(pg_temp.cart_state(), (select v from t_ctx where k = 'cart_before'),
  'a refused direct purchase leaves the cart as it was');

select * from finish();
rollback;
