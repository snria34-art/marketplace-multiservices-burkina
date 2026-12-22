begin;
select plan(17);

-- Livreur démo (…0003) dans le secteur 15 de Ouagadougou ; l'admin démo (…0009)
-- joue un second livreur à Bobo-Dioulasso. Les déclencheurs des commandes et des
-- paiements sont coupés, sauf l'alerte « nouvelle mission ».
alter table public.orders disable trigger user;
alter table public.order_groups disable trigger user;
alter table public.order_groups enable trigger trg_notify_couriers_new_mission;
alter table public.order_packages disable trigger user;
alter table public.payments disable trigger user;

update public.profiles set status = 'ACTIVE'::public.account_status
where id in ('10000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002',
             '10000000-0000-4000-8000-000000000003', '10000000-0000-4000-8000-000000000009');
insert into public.user_roles(user_id, role)
values ('10000000-0000-4000-8000-000000000009', 'COURIER')
on conflict do nothing;
insert into public.courier_applications(user_id, vehicle_type, zone, phone, status, available)
values ('10000000-0000-4000-8000-000000000003', 'MOTO', 'Ouagadougou, secteur 15', '70000003', 'APPROVED', true),
       ('10000000-0000-4000-8000-000000000009', 'MOTO', 'Bobo-Dioulasso', '70000009', 'APPROVED', true)
on conflict (user_id) do update set zone = excluded.zone, vehicle_type = excluded.vehicle_type,
  status = excluded.status, available = true, plate_number = null, vehicle_photo_path = null;

create temporary table t_ids on commit drop as
select gen_random_uuid() as o_near, gen_random_uuid() as g_near, gen_random_uuid() as p_near,
       gen_random_uuid() as o_far, gen_random_uuid() as g_far, gen_random_uuid() as p_far,
       gen_random_uuid() as o_cash1, gen_random_uuid() as o_cash2,
       (select sh.id from public.shops sh join public.sellers s on s.id = sh.seller_id
         where s.user_id = '10000000-0000-4000-8000-000000000002' limit 1) as shop_id;
grant select on t_ids to authenticated;

insert into public.orders(id, customer_id, status, subtotal, total, delivery_fee, delivery_address)
select o_far, '10000000-0000-4000-8000-000000000001'::uuid, 'PAID'::public.order_status, 1000, 2000, 1000,
       '{"city":"Koudougou","sector":"Secteur 3"}'::jsonb from t_ids;
insert into public.orders(id, customer_id, status, subtotal, total, delivery_fee, delivery_address)
select o_near, '10000000-0000-4000-8000-000000000001'::uuid, 'PAID'::public.order_status, 1000, 2000, 1000,
       '{"city":"Ouagadougou","sector":"Secteur 15"}'::jsonb from t_ids;
insert into public.orders(id, customer_id, status, subtotal, total, delivery_fee, delivery_address)
select o_cash1, '10000000-0000-4000-8000-000000000001'::uuid, 'DELIVERED'::public.order_status, 5000, 5000, 0, '{}'::jsonb from t_ids;
insert into public.orders(id, customer_id, status, subtotal, total, delivery_fee, delivery_address)
select o_cash2, '10000000-0000-4000-8000-000000000001'::uuid, 'DELIVERED'::public.order_status, 3000, 3000, 0, '{}'::jsonb from t_ids;
insert into public.order_groups(id, order_id, shop_id, status, subtotal)
select g_far, o_far, shop_id, 'PAID'::public.order_status, 1000 from t_ids;
insert into public.order_groups(id, order_id, shop_id, status, subtotal)
select g_near, o_near, shop_id, 'PAID'::public.order_status, 1000 from t_ids;
insert into public.order_packages(id, order_group_id, status)
select p_far, g_far, 'CREATED'::public.delivery_status from t_ids
union all select p_near, g_near, 'CREATED' from t_ids;

create or replace function pg_temp.as_user(p_id text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_id, 'role', 'authenticated')::text, true);
$$;

-- 1. Droits.
select ok(
  not has_function_privilege('anon', 'public.courier_my_cash()', 'EXECUTE')
  and not has_function_privilege('anon', 'public.courier_set_vehicle(text,text)', 'EXECUTE')
  and not has_function_privilege('authenticated', 'private.courier_zone_rank(text,jsonb)', 'EXECUTE')
  and not has_function_privilege('authenticated', 'private.norm_place(text)', 'EXECUTE'),
  'cash and vehicle functions need an account and zone helpers stay private'
);

