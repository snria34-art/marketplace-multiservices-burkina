-- Suivi : le client voit son livreur. Vendeur : modifier, retirer, remettre en vente.
begin;
select plan(27);

-- Client démo (…0001), vendeur démo (…0002), livreur démo (…0003),
-- second vendeur (restaurant démo …0004), autre client (…0005).
-- Déclencheurs des commandes et des affectations coupés : on ne teste ici que
-- la lecture du suivi.
alter table public.orders disable trigger user;
alter table public.order_groups disable trigger user;
alter table public.order_packages disable trigger user;
alter table public.delivery_assignments disable trigger user;

update public.profiles set status = 'ACTIVE'::public.account_status
where id in ('10000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002',
             '10000000-0000-4000-8000-000000000003', '10000000-0000-4000-8000-000000000004',
             '10000000-0000-4000-8000-000000000005');
update public.profiles set first_name = 'Issa', phone = '+22670000003'
where id = '10000000-0000-4000-8000-000000000003';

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
  where sc.shop_id = pg_temp.shop() and c.is_active order by c.slug limit 1;
$$;
create or replace function pg_temp.status(p_id uuid) returns text language sql as $$
  select status::text from public.products where id = p_id;
$$;

create temporary table t_ids on commit drop as
select gen_random_uuid() as order_id, gen_random_uuid() as group_id,
       gen_random_uuid() as pkg, gen_random_uuid() as asg;
create temporary table t_ctx (k text primary key, v uuid) on commit drop;

insert into public.orders(id, customer_id, status, subtotal, total)
select order_id, '10000000-0000-4000-8000-000000000001', 'PAID', 1000, 1000 from t_ids;
insert into public.order_groups(id, order_id, shop_id, status, subtotal)
select group_id, order_id, pg_temp.shop(), 'PAID', 1000 from t_ids;
insert into public.order_packages(id, order_group_id, status)
select pkg, group_id, 'READY_FOR_PICKUP'::public.delivery_status from t_ids;
insert into public.delivery_assignments(id, package_id, courier_id, status, assigned_at)
select asg, pkg, '10000000-0000-4000-8000-000000000003'::uuid, 'ASSIGNED'::public.delivery_status, now() from t_ids;

-- 1. Droits.
select ok(
  has_function_privilege('authenticated', 'public.my_order_delivery_tracking(uuid)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.my_order_delivery_tracking(uuid)', 'EXECUTE')
  and has_function_privilege('authenticated', 'public.seller_update_product(uuid,text,text,numeric)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.seller_update_product(uuid,text,text,numeric)', 'EXECUTE')
  and has_function_privilege('authenticated', 'public.seller_set_product_on_sale(uuid,boolean)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.seller_set_product_on_sale(uuid,boolean)', 'EXECUTE')
  and not has_function_privilege('authenticated', 'private.queue_product_review(uuid)', 'EXECUTE')
  and not has_table_privilege('authenticated', 'private.seller_paused_products', 'SELECT'),
  'tracking and product functions need an account; helpers stay private'
);

-- 2. Avant l'acceptation du livreur : rien.
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select is((select count(*)::int from public.my_order_delivery_tracking((select order_id from t_ids))), 0,
  'no courier is shown before the courier accepts');

-- 3. Après l'acceptation : le client voit son livreur.
select pg_temp.as_system();
update public.delivery_assignments set status = 'ACCEPTED', accepted_at = now()
where id = (select asg from t_ids);
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select is((select count(*)::int from public.my_order_delivery_tracking((select order_id from t_ids))), 1,
  'the customer sees the accepted courier');
select is((select courier_id from public.my_order_delivery_tracking((select order_id from t_ids))),
  '10000000-0000-4000-8000-000000000003'::uuid, 'with the courier id for the map');
select is((select courier_name from public.my_order_delivery_tracking((select order_id from t_ids))),
  'Issa', 'with the courier first name');
select is((select courier_phone from public.my_order_delivery_tracking((select order_id from t_ids))),
  '+22670000003', 'with the courier phone');
select is((select package_id from public.my_order_delivery_tracking((select order_id from t_ids))),
  (select pkg from t_ids), 'for the right package');

-- 3 bis. La position du livreur se lit sans erreur (la règle se lisait elle-même) :
-- le client de la commande voit la dernière position, un autre client non.
select pg_temp.as_system();
insert into public.courier_locations(courier_id, location, recorded_at)
values ('10000000-0000-4000-8000-000000000003', st_setsrid(st_makepoint(-1.52, 12.37), 4326)::geography, now() - interval '1 minute'),
       ('10000000-0000-4000-8000-000000000003', st_setsrid(st_makepoint(-1.53, 12.36), 4326)::geography, now());
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
set local role authenticated;
select lives_ok($$select count(*) from public.courier_locations$$, 'reading courier positions no longer fails');
select is((select count(*)::int from public.courier_locations
            where courier_id = '10000000-0000-4000-8000-000000000003'), 1,
  'the customer sees only the latest position of their courier');
reset role;
select pg_temp.as_user('10000000-0000-4000-8000-000000000005');
set local role authenticated;
select is((select count(*)::int from public.courier_locations
            where courier_id = '10000000-0000-4000-8000-000000000003'), 0,
  'another customer sees no position');
reset role;

