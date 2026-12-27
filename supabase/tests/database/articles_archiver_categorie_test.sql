-- Articles du vendeur : archiver, remettre en vente, supprimer, catégorie, date d'expiration.
begin;
select plan(26);

-- Client démo (…0001), vendeur démo (…0002), second vendeur (…0004).
alter table public.orders disable trigger user;
alter table public.order_groups disable trigger user;
alter table public.order_items disable trigger user;

update public.profiles set status = 'ACTIVE'::public.account_status
where id in ('10000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002',
             '10000000-0000-4000-8000-000000000004');

create or replace function pg_temp.as_user(p_id text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_id, 'role', 'authenticated')::text, true);
$$;
create or replace function pg_temp.as_system() returns void language sql as $$
  select set_config('request.jwt.claims', '', true);
$$;
create or replace function pg_temp.shop() returns uuid language sql as $$
  select sh.id from public.shops sh join public.sellers s on s.id = sh.seller_id
  where s.user_id = '10000000-0000-4000-8000-000000000002' order by sh.created_at limit 1;
$$;
create or replace function pg_temp.cat() returns uuid language sql as $$
  select sc.category_id from public.shop_categories sc
  join public.categories c on c.id = sc.category_id
  where sc.shop_id = pg_temp.shop() and c.is_active and not c.weight_must_be_exact
  order by c.slug limit 1;
$$;
create or replace function pg_temp.status(p_id uuid) returns text language sql as $$
  select status::text from public.products where id = p_id;
$$;

create temporary table t_ctx (k text primary key, v uuid) on commit drop;

-- Boutique validée ; deux catégories en plus : une à poids exact, une hors boutique.
update public.shops set status = 'ACTIVE', verification_status = 'VERIFIED' where id = pg_temp.shop();
insert into t_ctx select 'other', c.id from public.categories c
  join public.shop_categories sc on sc.category_id = c.id and sc.shop_id = pg_temp.shop()
  where c.is_active and not c.weight_must_be_exact and c.id <> pg_temp.cat()
  order by c.slug limit 1;
insert into t_ctx select 'exact', c.id from public.categories c
  join public.shop_categories sc on sc.category_id = c.id and sc.shop_id = pg_temp.shop()
  where c.is_active and c.weight_must_be_exact order by c.slug limit 1;
insert into t_ctx select 'outside', c.id from public.categories c
  where c.is_active and c.id not in (pg_temp.cat(), (select v from t_ctx where k = 'other'), (select v from t_ctx where k = 'exact'))
  order by c.slug limit 1;
delete from public.shop_categories
 where shop_id = pg_temp.shop() and category_id = (select v from t_ctx where k = 'outside');

select pg_temp.as_user('10000000-0000-4000-8000-000000000002');
insert into t_ctx select 'p', public.create_seller_product(pg_temp.shop(), 'Savon noir', 1500, pg_temp.cat(),
  'Savon artisanal', 5, false, null, 200);
insert into t_ctx select 'sold', public.create_seller_product(pg_temp.shop(), 'Beurre de karité', 2500, pg_temp.cat(),
  null, 5, false, null, 250);
select pg_temp.as_system();
-- Ancien brouillon sans poids (avant la règle du poids).
insert into public.products(shop_id, category_id, name, slug, price, status)
values (pg_temp.shop(), pg_temp.cat(), 'Brouillon sans poids', 'brouillon-sans-poids-' || substring(md5(gen_random_uuid()::text), 1, 8), 1000, 'DRAFT');
insert into t_ctx select 'nw', id from public.products where name = 'Brouillon sans poids' and shop_id = pg_temp.shop();
grant select on t_ctx to authenticated;
update public.products set status = 'ACTIVE' where id in ((select v from t_ctx where k = 'p'), (select v from t_ctx where k = 'sold'));
-- « Beurre » a déjà été commandé.
insert into t_ctx values ('order', gen_random_uuid()), ('group', gen_random_uuid());
insert into public.orders(id, customer_id, status, subtotal, total)
select v, '10000000-0000-4000-8000-000000000001', 'PAID', 2500, 2500 from t_ctx where k = 'order';
insert into public.order_groups(id, order_id, shop_id, status, subtotal)
select (select v from t_ctx where k = 'group'), (select v from t_ctx where k = 'order'), pg_temp.shop(), 'PAID', 2500;
insert into public.order_items(order_group_id, product_id, product_name, quantity, unit_price, total_price)
select (select v from t_ctx where k = 'group'), (select v from t_ctx where k = 'sold'), 'Beurre de karité', 1, 2500, 2500;

-- 1. Droits.
select ok(
  has_function_privilege('authenticated', 'public.seller_archive_product(uuid,boolean)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.seller_archive_product(uuid,boolean)', 'EXECUTE')
  and has_function_privilege('authenticated', 'public.seller_delete_product(uuid)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.seller_delete_product(uuid)', 'EXECUTE')
  and has_function_privilege('authenticated', 'public.seller_set_product_category(uuid,uuid,integer)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.seller_set_product_category(uuid,uuid,integer)', 'EXECUTE')
  and has_function_privilege('authenticated', 'public.seller_set_product_expiry(uuid,boolean,date)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.seller_set_product_expiry(uuid,boolean,date)', 'EXECUTE')
  and not has_table_privilege('authenticated', 'private.seller_archived_products', 'SELECT'),
  'the product functions need an account; the archive notes stay private'
);