-- 2. Zone : secteur, puis ville.
select is(private.courier_zone_rank('Ouagadougou, secteur 15', '{"city":"Ouagadougou","sector":"Secteur 15"}'), 2, 'same sector ranks first');
select is(private.courier_zone_rank('Ouagadougou, secteur 15', '{"city":"Ouagadougou","sector":"15"}'), 2, 'a sector written as a bare number still matches');
select is(private.courier_zone_rank('Ouagadougou, secteur 15', '{"city":"Ouagadougou","sector":"Secteur 4"}'), 1, 'same city ranks second');
select is(private.courier_zone_rank('Ouagadougou, secteur 15', '{"city":"Koudougou"}'), 0, 'another town is not in the zone');
select is(private.courier_zone_rank('', '{"city":"Ouagadougou"}'), 0, 'no zone, no preference');
select is(private.courier_zone_rank('Bobo-Dioulasso', '{"city":"Bobo Dioulasso"}'), 1, 'spaces and dashes do not matter');

-- 3. Une mission prête prévient d'abord les livreurs de la zone.
update public.order_groups set status = 'READY_FOR_PICKUP' where id = (select g_near from t_ids);
select ok(
  exists (select 1 from public.notifications n where n.user_id = '10000000-0000-4000-8000-000000000003'
          and n.type = 'courier_new_mission' and n.data->>'package_id' = (select p_near::text from t_ids))
  and not exists (select 1 from public.notifications n where n.user_id = '10000000-0000-4000-8000-000000000009'
          and n.type = 'courier_new_mission' and n.data->>'package_id' = (select p_near::text from t_ids)),
  'only the courier of the zone is alerted for a mission in his sector'
);
update public.order_groups set status = 'READY_FOR_PICKUP' where id = (select g_far from t_ids);
select ok(
  exists (select 1 from public.notifications n where n.user_id = '10000000-0000-4000-8000-000000000003'
          and n.type = 'courier_new_mission' and n.data->>'package_id' = (select p_far::text from t_ids))
  and exists (select 1 from public.notifications n where n.user_id = '10000000-0000-4000-8000-000000000009'
          and n.type = 'courier_new_mission' and n.data->>'package_id' = (select p_far::text from t_ids)),
  'when no courier works in the zone, every courier is alerted'
);

-- 4. Les missions de sa zone passent en premier.
select pg_temp.as_user('10000000-0000-4000-8000-000000000003');
select is(
  (select package_id from public.courier_available_packages() limit 1),
  (select p_near from t_ids),
  'the mission in the courier''s sector comes first'
);
select is(
  (select zone_rank from public.courier_available_packages() where package_id = (select p_far from t_ids)),
  0,
  'a mission elsewhere is still offered, after'
);

-- 5. Argent à remettre.
reset role;
insert into public.payments(order_id, provider, status, amount, metadata, updated_at)
select o_cash1, 'CASH_ON_DELIVERY', 'SUCCEEDED'::public.payment_status, 5000,
       jsonb_build_object('collected_by', '10000000-0000-4000-8000-000000000003'), now() - interval '30 hours' from t_ids;
insert into public.payments(order_id, provider, status, amount, metadata, updated_at)
select o_cash2, 'CASH_ON_DELIVERY', 'SUCCEEDED'::public.payment_status, 3000,
       jsonb_build_object('collected_by', '10000000-0000-4000-8000-000000000003', 'remitted_at', now()), now() from t_ids;
select pg_temp.as_user('10000000-0000-4000-8000-000000000003');
select is((public.courier_my_cash()->>'amount')::numeric, 5000::numeric, 'the courier sees the cash he still holds, not what he handed over');
select is((public.courier_my_cash()->>'overdue')::boolean, true, 'cash held for more than 24 hours is flagged');
select pg_temp.as_user('10000000-0000-4000-8000-000000000009');
select is((public.courier_my_cash()->>'amount')::numeric, 0::numeric, 'a courier never sees another courier''s cash');

-- 6. Véhicule.
select pg_temp.as_user('10000000-0000-4000-8000-000000000003');
select throws_ok(
  $$select public.courier_set_vehicle('AB', 'x')$$,
  'P0001', 'plate_invalid', 'a too short plate number is refused'
);
select throws_ok(
  $$select public.courier_set_vehicle('11 GN 2345', '10000000-0000-4000-8000-000000000003/vehicle-test.jpg')$$,
  'P0001', 'vehicle_photo_missing', 'the vehicle photo must really be uploaded'
);
select ok(
  position('vehicle_details_missing' in pg_get_functiondef('public.admin_review_courier(uuid,boolean,text)'::regprocedure)) > 0
  and position('kyc_missing' in pg_get_functiondef('public.admin_review_courier(uuid,boolean,text)'::regprocedure)) > 0
  and position('require_recent_code' in pg_get_functiondef('public.admin_review_courier(uuid,boolean,text)'::regprocedure)) > 0,
  'approving a courier still needs the ID document and the personal code, and now the vehicle'
);

select * from finish();
rollback;
