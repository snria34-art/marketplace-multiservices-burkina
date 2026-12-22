begin;
select plan(16);

-- Livreur démo (…0003), vendeur démo (…0002) propriétaire de la boutique démo,
-- client démo (…0001). Les déclencheurs des commandes sont coupés le temps du test.
alter table public.orders disable trigger user;
alter table public.order_groups disable trigger user;
alter table public.order_packages disable trigger user;

update public.profiles set status = 'ACTIVE'::public.account_status
where id in ('10000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002',
             '10000000-0000-4000-8000-000000000003');
insert into public.courier_applications(user_id, vehicle_type, zone, phone, status, available)
values ('10000000-0000-4000-8000-000000000003', 'VELO', 'Ouagadougou', '70000003', 'APPROVED', true)
on conflict (user_id) do update set status = 'APPROVED', zone = excluded.zone, phone = excluded.phone;

create temporary table t_ids on commit drop as
select gen_random_uuid() as order_id, gen_random_uuid() as group_id,
       gen_random_uuid() as pkg1, gen_random_uuid() as pkg2, gen_random_uuid() as pkg3,
       gen_random_uuid() as as1, gen_random_uuid() as as2, gen_random_uuid() as as3,
       (select sh.id from public.shops sh join public.sellers s on s.id = sh.seller_id
         where s.user_id = '10000000-0000-4000-8000-000000000002' limit 1) as shop_id;
grant select on t_ids to authenticated;

insert into public.orders(id, customer_id, status, subtotal, total, delivery_fee)
select order_id, '10000000-0000-4000-8000-000000000001'::uuid, 'PAID'::public.order_status, 1000, 2500, 1500 from t_ids;
insert into public.order_groups(id, order_id, shop_id, status, subtotal)
select group_id, order_id, shop_id, 'READY_FOR_PICKUP'::public.order_status, 1000 from t_ids;
insert into public.order_packages(id, order_group_id, status)
select pkg1, group_id, 'RETURNED'::public.delivery_status from t_ids;
insert into public.order_packages(id, order_group_id, status)
select pkg2, group_id, 'READY_FOR_PICKUP'::public.delivery_status from t_ids;
insert into public.order_packages(id, order_group_id, status)
select pkg3, group_id, 'READY_FOR_PICKUP'::public.delivery_status from t_ids;
insert into public.delivery_assignments(id, package_id, courier_id, status, assigned_at, completed_at)
select as1, pkg1, '10000000-0000-4000-8000-000000000003'::uuid, 'RETURNED'::public.delivery_status, now(), now() from t_ids;
insert into public.delivery_assignments(id, package_id, courier_id, status, assigned_at)
select as2, pkg2, '10000000-0000-4000-8000-000000000003'::uuid, 'ACCEPTED'::public.delivery_status, now() from t_ids;
insert into public.delivery_assignments(id, package_id, courier_id, status, assigned_at)
select as3, pkg3, '10000000-0000-4000-8000-000000000003'::uuid, 'ACCEPTED'::public.delivery_status, now() from t_ids;

create or replace function pg_temp.as_user(p_id text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_id, 'role', 'authenticated')::text, true);
$$;

-- 1. Droits.
select ok(
  not has_function_privilege('anon', 'public.courier_my_profile()', 'EXECUTE')
  and not has_function_privilege('anon', 'public.courier_set_payout(text,text)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.courier_update_contact(text,text)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.seller_confirm_package_returned(uuid)', 'EXECUTE')
  and not has_function_privilege('authenticated', 'private.package_courier_gain(uuid)', 'EXECUTE')
  and not has_function_privilege('authenticated', 'private.current_seller_for_packages()', 'EXECUTE'),
  'profile, payout and return functions need an account and helpers stay private'
);

-- 2. Prix de la course : frais de livraison partagés entre les colis.
select is(private.package_courier_gain((select pkg2 from t_ids)), 500::numeric,
          'the courier gain is the delivery fee shared between the order''s packages');
select pg_temp.as_user('10000000-0000-4000-8000-000000000003');
select is(
  (select courier_gain from public.get_courier_assignments() where package_id = (select pkg2 from t_ids)),
  500::numeric,
  'the courier sees the gain on his mission'
);

-- 3. Mobile Money.
select throws_ok($$select public.courier_set_payout('BANQUE', '70000003')$$,
  'P0001', 'payout_provider_invalid', 'only the listed Mobile Money services are accepted');
select lives_ok($$select public.courier_set_payout('orange_money', '+226 70 00 00 03')$$,
  'the courier saves his Mobile Money number');
select is(public.courier_my_profile()->>'payout_phone', '+22670000003', 'the number is kept without spaces');

-- 4. Zone et téléphone.
select throws_ok($$select public.courier_update_contact('x', '70000003')$$,
  'P0001', 'zone_required', 'a zone is required');
select lives_ok($$select public.courier_update_contact('Ouagadougou, secteur 30', '76000003')$$,
  'an approved courier changes his zone and phone');
select ok(
  public.courier_my_profile()->>'zone' = 'Ouagadougou, secteur 30'
  and public.courier_my_profile()->>'status' = 'APPROVED',
  'the change keeps the account approved'
);

-- 5. La boutique confirme le colis rapporté.
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select throws_ok($$select public.seller_confirm_package_returned((select pkg1 from t_ids))$$,
  'P0001', 'seller_required', 'a customer cannot confirm a return');
select pg_temp.as_user('10000000-0000-4000-8000-000000000002');
select is((select count(*)::integer from public.seller_returned_packages() where package_id = (select pkg1 from t_ids)), 1,
  'the shop sees the package brought back');
select lives_ok($$select public.seller_confirm_package_returned((select pkg1 from t_ids))$$,
  'the shop confirms it got the package back');
select throws_ok($$select public.seller_confirm_package_returned((select pkg1 from t_ids))$$,
  'P0001', 'return_not_pending', 'a return is confirmed only once');
reset role;
select ok(
  (select return_received_at is not null from public.order_packages where id = (select pkg1 from t_ids))
  and exists (select 1 from public.notifications n where n.user_id = '10000000-0000-4000-8000-000000000003'
              and n.type = 'courier_return_received'),
  'the return is recorded and the courier is told'
);

-- 6. Mission annulée par quelqu'un d'autre : le livreur est prévenu.
select set_config('request.jwt.claims', '', true);
update public.delivery_assignments set status = 'CANCELLED' where id = (select as2 from t_ids);
select ok(
  exists (select 1 from public.notifications n where n.user_id = '10000000-0000-4000-8000-000000000003'
          and n.type = 'courier_mission_cancelled' and n.data->>'package_id' = (select pkg2::text from t_ids)),
  'the courier is told when his mission is cancelled'
);
select pg_temp.as_user('10000000-0000-4000-8000-000000000003');
select public.courier_release_assignment((select as3 from t_ids), null);
reset role;
select ok(
  not exists (select 1 from public.notifications n where n.user_id = '10000000-0000-4000-8000-000000000003'
              and n.type = 'courier_mission_cancelled' and n.data->>'package_id' = (select pkg3::text from t_ids)),
  'no cancel alert when the courier gives the mission back himself'
);

select * from finish();
rollback;
