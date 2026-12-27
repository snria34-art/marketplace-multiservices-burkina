begin;
select plan(21);

update public.profiles set status = 'ACTIVE'::public.account_status
where id in ('10000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002');

create or replace function pg_temp.as_user(p_id text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_id, 'role', 'authenticated')::text, true);
$$;
create or replace function pg_temp.cat(p_slug text) returns uuid language sql as $$
  select id from public.categories where slug = p_slug;
$$;
create or replace function pg_temp.fam(p_slug text) returns uuid language sql as $$
  select id from public.category_types where slug = p_slug;
$$;
create or replace function pg_temp.shop() returns uuid language sql as $$
  select sh.id from public.shops sh join public.sellers s on s.id = sh.seller_id
  where s.user_id = '10000000-0000-4000-8000-000000000002' order by sh.created_at limit 1;
$$;

-- 1. Les mèches ont leur propre famille.
select is((select t.slug from public.categories c join public.category_types t on t.id = c.category_type_id
           where c.slug = 'beaute-hygiene-et-soins--meches-et-perruques'),
  'cheveux-meches-et-perruques', 'hair extensions are in their own family');
select is((select count(*)::int from public.categories c
           where c.category_type_id = pg_temp.fam('cheveux-meches-et-perruques') and c.is_active), 4,
  'the hair family has its catalogue');

-- 2. Mélanges permis.
select ok(private.family_allows(pg_temp.fam('mode-femme'), pg_temp.fam('mode-homme')),
  'women and men clothing can be mixed');
select ok(not private.family_allows(pg_temp.fam('mode-femme'), pg_temp.fam('chaussures-et-sacs')),
  'bags and clothing cannot be mixed');
select ok(not private.family_allows(pg_temp.fam('beaute-hygiene-et-soins'), pg_temp.fam('cheveux-meches-et-perruques')),
  'cosmetics and hair extensions cannot be mixed');

-- 3. Droits.
select ok(
  has_function_privilege('authenticated', 'public.seller_set_shop_family(uuid,uuid,uuid[])', 'EXECUTE')
  and not has_function_privilege('anon', 'public.seller_set_shop_family(uuid,uuid,uuid[])', 'EXECUTE')
  and not has_function_privilege('authenticated', 'private.family_allows(uuid,uuid)', 'EXECUTE')
  and has_table_privilege('anon', 'public.category_type_mixes', 'SELECT')
  and not has_table_privilege('authenticated', 'public.category_type_mixes', 'INSERT')
  and not has_column_privilege('authenticated', 'public.shops', 'product_family_id', 'UPDATE'),
  'the family changes only through the seller function'
);

-- 4. Une boutique de cosmétiques.
select pg_temp.as_user('10000000-0000-4000-8000-000000000002');
select is(public.seller_set_shop_family(pg_temp.shop(), pg_temp.fam('beaute-hygiene-et-soins'),
  array[pg_temp.cat('beaute-hygiene-et-soins--cosmetiques'), pg_temp.cat('beaute-hygiene-et-soins--parfums')]),
  2, 'a seller picks the cosmetics family');
select is((select product_family_id from public.shops where id = pg_temp.shop()),
  pg_temp.fam('beaute-hygiene-et-soins'), 'the family is saved on the shop');
select throws_ok(format($$select public.seller_set_shop_family(%L, %L, array[%L, %L]::uuid[])$$,
  pg_temp.shop(), pg_temp.fam('beaute-hygiene-et-soins'),
  pg_temp.cat('beaute-hygiene-et-soins--cosmetiques'), pg_temp.cat('beaute-hygiene-et-soins--meches-et-perruques')),
  '22023', 'category_not_in_family', 'a cosmetics shop cannot tick hair extensions');
select lives_ok(format($$select public.create_seller_product(%L, 'Crème visage', 2500, %L, null, 1, false, null, 250)$$,
  pg_temp.shop(), pg_temp.cat('beaute-hygiene-et-soins--cosmetiques')),
  'a cosmetics item is created');

-- 5. Ancienne catégorie hors famille qui a encore des articles.
select set_config('request.jwt.claims', '', true);
insert into public.shop_categories(shop_id, category_id)
values (pg_temp.shop(), pg_temp.cat('beaute-hygiene-et-soins--meches-et-perruques')) on conflict do nothing;
alter table public.products disable trigger user;
insert into public.products(id, shop_id, category_id, name, slug, price, status, weight_grams)
values ('20000000-0000-4000-8000-0000000000bb', pg_temp.shop(),
        pg_temp.cat('beaute-hygiene-et-soins--meches-et-perruques'), 'Ancienne mèche', 'ancienne-meche-test', 5000, 'DRAFT', 100);
