begin;
select plan(10);

-- Boutique démo du vendeur démo (seed.test.sql) et clients démo.
create temporary table t_ctx on commit drop as
select sh.id as shop_id, sh.seller_id
from public.shops sh
join public.sellers s on s.id = sh.seller_id
where s.user_id = '10000000-0000-4000-8000-000000000002'
limit 1;

select ok(
  (select count(*) from t_ctx) = 1,
  'the demo seller shop exists for the review tests'
);

select ok(
  not has_function_privilege('anon', 'private.is_shop_insider(uuid,uuid)', 'EXECUTE')
  and not has_function_privilege('authenticated', 'private.is_shop_insider(uuid,uuid)', 'EXECUTE')
  and not has_function_privilege('authenticated', 'private.guard_review_author()', 'EXECUTE'),
  'review guard helpers are not callable by API clients'
);

select ok(
  exists (
    select 1 from pg_trigger
    where tgrelid = 'public.reviews'::regclass
      and tgname = 'trg_reviews_guard_author'
      and not tgisinternal
  ),
  'reviews are guarded by a trigger whatever the write path'
);

select ok(
  position('cannot_review_own_shop' in pg_get_functiondef('private.create_review(uuid,uuid,integer,text,text[])'::regprocedure)) > 0
  and position('review_window_expired_or_product_not_delivered' in pg_get_functiondef('private.create_review(uuid,uuid,integer,text,text[])'::regprocedure)) > 0,
  'create_review refuses the shop team and still requires a recent delivered purchase'
);

select ok(
  position('is_shop_insider' in pg_get_functiondef('public.shop_review_summary(uuid)'::regprocedure)) > 0
  and position('is_shop_insider' in pg_get_functiondef('public.product_reviews_public(uuid,integer)'::regprocedure)) > 0
  and position('is_shop_insider' in pg_get_functiondef('private.refresh_product_sales_stats()'::regprocedure)) > 0,
  'public averages, counts and review lists ignore ratings from the shop team'
);

-- Le vendeur ne peut pas noter sa propre boutique, même en écrivant directement.
select throws_ok(
  $$insert into public.reviews(customer_id, shop_id, rating, status)
    select '10000000-0000-4000-8000-000000000002', shop_id, 5, 'PENDING' from t_ctx$$,
  'P0001',
  'cannot_review_own_shop',
  'a seller cannot insert a review on their own shop'
);

-- Un client sans achat livré ne peut pas noter.
select throws_ok(
  $$insert into public.reviews(customer_id, shop_id, rating, status)
    select '10000000-0000-4000-8000-000000000001', shop_id, 5, 'PENDING' from t_ctx$$,
  'P0001',
  'review_requires_delivered_purchase',
  'a customer without a delivered purchase cannot leave stars'
);

-- Un membre de l'équipe du vendeur ne peut pas noter non plus.
insert into public.seller_staff(seller_id, user_id, role_code, status, invited_by)
select seller_id, '10000000-0000-4000-8000-000000000001', 'VENDEUR', 'ACTIVE',
       '10000000-0000-4000-8000-000000000002'
from t_ctx;

select throws_ok(
  $$insert into public.reviews(customer_id, shop_id, rating, status)
    select '10000000-0000-4000-8000-000000000001', shop_id, 5, 'PENDING' from t_ctx$$,
  'P0001',
  'cannot_review_own_shop',
  'a member of the seller team cannot review that shop'
);

-- Par l'API : le vendeur connecté (auth.uid() lu dans le jeton) est refusé.
update public.profiles set status = 'ACTIVE'::public.account_status
where id = '10000000-0000-4000-8000-000000000002';
select set_config(
  'request.jwt.claims',
  '{"sub":"10000000-0000-4000-8000-000000000002","role":"authenticated"}',
  true
);

select throws_ok(
  $$select public.create_review(null, (select shop_id from t_ctx), 5, null, '{}'::text[])$$,
  'P0001',
  'cannot_review_own_shop',
  'create_review refuses a seller rating their own shop'
);

select is(
  (select count(*)::integer from public.reviews r join t_ctx on r.shop_id = t_ctx.shop_id),
  0,
  'no review was written on the demo shop by its seller or team'
);

select * from finish();
rollback;
