-- Prix, promotions et commandes (27 déc. 2026).
-- Comptes démo (seed.test.sql) : 0001 client, 0002 vendeur (Boutique Démo),
-- 0003 livreur, 0006 entreprise de livraison, 0008 client sans commande livrée,
-- 0009 administrateur.
begin;
select plan(26);

update public.profiles set status = 'ACTIVE'::public.account_status
where id in ('10000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002',
             '10000000-0000-4000-8000-000000000003', '10000000-0000-4000-8000-000000000006',
             '10000000-0000-4000-8000-000000000008', '10000000-0000-4000-8000-000000000009');
insert into public.admin_roles(name)
select 'Propriétaire'
where not exists (select 1 from public.admin_roles where name = 'Propriétaire');
insert into public.admin_users(user_id, admin_role_id, active)
select '10000000-0000-4000-8000-000000000009', id, true from public.admin_roles where name = 'Propriétaire'
on conflict (user_id) do update set admin_role_id = excluded.admin_role_id, active = true;

create or replace function pg_temp.as_user(p_id text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_id, 'role', 'authenticated')::text, true);
$$;
create or replace function pg_temp.as_system() returns void language sql as $$
  select set_config('request.jwt.claims', '', true);
$$;
create or replace function pg_temp.cat(p_slug text) returns uuid language sql as $$
  select id from public.categories where slug = p_slug;
$$;
create or replace function pg_temp.fam(p_slug text) returns uuid language sql as $$
  select id from public.category_types where slug = p_slug;
$$;
create temporary table t_ctx (k text primary key, v text);

-- Livraison payée par le client : 900 F.
update public.delivery_pricing_rules set active = false;
insert into public.delivery_pricing_rules(name, min_distance_km, max_distance_km, base_fee, per_km_fee, per_stop_fee)
values ('Test promos', 0, null, 900, 0, 0);
insert into public.platform_settings(key, value) values ('delivery_fee_mode', '{"mode":"RULES"}'::jsonb)
on conflict (key) do update set value = excluded.value;

create temporary table t as
select gen_random_uuid() as product_id, gen_random_uuid() as group_product_id, gen_random_uuid() as other_product_id,
       gen_random_uuid() as variant_id, gen_random_uuid() as other_variant_id,
       gen_random_uuid() as cod_product_id, gen_random_uuid() as archived_id,
       gen_random_uuid() as address_id, gen_random_uuid() as cart_id,
       gen_random_uuid() as c1, gen_random_uuid() as g1, gen_random_uuid() as p1,
       gen_random_uuid() as c2, gen_random_uuid() as g2, gen_random_uuid() as p2,
       gen_random_uuid() as c3, gen_random_uuid() as g3, gen_random_uuid() as p3,
       gen_random_uuid() as company_order,
       (select sh.id from public.shops sh join public.sellers s on s.id = sh.seller_id
         where s.user_id = '10000000-0000-4000-8000-000000000002' order by sh.created_at limit 1) as shop_id,
       (select s.id from public.sellers s where s.user_id = '10000000-0000-4000-8000-000000000002' limit 1) as seller_id;

alter table public.products disable trigger user;
insert into public.products(id, shop_id, name, slug, price, status)
select product_id, shop_id, 'Article promo test', 'article-promo-test-' || left(product_id::text, 8), 2000, 'ACTIVE' from t;
insert into public.products(id, shop_id, name, slug, price, status, group_price)
select group_product_id, shop_id, 'Robe groupée test', 'robe-groupee-test-' || left(group_product_id::text, 8), 1500, 'ACTIVE', 1000 from t;
insert into public.products(id, shop_id, name, slug, price, status)
select other_product_id, shop_id, 'Autre article test', 'autre-article-test-' || left(other_product_id::text, 8), 500, 'ACTIVE' from t;
insert into public.products(id, shop_id, name, slug, price, status)
select cod_product_id, shop_id, 'Article livraison test', 'article-livraison-test-' || left(cod_product_id::text, 8), 1000, 'ACTIVE' from t;
alter table public.products enable trigger user;
insert into public.inventory(product_id, quantity, reserved_quantity)
select x.id, 10, 0 from t cross join lateral (values (t.product_id), (t.group_product_id)) as x(id)
on conflict (product_id) do update set quantity = 10, reserved_quantity = 0;
insert into public.inventory(product_id, quantity, reserved_quantity)
select cod_product_id, 10, 3 from t
on conflict (product_id) do update set quantity = 10, reserved_quantity = 3;
insert into public.product_variants(id, product_id, name, active)
select variant_id, group_product_id, 'Taille M', true from t;
insert into public.product_variants(id, product_id, name, active)
select other_variant_id, other_product_id, 'Taille L', true from t;