alter table public.products enable trigger user;
select pg_temp.as_user('10000000-0000-4000-8000-000000000002');
select throws_ok(format($$select public.create_seller_product(%L, 'Nouvelle mèche', 5000, %L, null, 1, false, null, 100)$$,
  pg_temp.shop(), pg_temp.cat('beaute-hygiene-et-soins--meches-et-perruques')),
  '42501', 'category_not_allowed_for_shop', 'no new item outside the family, even in an old category');
select lives_ok(format($$select public.seller_set_shop_family(%L, %L, array[%L, %L]::uuid[])$$,
  pg_temp.shop(), pg_temp.fam('beaute-hygiene-et-soins'),
  pg_temp.cat('beaute-hygiene-et-soins--cosmetiques'), pg_temp.cat('beaute-hygiene-et-soins--meches-et-perruques')),
  'an old category with items can stay');
select throws_ok(format($$select public.seller_set_shop_family(%L, %L, array[%L]::uuid[])$$,
  pg_temp.shop(), pg_temp.fam('beaute-hygiene-et-soins'), pg_temp.cat('beaute-hygiene-et-soins--cosmetiques')),
  '22023', 'category_in_use', 'an old category with items cannot be dropped');
select throws_ok(format($$update public.products set category_id = %L where shop_id = %L and name = 'Crème visage'$$,
  pg_temp.cat('beaute-hygiene-et-soins--meches-et-perruques'), pg_temp.shop()),
  '42501', 'category_not_allowed_for_shop', 'an item cannot be moved out of the family');

-- 5b. Un article archivé hors famille ne revient pas une fois sa catégorie retirée.
select set_config('request.jwt.claims', '', true);
update public.products set status = 'ARCHIVED' where id = '20000000-0000-4000-8000-0000000000bb';
select pg_temp.as_user('10000000-0000-4000-8000-000000000002');
select lives_ok(format($$select public.seller_set_shop_family(%L, %L, array[%L]::uuid[])$$,
  pg_temp.shop(), pg_temp.fam('beaute-hygiene-et-soins'), pg_temp.cat('beaute-hygiene-et-soins--cosmetiques')),
  'an unused old category can be dropped');
select throws_ok($$update public.products set status = 'DRAFT' where id = '20000000-0000-4000-8000-0000000000bb'$$,
  '42501', 'category_not_allowed_for_shop', 'an archived item outside the family cannot come back');
select set_config('request.jwt.claims', '', true);
update public.products set status = 'DRAFT' where id = '20000000-0000-4000-8000-0000000000bb';
insert into public.shop_categories(shop_id, category_id)
values (pg_temp.shop(), pg_temp.cat('beaute-hygiene-et-soins--meches-et-perruques')) on conflict do nothing;
select pg_temp.as_user('10000000-0000-4000-8000-000000000002');

-- 6. Familles qui se mélangent.
select lives_ok(format($$select public.seller_set_shop_family(%L, %L, array[%L, %L, %L, %L]::uuid[])$$,
  pg_temp.shop(), pg_temp.fam('mode-femme'),
  pg_temp.cat('mode-femme--robes'), pg_temp.cat('mode-homme--chemises-et-t-shirts'),
  pg_temp.cat('beaute-hygiene-et-soins--cosmetiques'), pg_temp.cat('beaute-hygiene-et-soins--meches-et-perruques')),
  'a clothing shop can mix women and men clothing');
select throws_ok(format($$select public.seller_set_shop_family(%L, %L, array[%L, %L, %L, %L]::uuid[])$$,
  pg_temp.shop(), pg_temp.fam('mode-femme'),
  pg_temp.cat('mode-femme--robes'), pg_temp.cat('mode-et-habillement--sacs'),
  pg_temp.cat('beaute-hygiene-et-soins--cosmetiques'), pg_temp.cat('beaute-hygiene-et-soins--meches-et-perruques')),
  '22023', 'category_not_in_family', 'a clothing shop cannot add bags');

-- 7. L'ancienne fonction garde la famille.
select lives_ok(format($$select public.seller_set_shop_categories(%L, array[%L, %L, %L]::uuid[])$$,
  pg_temp.shop(), pg_temp.cat('mode-femme--robes'),
  pg_temp.cat('beaute-hygiene-et-soins--cosmetiques'), pg_temp.cat('beaute-hygiene-et-soins--meches-et-perruques')),
  'older app versions still save categories');
select is((select product_family_id from public.shops where id = pg_temp.shop()),
  pg_temp.fam('mode-femme'), 'older app versions keep the family');

-- 8. Un autre compte ne peut rien changer.
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select throws_ok(format($$select public.seller_set_shop_family(%L, %L, array[%L]::uuid[])$$,
  pg_temp.shop(), pg_temp.fam('mode-homme'), pg_temp.cat('mode-homme--chemises-et-t-shirts')),
  '42501', 'shop_not_owned', 'a customer cannot change a shop family');

select set_config('request.jwt.claims', '', true);
select * from finish();
rollback;
