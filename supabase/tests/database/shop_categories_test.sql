begin;
select plan(20);

-- Client démo (…0001) et vendeur démo (…0002).
update public.profiles set status = 'ACTIVE'::public.account_status
where id in ('10000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002');

create or replace function pg_temp.as_user(p_id text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_id, 'role', 'authenticated')::text, true);
$$;
create or replace function pg_temp.cat(p_slug text) returns uuid language sql as $$
  select id from public.categories where slug = p_slug;
$$;
create or replace function pg_temp.shop() returns uuid language sql as $$
  select sh.id from public.shops sh join public.sellers s on s.id = sh.seller_id
  where s.user_id = '10000000-0000-4000-8000-000000000002' order by sh.created_at limit 1;
$$;

-- 1. Catégories ajoutées.
select is((select count(*)::int from public.categories where slug in (
  'epicerie-et-alimentation--sodas-et-boissons-gazeuses', 'epicerie-et-alimentation--boissons-locales',
  'mode-femme--hauts-et-chemisiers', 'mode-femme--jupes-et-pantalons',
  'beaute-hygiene-et-soins--ongles-et-manucure', 'maison-meubles-et-decoration--charbon-et-bois',
  'agriculture-elevage-et-peche--betail', 'agriculture-elevage-et-peche--volaille',
  'bebe-enfants-et-maternite--vetements-enfant') and is_active), 9, 'the 9 missing categories are added');
select ok((select bool_and(weight_must_be_exact) from public.categories where slug in (
  'epicerie-et-alimentation--viandes-et-poissons', 'agriculture-elevage-et-peche--betail',
  'agriculture-elevage-et-peche--volaille')), 'meat, fish, cattle and poultry ask for an exact weight');

-- 2. Droits.
select ok(
  has_function_privilege('authenticated', 'public.seller_set_shop_categories(uuid,uuid[])', 'EXECUTE')
  and not has_function_privilege('anon', 'public.seller_set_shop_categories(uuid,uuid[])', 'EXECUTE')
  and has_function_privilege('authenticated', 'public.seller_set_product_weight(uuid,integer)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.seller_set_product_weight(uuid,integer)', 'EXECUTE')
  and not has_function_privilege('authenticated', 'private.enforce_shop_category()', 'EXECUTE')
  and not has_table_privilege('authenticated', 'public.shop_categories', 'INSERT')
  and not has_table_privilege('authenticated', 'public.shop_categories', 'DELETE'),
  'shop categories change only through the seller function'
);

-- 3. Le vendeur choisit seulement Cosmétiques.
select pg_temp.as_user('10000000-0000-4000-8000-000000000002');
select is(public.seller_set_shop_categories(pg_temp.shop(),
  array[pg_temp.cat('beaute-hygiene-et-soins--cosmetiques')]), 1, 'a seller picks the shop categories');
select is((select count(*)::int from public.shop_categories where shop_id = pg_temp.shop()), 1,
  'only the chosen category stays');
select throws_ok(format($$select public.seller_set_shop_categories(%L, '{}'::uuid[])$$, pg_temp.shop()),
  '22023', 'categories_required', 'a shop needs at least one category');

-- 4. Articles hors catégorie refusés.
select throws_ok(format($$select public.create_seller_product(%L, 'Mèche brésilienne', 5000, %L, null, 1, false, null, 200)$$,
  pg_temp.shop(), pg_temp.cat('beaute-hygiene-et-soins--meches-et-perruques')),
  '42501', 'category_not_allowed_for_shop', 'a cosmetics shop cannot add hair extensions');
select throws_ok(format($$select public.create_seller_product(%L, 'Sans catégorie', 5000, null, null, 1, false, null, 200)$$,
  pg_temp.shop()), '22023', 'category_required', 'an item needs a category');

-- 5. Poids obligatoire.
select throws_ok(format($$select public.create_seller_product(%L, 'Crème visage', 2500, %L)$$,
  pg_temp.shop(), pg_temp.cat('beaute-hygiene-et-soins--cosmetiques')),
  '22023', 'weight_required', 'an item needs a weight');
