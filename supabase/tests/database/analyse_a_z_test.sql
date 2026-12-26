begin;
select plan(9);

update public.profiles set status = 'ACTIVE'::public.account_status
where id in ('10000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002');

create or replace function pg_temp.as_user(p_id text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_id, 'role', 'authenticated')::text, true);
$$;
create or replace function pg_temp.shop() returns uuid language sql as $$
  select sh.id from public.shops sh join public.sellers s on s.id = sh.seller_id
  where s.user_id = '10000000-0000-4000-8000-000000000002' order by sh.created_at limit 1;
$$;

-- Boutique validée au départ.
update public.shops set status = 'ACTIVE', verification_status = 'VERIFIED' where id = pg_temp.shop();

-- 1. Changer seulement le téléphone ne remet pas la boutique en validation.
select pg_temp.as_user('10000000-0000-4000-8000-000000000002');
select public.update_seller_shop(pg_temp.shop(), (select name from public.shops where id = pg_temp.shop()),
  'Nouvelle description', '70123456', 'Ouaga 2000',
  (select logo_url from public.shops where id = pg_temp.shop()),
  (select cover_url from public.shops where id = pg_temp.shop()));
select is((select status::text || '/' || verification_status::text from public.shops where id = pg_temp.shop()),
  'ACTIVE/VERIFIED', 'editing phone and description keeps the shop on sale');

-- 2. Changer le nom la remet en validation.
select public.update_seller_shop(pg_temp.shop(), 'Boutique renommée test', null, null, null, null, null);
select is((select status::text from public.shops where id = pg_temp.shop()),
  'PENDING_REVIEW', 'renaming the shop sends it back to review');

-- 3. Prix à 0 refusé.
create temp table price_probe(price numeric);
create trigger price_probe_guard before insert or update of price on price_probe
  for each row execute function private.refuse_free_product_price();
select throws_ok($$insert into price_probe values (0)$$,
  'P0001', 'price_invalid', 'a product cannot cost 0 FCFA');
select ok(exists(select 1 from pg_trigger where tgname = 'products_refuse_free_price'
  and tgrelid = 'public.products'::regclass), 'the price guard is on products');

-- 4. Droits.
select ok(has_function_privilege('authenticated', 'public.my_mechanic_profile()', 'EXECUTE')
  and not has_function_privilege('anon', 'public.my_mechanic_profile()', 'EXECUTE'),
  'only signed-in users read their mechanic profile');
select ok(not has_function_privilege('authenticated', 'private.add_order_id_to_package_notification()', 'EXECUTE'),
  'the notification helper is not callable');
select ok(exists(select 1 from pg_policies where tablename = 'product_variants' and policyname = 'product_variants_owner_read'),
  'sellers read the variants of their own products');
select ok(exists(select 1 from pg_policies where tablename = 'product_images' and policyname = 'product_images_owner_read'),
  'sellers read the photos of their own products');

-- 5. Une notification de colis reçoit l'identifiant de la commande.
insert into public.notifications(user_id, type, title, body, data)
select '10000000-0000-4000-8000-000000000001', 'delivery_update', 'Test', 'Test',
       jsonb_build_object('package_id', op.id::text)
from public.order_packages op limit 1;
select ok((select count(*) = 0 from public.order_packages) or exists(
  select 1 from public.notifications where title = 'Test' and data ? 'order_id'),
  'package notifications carry the order id');

select * from finish();
rollback;