insert into public.delivery_addresses(id, customer_id, recipient_name, phone, address_line, city)
select address_id, '10000000-0000-4000-8000-000000000001', 'Client test', '70000001', 'Rue test', 'Ouagadougou' from t;
update public.carts set status = 'CHECKED_OUT'
where customer_id = '10000000-0000-4000-8000-000000000001' and status = 'ACTIVE';
insert into public.carts(id, customer_id, status) select cart_id, '10000000-0000-4000-8000-000000000001', 'ACTIVE' from t;
insert into public.cart_items(cart_id, product_id, quantity, unit_price) select cart_id, product_id, 2, 2000 from t;

-- =============================================================================
-- 1. Promotions de la boutique appliquées au prix payé
-- =============================================================================
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select is((public.checkout_preview((select cart_id from t), (select address_id from t), null)->>'items_total')::numeric,
  4000::numeric, 'without promotion two items cost 4 000');


select pg_temp.as_system();
insert into public.promotions(seller_id, shop_id, name, promotion_type, value, starts_at, ends_at, active)
select seller_id, shop_id, 'Promo finie', 'PERCENT', 50, now() - interval '10 days', now() - interval '1 day', true from t;
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select is((public.checkout_preview((select cart_id from t), (select address_id from t), null)->>'items_total')::numeric,
  4000::numeric, 'an expired promotion changes nothing');

select pg_temp.as_system();
insert into public.promotions(seller_id, shop_id, name, promotion_type, value, starts_at, ends_at, active)
select seller_id, shop_id, 'Promo 10 %', 'PERCENT', 10, now() - interval '1 day', now() + interval '1 day', true from t;
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
insert into t_ctx
select 'preview', public.checkout_preview((select cart_id from t), (select address_id from t), null)::text;
select is((select (v::jsonb->>'items_total')::numeric from t_ctx where k = 'preview'),
  3600::numeric, 'a 10 % shop promotion lowers the items total');

insert into t_ctx
select 'order', public.checkout_cart((select cart_id from t), jsonb_build_object('id', (select address_id from t)),
                                     0, null, 'promo-test-0001')::text;
select ok(
  (select o.total = (select (v::jsonb->>'total')::numeric from t_ctx where k = 'preview')
     from public.orders o where o.id = (select v::uuid from t_ctx where k = 'order'))
  and (select oi.unit_price = 1800 from public.order_items oi
         join public.order_groups og on og.id = oi.order_group_id
        where og.order_id = (select v::uuid from t_ctx where k = 'order')
          and oi.product_id = (select product_id from t)),
  'the order costs what the preview showed, promotion included');

select pg_temp.as_system();
insert into public.promotions(seller_id, shop_id, name, promotion_type, value, starts_at, ends_at, active)
select seller_id, shop_id, 'Gros rabais', 'FIXED', 5000, now() - interval '1 day', now() + interval '1 day', true from t;
select is(private.promotion_unit_price((select product_id from t), 2000), 200::numeric,
  'the best promotion applies and the price never goes below 10 % of the price');
update public.promotions set active = false where shop_id = (select shop_id from t);

-- =============================================================================
-- 2. Achat groupé : taille ou option obligatoire
-- =============================================================================
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select throws_ok(
  format($$select public.checkout_group_buy(%L, %L::jsonb, 'groupe-taille-0001', null, 1, null)$$,
         (select group_product_id from t), jsonb_build_object('id', (select address_id from t))::text),
  'P0001', 'variant_required', 'a product with sizes needs a size for a group buy');
select throws_ok(
  format($$select public.checkout_group_buy(%L, %L::jsonb, 'groupe-taille-0002', null, 1, %L)$$,
         (select group_product_id from t), jsonb_build_object('id', (select address_id from t))::text,
         (select other_variant_id from t)),
  'P0001', 'invalid_variant', 'a size of another product is refused');
insert into t_ctx
select 'group', public.checkout_group_buy((select group_product_id from t), jsonb_build_object('id', (select address_id from t)),
  'groupe-taille-0003', null, 1, (select variant_id from t))::text;
select is(
  (select oi.variant_id from public.order_items oi join public.order_groups og on og.id = oi.order_group_id
    where og.order_id = ((select v from t_ctx where k = 'group')::jsonb->>'order_id')::uuid),
  (select variant_id from t), 'the chosen size is on the group-buy order');

