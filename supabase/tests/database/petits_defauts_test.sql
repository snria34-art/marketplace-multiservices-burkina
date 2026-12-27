-- Petits défauts (27 déc. 2026) : article archivé pendant sa validation.
-- Comptes démo (seed.test.sql) : 0002 vendeur (Boutique Démo), 0009 administrateur.
begin;
select plan(11);

update public.profiles set status = 'ACTIVE'::public.account_status
where id in ('10000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000009');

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
create or replace function pg_temp.cat(p_rank int) returns uuid language sql as $$
  select sc.category_id from public.shop_categories sc
  join public.categories c on c.id = sc.category_id
  where sc.shop_id = pg_temp.shop() and c.is_active and not c.weight_must_be_exact
  order by c.slug offset p_rank limit 1;
$$;
create or replace function pg_temp.status(p_id uuid) returns text language sql as $$
  select status::text from public.products where id = p_id;
$$;
create or replace function pg_temp.review(p_id uuid) returns private.catalog_moderation_findings language sql as $$
  select * from private.catalog_moderation_findings
  where product_id = p_id and rule_code = 'AI_PRODUCT_REVIEW';
$$;

create temporary table t_ctx (k text primary key, v uuid) on commit drop;
grant select on t_ctx to authenticated;

update public.shops set status = 'ACTIVE', verification_status = 'VERIFIED' where id = pg_temp.shop();

select pg_temp.as_user('10000000-0000-4000-8000-000000000002');
insert into t_ctx select 'a', public.create_seller_product(pg_temp.shop(), 'Savon au karité', 1500, pg_temp.cat(0),
  'Savon artisanal', 5, false, null, 200);
insert into t_ctx select 'b', public.create_seller_product(pg_temp.shop(), 'Pommade au karité', 2000, pg_temp.cat(0),
  'Pommade artisanale', 5, false, null, 150);
select pg_temp.as_system();
update public.products set status = 'ACTIVE'
 where id in ((select v from t_ctx where k = 'a'), (select v from t_ctx where k = 'b'));

-- Nouvelle catégorie : les deux articles repassent en validation.
select pg_temp.as_user('10000000-0000-4000-8000-000000000002');
select is(public.seller_set_product_category((select v from t_ctx where k = 'a'), pg_temp.cat(1)),
  'PENDING_REVIEW', 'an item on sale moved to another category waits for review');
select public.seller_set_product_category((select v from t_ctx where k = 'b'), pg_temp.cat(1));

-- 1. Archiver pendant la validation ferme la demande.
select is(public.seller_archive_product((select v from t_ctx where k = 'a'), true), 'ARCHIVED',
  'the seller archives an item waiting for review');
select is((pg_temp.review((select v from t_ctx where k = 'a'))).status, 'CLEARED',
  'its review request is closed');

-- 2. Une décision de l'équipe ne sort pas l'article des archives.
select pg_temp.as_user('10000000-0000-4000-8000-000000000009');
select ok(private.admin_decide_catalog_finding((pg_temp.review((select v from t_ctx where k = 'a'))).id,
  'REJECT', 'Photo floue, à refaire.'), 'the team can still record a refusal');
select is(pg_temp.status((select v from t_ctx where k = 'a')), 'ARCHIVED',
  'a refusal leaves the archived item in the archive');
select is((select previous_status from private.product_listing_restrictions
           where product_id = (select v from t_ctx where k = 'a') and active),
  'PENDING_REVIEW', 'the restriction keeps the status from before the archive');

-- 3. Sorti des archives après un refus : retiré de la vente.
select pg_temp.as_user('10000000-0000-4000-8000-000000000002');
select is(public.seller_archive_product((select v from t_ctx where k = 'a'), false), 'INACTIVE',
  'a refused item leaves the archive off sale');

-- 4. Sans décision : la validation est redemandée à la sortie des archives.
select public.seller_archive_product((select v from t_ctx where k = 'b'), true);
select is(public.seller_archive_product((select v from t_ctx where k = 'b'), false), 'PENDING_REVIEW',
  'an item archived while waiting comes back waiting');
select is((pg_temp.review((select v from t_ctx where k = 'b'))).status, 'OPEN',
  'its review request is open again');

-- 5. Demande d'explication sur un article archivé : il reste archivé.
select public.seller_archive_product((select v from t_ctx where k = 'b'), true);
select pg_temp.as_user('10000000-0000-4000-8000-000000000009');
select private.admin_decide_catalog_finding((pg_temp.review((select v from t_ctx where k = 'b'))).id,
  'REQUEST_INFO', 'Précisez la composition.');
select is(pg_temp.status((select v from t_ctx where k = 'b')), 'ARCHIVED',
  'asking for information leaves the archived item in the archive');

select pg_temp.as_system();
select ok(
  has_function_privilege('authenticated', 'public.seller_archive_product(uuid,boolean)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.seller_archive_product(uuid,boolean)', 'EXECUTE')
  and not has_function_privilege('anon', 'private.admin_decide_catalog_finding(uuid,text,text)', 'EXECUTE'),
  'rights are unchanged'
);

select * from finish();
rollback;