select throws_ok(format($$select public.create_seller_product(%L, 'Crème visage', 2500, %L, null, 1, false, null, 0)$$,
  pg_temp.shop(), pg_temp.cat('beaute-hygiene-et-soins--cosmetiques')),
  '22023', 'weight_invalid', 'a zero weight is refused');
select lives_ok(format($$select public.create_seller_product(%L, 'Crème visage', 2500, %L, null, 1, false, null, 250)$$,
  pg_temp.shop(), pg_temp.cat('beaute-hygiene-et-soins--cosmetiques')),
  'an item in a chosen category with a weight is created');
select is((select weight_grams from public.products where shop_id = pg_temp.shop() and name = 'Crème visage'),
  250, 'the weight is saved');

-- 6. Déplacer un article vers une autre catégorie est aussi contrôlé.
select throws_ok(format($$update public.products set category_id = %L where shop_id = %L and name = 'Crème visage'$$,
  pg_temp.cat('beaute-hygiene-et-soins--meches-et-perruques'), pg_temp.shop()),
  '42501', 'category_not_allowed_for_shop', 'an item cannot be moved out of the shop categories');
select throws_ok(format($$update public.products set weight_grams = null where shop_id = %L and name = 'Crème visage'$$,
  pg_temp.shop()), '22023', 'weight_required', 'the weight cannot be removed');
select lives_ok(format($$select public.seller_set_product_weight(
  (select id from public.products where shop_id = %L and name = 'Crème visage'), 300)$$, pg_temp.shop()),
  'the seller can correct the weight');

-- 7. Produits numériques : pas de poids.
select lives_ok(format($$select public.seller_set_shop_family(%L,
  (select id from public.category_types where slug = 'produits-numeriques'), array[%L, %L]::uuid[])$$, pg_temp.shop(),
  pg_temp.cat('beaute-hygiene-et-soins--cosmetiques'), pg_temp.cat('produits-numeriques--billets-electroniques')),
  'the seller moves to the digital family and keeps the category that still has items');
select lives_ok(format($$select public.create_seller_product(%L, 'Billet concert', 3000, %L)$$,
  pg_temp.shop(), pg_temp.cat('produits-numeriques--billets-electroniques')),
  'a digital item needs no weight');

-- 7b. Une catégorie qui a encore des articles ne peut pas être décochée.
select throws_ok(format($$select public.seller_set_shop_categories(%L, array[%L]::uuid[])$$, pg_temp.shop(),
  pg_temp.cat('produits-numeriques--billets-electroniques')),
  '22023', 'category_in_use', 'a category with items cannot be removed');

-- 7c. Un ancien article sans poids ne part pas en validation.
select set_config('request.jwt.claims', '', true);
alter table public.products disable trigger user;
insert into public.products(id, shop_id, category_id, name, slug, price, status)
values ('20000000-0000-4000-8000-0000000000aa', pg_temp.shop(), pg_temp.cat('beaute-hygiene-et-soins--cosmetiques'),
        'Ancien savon', 'ancien-savon-test', 500, 'DRAFT');
alter table public.products enable trigger user;
alter table public.product_images disable trigger user;
insert into public.product_images(product_id, storage_path, image_role)
values ('20000000-0000-4000-8000-0000000000aa', 'test/ancien-savon.jpg', 'PRODUCT');
alter table public.product_images enable trigger user;
select pg_temp.as_user('10000000-0000-4000-8000-000000000002');
select throws_ok($$select public.submit_seller_product_for_review('20000000-0000-4000-8000-0000000000aa')$$,
  '22023', 'weight_required', 'an old item without weight cannot be sent for review');

-- 8. Un autre compte ne peut pas changer les catégories de la boutique.
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select throws_ok(format($$select public.seller_set_shop_categories(%L, array[%L]::uuid[])$$, pg_temp.shop(),
  pg_temp.cat('beaute-hygiene-et-soins--meches-et-perruques')),
  '42501', 'shop_not_owned', 'a customer cannot change a shop categories');

select set_config('request.jwt.claims', '', true);
select * from finish();
rollback;