-- 4. Un autre client ne voit rien.
select pg_temp.as_user('10000000-0000-4000-8000-000000000005');
select throws_ok(format($$select * from public.my_order_delivery_tracking(%L)$$, (select order_id from t_ids)),
  'P0001', 'order_not_found', 'another customer cannot read this tracking');

-- 5. Une livraison terminée n'est plus affichée.
select pg_temp.as_system();
update public.delivery_assignments set status = 'DELIVERED', completed_at = now()
where id = (select asg from t_ids);
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select is((select count(*)::int from public.my_order_delivery_tracking((select order_id from t_ids))), 0,
  'a finished delivery is no longer shown as current');

-- Articles : un article en vente du vendeur démo.
select pg_temp.as_user('10000000-0000-4000-8000-000000000002');
insert into t_ctx select 'p', public.create_seller_product(pg_temp.shop(), 'Savon noir', 1500, pg_temp.cat(),
  'Savon artisanal', 5, false, null, 200);
insert into t_ctx select 'draft', public.create_seller_product(pg_temp.shop(), 'Beurre de karité', 2500, pg_temp.cat(),
  null, 5, false, null, 250);
select pg_temp.as_system();
update public.products set status = 'ACTIVE' where id = (select v from t_ctx where k = 'p');

-- 6. Un autre vendeur ne peut pas modifier l'article.
select pg_temp.as_user('10000000-0000-4000-8000-000000000004');
select throws_ok(format($$select public.seller_update_product(%L, 'Volé', null, 10)$$, (select v from t_ctx where k = 'p')),
  '42501', 'product_not_owned', 'another seller cannot edit the item');
select throws_ok(format($$select public.seller_set_product_on_sale(%L, false)$$, (select v from t_ctx where k = 'p')),
  '42501', 'product_not_owned', 'another seller cannot take the item off sale');

-- 7. Prix : code personnel obligatoire.
select pg_temp.as_user('10000000-0000-4000-8000-000000000002');
delete from private.code_elevations where user_id = '10000000-0000-4000-8000-000000000002';
select throws_ok(format($$select public.seller_update_product(%L, 'Savon noir', 'Savon artisanal', 2000)$$,
  (select v from t_ctx where k = 'p')),
  'P0001', 'personal_code_required', 'a price change needs the personal code');
select throws_ok(format($$select public.seller_update_product(%L, 'S', 'Savon artisanal', 1500)$$,
  (select v from t_ctx where k = 'p')),
  '22023', 'name_invalid', 'the name is checked like a new item');

insert into private.code_elevations(user_id, expires_at)
values ('10000000-0000-4000-8000-000000000002', now() + interval '5 minutes')
on conflict (user_id) do update set expires_at = excluded.expires_at;
select is(public.seller_update_product((select v from t_ctx where k = 'p'), 'Savon noir', 'Savon artisanal', 2000),
  'ACTIVE', 'with the code the seller changes the price and the item stays on sale');
select is((select price from public.products where id = (select v from t_ctx where k = 'p')), 2000::numeric,
  'the new price is saved');

-- 8. Nom changé : l'article repasse en validation, comme un nouvel article.
select is(public.seller_update_product((select v from t_ctx where k = 'p'), 'Savon noir au karité', 'Savon artisanal', 2000),
  'PENDING_REVIEW', 'a new name sends the item back to review');
select ok(exists (select 1 from private.catalog_moderation_findings f
                   where f.product_id = (select v from t_ctx where k = 'p')
                     and f.rule_code = 'AI_PRODUCT_REVIEW' and f.status = 'OPEN'),
  'the team has the item to review');

-- 9. Retrait puis remise en vente.
select pg_temp.as_system();
update public.products set status = 'ACTIVE' where id = (select v from t_ctx where k = 'p');
select pg_temp.as_user('10000000-0000-4000-8000-000000000002');
select is(public.seller_set_product_on_sale((select v from t_ctx where k = 'p'), false), 'INACTIVE',
  'the seller takes the item off sale');
select is(pg_temp.status((select v from t_ctx where k = 'p')), 'INACTIVE', 'the item is no longer on sale');
select throws_ok(format($$update public.products set status = 'ACTIVE' where id = %L$$, (select v from t_ctx where k = 'p')),
  '42501', 'admin_approval_required', 'a direct change back to on sale is still refused');
select is(public.seller_set_product_on_sale((select v from t_ctx where k = 'p'), true), 'ACTIVE',
  'the seller puts the item back on sale');
select is(pg_temp.status((select v from t_ctx where k = 'p')), 'ACTIVE', 'the item is on sale again');

-- 10. Un article jamais validé ne peut pas être mis en vente par le vendeur.
select throws_ok(format($$select public.seller_set_product_on_sale(%L, true)$$, (select v from t_ctx where k = 'draft')),
  '22023', 'product_not_validated', 'an item never approved cannot be put on sale');

-- 11. Nom changé pendant le retrait : validation à la remise en vente.
select public.seller_set_product_on_sale((select v from t_ctx where k = 'p'), false);
select public.seller_update_product((select v from t_ctx where k = 'p'), 'Savon noir bio', 'Savon artisanal', 2000);
select is(public.seller_set_product_on_sale((select v from t_ctx where k = 'p'), true), 'PENDING_REVIEW',
  'an item renamed while off sale goes back to review');

select * from finish();
rollback;