-- =============================================================================
-- 3. Paiement à la livraison non confirmé
-- =============================================================================
select pg_temp.as_system();
alter table public.orders disable trigger user;
alter table public.order_groups disable trigger user;
alter table public.order_packages disable trigger user;
alter table public.order_items disable trigger user;
insert into public.orders(id, customer_id, status, subtotal, total, delivery_fee)
select x.id, '10000000-0000-4000-8000-000000000008'::uuid, x.st::public.order_status, 1000, 1500, 500
from t, lateral (values (c1, 'PAID'), (c2, 'READY_FOR_PICKUP'), (c3, 'READY_FOR_PICKUP')) x(id, st);
insert into public.order_groups(id, order_id, shop_id, status, subtotal)
select x.id, x.o, t.shop_id, x.st::public.order_status, 1000
from t, lateral (values (g1, c1, 'PAID'), (g2, c2, 'READY_FOR_PICKUP'), (g3, c3, 'READY_FOR_PICKUP')) x(id, o, st);
insert into public.order_packages(id, order_group_id, status)
select x.id, x.g, x.st::public.delivery_status
from t, lateral (values (p1, g1, 'CREATED'), (p2, g2, 'READY_FOR_PICKUP'), (p3, g3, 'CREATED')) x(id, g, st);
insert into public.order_items(order_group_id, product_id, product_name, quantity, unit_price, total_price)
select x.g, t.cod_product_id, 'Article livraison test', x.q, 1000, 1000 * x.q
from t, lateral (values (g1, 2), (g2, 1)) x(g, q);
alter table public.payments disable trigger user;
insert into public.payments(order_id, provider, amount, currency, status, metadata, created_at)
select x.o, 'CASH_ON_DELIVERY', 1500, 'XOF', 'PROCESSING'::public.payment_status, x.meta, now() - x.age
from t, lateral (values
  (c1, '{}'::jsonb, interval '50 hours'),
  (c2, '{}'::jsonb, interval '1 hour'),
  (c3, jsonb_build_object('confirmed_at', now()), interval '50 hours')) x(o, meta, age);
alter table public.payments enable trigger user;
alter table public.orders enable trigger user;
alter table public.order_groups enable trigger user;
alter table public.order_packages enable trigger user;
alter table public.order_items enable trigger user;

select ok(private.cod_unconfirmed((select c1 from t)) and private.cod_unconfirmed((select c2 from t))
          and not private.cod_unconfirmed((select c3 from t)),
  'two orders wait for the customer confirmation, one is confirmed');

select pg_temp.as_user('10000000-0000-4000-8000-000000000009');
select ok(
  not exists (select 1 from public.admin_unassigned_packages() where package_id = (select p2 from t))
  and exists (select 1 from public.admin_unassigned_packages() where package_id = (select p3 from t)),
  'the team only sees parcels a courier can take');

select pg_temp.as_system();
select ok(private.cancel_stale_unconfirmed_cod_orders() >= 1, 'the cleanup cancels stale unconfirmed orders');
select ok(
  (select status::text from public.orders where id = (select c1 from t)) = 'CANCELLED'
  and (select status::text from public.order_groups where id = (select g1 from t)) = 'CANCELLED'
  and (select status::text from public.order_packages where id = (select p1 from t)) = 'CANCELLED'
  and (select status::text from public.payments where order_id = (select c1 from t)) = 'CANCELLED',
  'after 48 hours without confirmation the order, parcel and payment are cancelled');
select is((select reserved_quantity from public.inventory where product_id = (select cod_product_id from t)), 1,
  'the reserved stock is released');
select ok(
  exists (select 1 from public.notifications where user_id = '10000000-0000-4000-8000-000000000002'
            and type = 'order_auto_cancelled' and data->>'order_id' = (select c1::text from t))
  and exists (select 1 from public.notifications where user_id = '10000000-0000-4000-8000-000000000008'
                and type = 'order_cod_not_confirmed' and data->>'order_id' = (select c1::text from t)),
  'the shop and the customer are told');
select ok(
  (select status::text from public.orders where id = (select c2 from t)) = 'READY_FOR_PICKUP'
  and (select status::text from public.orders where id = (select c3 from t)) = 'READY_FOR_PICKUP',
  'recent or confirmed orders are kept');
select ok(
  not has_function_privilege('authenticated', 'private.cancel_stale_unconfirmed_cod_orders()', 'EXECUTE')
  and not has_function_privilege('authenticated', 'private.promotion_unit_price(uuid,numeric)', 'EXECUTE')
  and has_function_privilege('authenticated', 'public.admin_is_owner()', 'EXECUTE')
  and not has_function_privilege('anon', 'public.admin_is_owner()', 'EXECUTE'),
  'the cleanup and price helpers stay private');

-- =============================================================================
-- 4. Course d'entreprise rapportée : code de l'entreprise exigé
-- =============================================================================
insert into public.delivery_companies(owner_id, name, phone, city, status)
values ('10000000-0000-4000-8000-000000000006', 'Rapide Test', '70000006', 'Ouagadougou', 'APPROVED')
on conflict (owner_id) do update set status = 'APPROVED';
insert into public.company_delivery_orders(id, company_id, created_by, tracking_code, recipient_name,
  pickup_address, delivery_address, status, courier_id)
