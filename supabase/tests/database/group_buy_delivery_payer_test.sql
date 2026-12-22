begin;
select plan(8);

-- Client démo (…0001), vendeur démo (…0002), équipe propriétaire (…0009).
update public.profiles set status = 'ACTIVE'::public.account_status
where id in ('10000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002',
             '10000000-0000-4000-8000-000000000009');
insert into public.admin_roles(name, description)
select 'Propriétaire', 'Test' where not exists (select 1 from public.admin_roles where name = 'Propriétaire');
update public.admin_users set active = true,
       admin_role_id = (select id from public.admin_roles where name = 'Propriétaire' limit 1)
where user_id = '10000000-0000-4000-8000-000000000009';

create or replace function pg_temp.as_user(p_id text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_id, 'role', 'authenticated')::text, true);
$$;

update public.delivery_pricing_rules set active = false;
insert into public.delivery_pricing_rules(name, min_distance_km, max_distance_km, base_fee, per_km_fee, per_stop_fee)
values ('Test', 0, null, 900, 0, 0);

create temporary table t on commit drop as
select gen_random_uuid() as product_id, gen_random_uuid() as other_product_id, gen_random_uuid() as address_id,
       gen_random_uuid() as cart_id,
       (select sh.id from public.shops sh join public.sellers s on s.id = sh.seller_id
         where s.user_id = '10000000-0000-4000-8000-000000000002' limit 1) as shop_id;
grant select on t to authenticated;

alter table public.products disable trigger user;
insert into public.products(id, shop_id, name, slug, price, status, group_price)
select product_id, shop_id, 'Produit groupé test', 'produit-groupe-test-' || left(product_id::text, 8), 1500, 'ACTIVE', 1000 from t;
insert into public.products(id, shop_id, name, slug, price, status)
select other_product_id, shop_id, 'Autre produit test', 'autre-produit-test-' || left(other_product_id::text, 8), 500, 'ACTIVE' from t;
alter table public.products enable trigger user;
insert into public.inventory(product_id, quantity)
select product_id, 10 from t where not exists (select 1 from public.inventory i where i.product_id = t.product_id);
update public.inventory set quantity = 10, reserved_quantity = 0 where product_id = (select product_id from t);
insert into public.delivery_addresses(id, customer_id, recipient_name, phone, address_line, city)
select address_id, '10000000-0000-4000-8000-000000000001', 'Client test', '70000001', 'Rue test', 'Ouagadougou' from t;
-- Un panier ouvert ailleurs ne doit pas changer les frais de l'achat groupé.
update public.carts set status = 'CHECKED_OUT' where customer_id = '10000000-0000-4000-8000-000000000001' and status = 'ACTIVE';
insert into public.carts(id, customer_id, status) select cart_id, '10000000-0000-4000-8000-000000000001', 'ACTIVE' from t;
insert into public.cart_items(cart_id, product_id, quantity, unit_price) select cart_id, other_product_id, 1, 500 from t;

-- 1. Droits.
select ok(not has_function_privilege('authenticated',
  'private.single_shop_delivery_quote(uuid,double precision,double precision)', 'EXECUTE'),
  'the delivery quote helper stays private');

-- 2. Devis selon le réglage.
select pg_temp.as_user('10000000-0000-4000-8000-000000000009');
select public.owner_set_delivery_fee_mode('SELLER');
reset role;
select ok(
  (private.single_shop_delivery_quote((select shop_id from t), null, null)->>'customer_fee')::numeric = 0
  and (private.single_shop_delivery_quote((select shop_id from t), null, null)->>'delivery_cost')::numeric = 900
  and private.single_shop_delivery_quote((select shop_id from t), null, null)->>'paid_by' = 'SELLER',
  'when the shop pays, the group-buy customer pays nothing'
);

select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select ok(
  (public.quote_group_buy((select product_id from t), jsonb_build_object('id', (select address_id from t)), 2)->>'customer_fee')::numeric = 0
  and (public.quote_group_buy((select product_id from t), jsonb_build_object('id', (select address_id from t)), 2)->>'total')::numeric = 2000,
  'the group-buy quote follows the setting'
);

-- 3. Commande groupée : frais, prix de la course et qui paie.
select ok(
  (public.checkout_group_buy((select product_id from t), jsonb_build_object('id', (select address_id from t)),
     'groupe-test-0001', null, 1)->>'order_id') is not null,
  'the customer joins the group buy'
);
reset role;
select ok(
  (select delivery_fee = 0 and total = 1000 and courier_fee = 900 and delivery_paid_by = 'SELLER'
     from public.orders o join public.checkout_requests cr on cr.order_id = o.id
     where cr.idempotency_key = 'groupe-test-0001'),
  'the group-buy order keeps the course price and who pays it, whatever the open cart holds'
);

select pg_temp.as_user('10000000-0000-4000-8000-000000000009');
select public.owner_set_delivery_fee_mode('RULES');
reset role;
select ok(
  (private.single_shop_delivery_quote((select shop_id from t), null, null)->>'customer_fee')::numeric = 900
  and private.single_shop_delivery_quote((select shop_id from t), null, null)->>'paid_by' = 'CUSTOMER',
  'when the customer pays, he pays the tariff price'
);

-- 4. Sans tarif actif.
update public.delivery_pricing_rules set active = false;
select throws_ok($$select private.single_shop_delivery_quote((select shop_id from t), null, null)$$,
  'P0001', 'delivery_pricing_not_configured', 'the customer cannot pay a price that does not exist');
select pg_temp.as_user('10000000-0000-4000-8000-000000000009');
select public.owner_set_delivery_fee_mode('FREE');
reset role;
select is((private.single_shop_delivery_quote((select shop_id from t), null, null)->>'customer_fee')::numeric, 0::numeric,
  'free delivery never blocks the group buy');

select * from finish();
rollback;