-- 2. Un autre vendeur ne touche pas à l'article.
select pg_temp.as_user('10000000-0000-4000-8000-000000000004');
select throws_ok(format($$select public.seller_archive_product(%L, true)$$, (select v from t_ctx where k = 'p')),
  '42501', 'product_not_owned', 'another seller cannot archive the item');
select throws_ok(format($$select public.seller_delete_product(%L)$$, (select v from t_ctx where k = 'p')),
  '42501', 'product_not_owned', 'another seller cannot delete the item');
select throws_ok(format($$select public.seller_set_product_category(%L, %L)$$, (select v from t_ctx where k = 'p'), (select v from t_ctx where k = 'other')),
  '42501', 'product_not_owned', 'another seller cannot move the item');

-- 3. Archiver : l'article n'est plus visible des clients ni modifiable.
select pg_temp.as_user('10000000-0000-4000-8000-000000000002');
select is(public.seller_archive_product((select v from t_ctx where k = 'p'), true), 'ARCHIVED',
  'the seller archives an item on sale');
select is(pg_temp.status((select v from t_ctx where k = 'p')), 'ARCHIVED', 'the item is archived');
select throws_ok(format($$select public.seller_update_product(%L, 'Savon', null, 1500)$$, (select v from t_ctx where k = 'p')),
  '22023', 'product_archived', 'an archived item cannot be edited');
select throws_ok(format($$select public.seller_set_product_expiry(%L, false, null)$$, (select v from t_ctx where k = 'p')),
  '22023', 'product_archived', 'nor have its expiry changed');
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
set local role authenticated;
select is((select count(*)::int from public.products where id = (select v from t_ctx where k = 'p')), 0,
  'buyers no longer see the archived item');
reset role;

-- 4. Remettre en vente : un article validé revient directement en vente.
select pg_temp.as_user('10000000-0000-4000-8000-000000000002');
select is(public.seller_archive_product((select v from t_ctx where k = 'p'), false), 'ACTIVE',
  'an archived item that was on sale goes back on sale');
select throws_ok(format($$select public.seller_archive_product(%L, false)$$, (select v from t_ctx where k = 'p')),
  '22023', 'product_not_archived', 'an item not archived cannot be unarchived');
-- Un brouillon archivé redevient brouillon.
select public.seller_archive_product((select v from t_ctx where k = 'nw'), true);
select is(public.seller_archive_product((select v from t_ctx where k = 'nw'), false), 'DRAFT',
  'an archived draft comes back as a draft');

-- 5. Supprimer : refusé si l'article a été commandé.
select throws_ok(format($$select public.seller_delete_product(%L)$$, (select v from t_ctx where k = 'sold')),
  '22023', 'product_has_orders', 'an item already ordered cannot be deleted');
select is(pg_temp.status((select v from t_ctx where k = 'sold')), 'ACTIVE', 'the ordered item is kept');
select is(public.seller_archive_product((select v from t_ctx where k = 'sold'), true), 'ARCHIVED',
  'it can be archived instead');

-- 6. Catégorie : seulement celles de la boutique, avec le poids demandé.
select throws_ok(format($$select public.seller_set_product_category(%L, %L)$$, (select v from t_ctx where k = 'p'), (select v from t_ctx where k = 'outside')),
  '42501', 'category_not_allowed_for_shop', 'a category the shop did not pick is refused');
select throws_ok(format($$select public.seller_set_product_category(%L, %L)$$, (select v from t_ctx where k = 'nw'), (select v from t_ctx where k = 'exact')),
  '22023', 'weight_required', 'a category that needs a weight asks for it');
select is(public.seller_set_product_category((select v from t_ctx where k = 'nw'), (select v from t_ctx where k = 'exact'), 1000),
  'DRAFT', 'with the weight the draft moves to the new category');
select is((select category_id::text || '/' || weight_grams from public.products where id = (select v from t_ctx where k = 'nw')),
  (select v from t_ctx where k = 'exact')::text || '/1000', 'the new category and weight are saved');
select is(public.seller_set_product_category((select v from t_ctx where k = 'p'), (select v from t_ctx where k = 'other')),
  'PENDING_REVIEW', 'an item on sale moved to another category goes back to review');

-- 7. Date d'expiration.
select throws_ok(format($$select public.seller_set_product_expiry(%L, true, %L)$$, (select v from t_ctx where k = 'nw'), current_date - 1),
  '22023', 'expiry_date_invalid', 'a past expiry date is refused');
select throws_ok(format($$select public.seller_set_product_expiry(%L, true, null)$$, (select v from t_ctx where k = 'nw')),
  '22023', 'expiry_date_required', 'a perishable item needs a date');
select lives_ok(format($$select public.seller_set_product_expiry(%L, true, %L)$$, (select v from t_ctx where k = 'nw'), current_date + 10),
  'the seller sets an expiry date');
select is((select expiry_date from public.products where id = (select v from t_ctx where k = 'nw')), current_date + 10,
  'the expiry date is saved');

-- 8. Supprimer un article jamais commandé.
select lives_ok(format($$select public.seller_delete_product(%L)$$, (select v from t_ctx where k = 'nw')),
  'the seller deletes an item never ordered');
select is((select count(*)::int from public.products where id = (select v from t_ctx where k = 'nw')), 0,
  'the item is gone');

select * from finish();
rollback;