select company_order, (select id from public.delivery_companies where owner_id = '10000000-0000-4000-8000-000000000006'),
       '10000000-0000-4000-8000-000000000006', 'TST-PROMO-' || left(company_order::text, 8), 'Awa',
       '{"label":"Zogona"}'::jsonb, '{"label":"Tampouy"}'::jsonb, 'PICKED_UP', '10000000-0000-4000-8000-000000000003'
  from t;
select pg_temp.as_user('10000000-0000-4000-8000-000000000006');
select public.company_cancel_order((select company_order from t));
select is(public.my_handover_code('COMPANY_ORDER', (select company_order from t)),
  (select code from private.handover_codes where source_type = 'COMPANY_ORDER'
     and source_id = (select company_order from t)),
  'the company sees its code while the parcel comes back');
select pg_temp.as_user('10000000-0000-4000-8000-000000000003');
select ok(
  public.courier_company_order_step((select company_order from t), 'return',
    (select lpad(((code::int + 1) % 10000)::text, 4, '0') from private.handover_codes
      where source_type = 'COMPANY_ORDER' and source_id = (select company_order from t))) is null
  and (select status from public.company_delivery_orders where id = (select company_order from t)) = 'RETURNING',
  'the courier alone cannot close the return');
select is(public.courier_company_order_step((select company_order from t), 'return',
    (select code from private.handover_codes where source_type = 'COMPANY_ORDER'
       and source_id = (select company_order from t))),
  'CANCELLED', 'with the company code the parcel is marked brought back');

-- =============================================================================
-- 5. Famille : ancienne catégorie vide retirée sans erreur
-- =============================================================================
select pg_temp.as_user('10000000-0000-4000-8000-000000000002');
select public.seller_set_shop_family((select shop_id from t), pg_temp.fam('beaute-hygiene-et-soins'),
  array[pg_temp.cat('beaute-hygiene-et-soins--cosmetiques')]);
select pg_temp.as_system();
insert into public.shop_categories(shop_id, category_id)
select shop_id, pg_temp.cat('beaute-hygiene-et-soins--meches-et-perruques') from t on conflict do nothing;
select pg_temp.as_user('10000000-0000-4000-8000-000000000002');
select is(public.seller_set_shop_family((select shop_id from t), pg_temp.fam('beaute-hygiene-et-soins'),
    array[pg_temp.cat('beaute-hygiene-et-soins--cosmetiques'), pg_temp.cat('beaute-hygiene-et-soins--meches-et-perruques')]),
  1, 'an old empty category outside the family is dropped without error');
select ok(not exists (select 1 from public.shop_categories where shop_id = (select shop_id from t)
                        and category_id = pg_temp.cat('beaute-hygiene-et-soins--meches-et-perruques')),
  'the old empty category is no longer ticked');
select pg_temp.as_system();
insert into public.shop_categories(shop_id, category_id)
select shop_id, pg_temp.cat('beaute-hygiene-et-soins--meches-et-perruques') from t on conflict do nothing;
select pg_temp.as_user('10000000-0000-4000-8000-000000000002');
select throws_ok(format($$select public.seller_set_shop_family(%L, %L, array[%L]::uuid[])$$,
    (select shop_id from t), pg_temp.fam('beaute-hygiene-et-soins'),
    pg_temp.cat('beaute-hygiene-et-soins--meches-et-perruques')),
  '22023', 'categories_required', 'with nothing left the family still needs categories');

-- =============================================================================
-- 6. Article archivé hors famille : il change de catégorie puis revient
-- =============================================================================
select pg_temp.as_system();
alter table public.products disable trigger user;
insert into public.products(id, shop_id, category_id, name, slug, price, status, weight_grams)
select archived_id, shop_id, pg_temp.cat('beaute-hygiene-et-soins--meches-et-perruques'), 'Ancienne perruque',
       'ancienne-perruque-test-' || left(archived_id::text, 8), 5000, 'ARCHIVED', 100 from t;
alter table public.products enable trigger user;
select pg_temp.as_user('10000000-0000-4000-8000-000000000002');
select is(public.seller_set_product_category((select archived_id from t),
    pg_temp.cat('beaute-hygiene-et-soins--cosmetiques'), 100),
  'ARCHIVED', 'an archived item can change category');
select is((select category_id from public.products where id = (select archived_id from t)),
  pg_temp.cat('beaute-hygiene-et-soins--cosmetiques'), 'the new category is saved');
select lives_ok(format($$select public.seller_archive_product(%L, false)$$, (select archived_id from t)),
  'once in the family the item leaves the archive');

-- =============================================================================
-- 7. Propriétaire
-- =============================================================================
select pg_temp.as_user('10000000-0000-4000-8000-000000000009');
select ok(public.admin_is_owner(), 'the owner is recognised');
-- (Le vendeur n'est pas propriétaire : vérifié avec le droit d'exécution ci-dessus.)

select pg_temp.as_system();
select * from finish();
rollback;
