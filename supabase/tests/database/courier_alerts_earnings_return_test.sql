begin;
select plan(26);

-- Livreur démo (…0003). L'admin démo (…0009) joue aussi un second livreur, puis
-- la propriétaire. Commande du client démo (…0001) dans la boutique du vendeur
-- démo (…0002) : 1 000 FCFA de frais de livraison pour 3 colis. Les déclencheurs
-- des commandes sont coupés le temps du test (montants, fraude, notifications).
alter table public.orders disable trigger user;
alter table public.order_groups disable trigger user;
alter table public.order_packages disable trigger user;

update public.profiles set status = 'ACTIVE'::public.account_status
where id in ('10000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002',
             '10000000-0000-4000-8000-000000000003', '10000000-0000-4000-8000-000000000009');
insert into public.user_roles(user_id, role)
values ('10000000-0000-4000-8000-000000000009', 'COURIER')
on conflict do nothing;

create temporary table t_ids on commit drop as
select gen_random_uuid() as order_id, gen_random_uuid() as group_id,
       gen_random_uuid() as pkg1, gen_random_uuid() as pkg2, gen_random_uuid() as pkg3,
       gen_random_uuid() as as1, gen_random_uuid() as as2, gen_random_uuid() as as3,
       (select sh.id from public.shops sh join public.sellers s on s.id = sh.seller_id
         where s.user_id = '10000000-0000-4000-8000-000000000002' limit 1) as shop_id;
grant select on t_ids to authenticated;

insert into public.orders(id, customer_id, status, subtotal, total, delivery_fee)
select order_id, '10000000-0000-4000-8000-000000000001', 'PAID', 1000, 2000, 1000 from t_ids;
insert into public.order_groups(id, order_id, shop_id, status, subtotal)
select group_id, order_id, shop_id, 'READY_FOR_PICKUP', 1000 from t_ids;
insert into public.order_packages(id, order_group_id, status)
select pkg1, group_id, 'READY_FOR_PICKUP'::public.delivery_status from t_ids
union all select pkg2, group_id, 'IN_TRANSIT' from t_ids
union all select pkg3, group_id, 'IN_TRANSIT' from t_ids;
insert into public.delivery_assignments(id, package_id, courier_id, status, assigned_at, accepted_at)
select as1, pkg1, '10000000-0000-4000-8000-000000000003'::uuid, 'ACCEPTED'::public.delivery_status, now(), now() from t_ids
union all select as2, pkg2, '10000000-0000-4000-8000-000000000003', 'IN_TRANSIT', now(), now() from t_ids
union all select as3, pkg3, '10000000-0000-4000-8000-000000000003', 'IN_TRANSIT', now(), now() from t_ids;

create or replace function pg_temp.as_user(p_id text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_id, 'role', 'authenticated')::text, true);
$$;

-- 1. Droits.
select ok(
  not has_function_privilege('anon', 'public.courier_my_earnings()', 'EXECUTE')
  and not has_function_privilege('anon', 'public.courier_release_assignment(uuid,text)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.courier_return_to_shop(uuid)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.my_push_status()', 'EXECUTE')
  and not has_function_privilege('anon', 'public.admin_courier_earnings()', 'EXECUTE')
  and not has_function_privilege('anon', 'public.admin_mark_courier_earnings_paid(uuid)', 'EXECUTE')
  and not has_function_privilege('authenticated', 'private.record_courier_earning()', 'EXECUTE')
  and not has_function_privilege('authenticated', 'private.package_return_ordered(uuid)', 'EXECUTE'),
  'courier functions need an account and helpers stay private'
);
select ok(
  has_function_privilege('authenticated', 'private.attach_delivery_evidence(uuid,text,text,text,numeric,boolean,boolean)', 'EXECUTE'),
  'the evidence upload keeps working through its public wrapper'
);

-- 2. Alertes : un téléphone libéré par un compte déconnecté passe au compte connecté.
select pg_temp.as_user('10000000-0000-4000-8000-000000000003');
select lives_ok(
  $$select public.register_notification_device('ANDROID', 'test-token-courier-phone')$$,
  'the courier registers the phone for alerts'
);
select is((public.my_push_status()->>'active_devices')::integer, 1, 'the courier sees one phone receiving alerts');
select public.deactivate_notification_device('test-token-courier-phone');
select is((public.my_push_status()->>'active_devices')::integer, 0, 'after sign-out no phone receives the alerts');

select pg_temp.as_user('10000000-0000-4000-8000-000000000009');
select lives_ok(
  $$select public.register_notification_device('ANDROID', 'test-token-courier-phone')$$,
  'another account signing in on the same phone takes over its alerts'
);
select is(
  (select user_id::text from public.notification_devices where push_token = 'test-token-courier-phone' and active),
  '10000000-0000-4000-8000-000000000009',
  'the phone now belongs to the account signed in on it'
);
select pg_temp.as_user('10000000-0000-4000-8000-000000000003');
select throws_ok(
  $$select public.register_notification_device('ANDROID', 'test-token-courier-phone')$$,
  '42501', 'device_already_registered',
  'a phone still active for another account is not taken'
);

-- 3. Rendre une mission avant le retrait.
select pg_temp.as_user('10000000-0000-4000-8000-000000000009');
select throws_ok(
  $$select public.courier_release_assignment((select as1 from t_ids), null)$$,
  'P0001', 'assignment_not_releasable',
  'a courier cannot give back someone else''s mission'
);
select pg_temp.as_user('10000000-0000-4000-8000-000000000003');
select throws_ok(
  $$select public.courier_release_assignment((select as2 from t_ids), null)$$,
  'P0001', 'assignment_not_releasable',
  'a mission cannot be given back once the package is picked up'
);
select is(
  public.courier_release_assignment((select as1 from t_ids), 'Moto en panne'),
  (select pkg1 from t_ids),
  'the courier gives back an accepted mission before pickup'
);
reset role;
select is(
  (select status::text from public.delivery_assignments where id = (select as1 from t_ids)),
  'CANCELLED',
  'the given-back mission is cancelled'
);
select ok(
  exists (select 1 from public.notifications n
          where n.user_id = '10000000-0000-4000-8000-000000000009' and n.type = 'courier_new_mission'
            and n.data->>'package_id' = (select pkg1::text from t_ids))
  and not exists (select 1 from public.notifications n
          where n.user_id = '10000000-0000-4000-8000-000000000003' and n.type = 'courier_new_mission'
            and n.data->>'package_id' = (select pkg1::text from t_ids)),
  'the other couriers are told the mission is available again'
);

-- 4. Une mission confiée par l'équipe prévient le livreur.
select pg_temp.as_user('10000000-0000-4000-8000-000000000009');
select lives_ok(
  $$select public.admin_dispatch_package((select pkg1 from t_ids), '10000000-0000-4000-8000-000000000003')$$,
  'the team assigns the mission again'
);
reset role;
select ok(
  exists (select 1 from public.notifications n
          where n.user_id = '10000000-0000-4000-8000-000000000003' and n.type = 'courier_mission_assigned'
            and n.data->>'package_id' = (select pkg1::text from t_ids)),
  'the courier is alerted when the team gives a mission'
);

-- 5. Gains : chaque livraison terminée enregistre sa part des frais de livraison.
select public.sync_after_package_delivery((select pkg2 from t_ids));
select is(
  (select amount from public.courier_earnings where delivery_assignment_id = (select as2 from t_ids)),
  333::numeric,
  'a finished delivery records its share of the delivery fee (1 000 FCFA for 3 packages)'
);
update public.delivery_assignments set status = 'IN_TRANSIT' where id = (select as2 from t_ids);
update public.delivery_assignments set status = 'DELIVERED' where id = (select as2 from t_ids);
select is(
  (select count(*)::integer from public.courier_earnings where delivery_assignment_id = (select as2 from t_ids)),
  1,
  'a delivery is never counted twice'
);
select pg_temp.as_user('10000000-0000-4000-8000-000000000003');
select is((public.courier_my_earnings()->>'pending_amount')::numeric, 333::numeric, 'the courier sees what he is owed');
select is((public.courier_my_earnings()->>'today_count')::integer, 1, 'the courier sees today''s deliveries');
select pg_temp.as_user('10000000-0000-4000-8000-000000000009');
select is((public.courier_my_earnings()->>'pending_amount')::numeric, 0::numeric, 'a courier never sees another courier''s earnings');
select throws_ok(
  $$select public.admin_courier_earnings()$$,
  '42501', 'admin_required',
  'only the owner sees what is owed to couriers'
);

-- La propriétaire note le paiement : le livreur est prévenu.
reset role;
insert into public.admin_roles(name, description)
select 'Propriétaire', 'Test' where not exists (select 1 from public.admin_roles where name = 'Propriétaire');
update public.admin_users set admin_role_id = (select id from public.admin_roles where name = 'Propriétaire' limit 1)
where user_id = '10000000-0000-4000-8000-000000000009';
insert into private.code_elevations(user_id, expires_at)
values ('10000000-0000-4000-8000-000000000009', now() + interval '5 minutes')
on conflict (user_id) do update set expires_at = excluded.expires_at;
select pg_temp.as_user('10000000-0000-4000-8000-000000000009');
select is(public.admin_mark_courier_earnings_paid('10000000-0000-4000-8000-000000000003'), 1, 'the owner marks the courier as paid');
select pg_temp.as_user('10000000-0000-4000-8000-000000000003');
select ok(
  (public.courier_my_earnings()->>'pending_amount')::numeric = 0
  and (public.courier_my_earnings()->>'paid_amount')::numeric = 333,
  'the courier sees the earnings as paid'
);

-- 6. Retour à la boutique après une livraison ratée.
select public.courier_report_delivery_issue((select pkg3 from t_ids), 'CUSTOMER_ABSENT', null);
select throws_ok(
  $$select public.courier_return_to_shop((select pkg3 from t_ids))$$,
  'P0001', 'return_not_ordered',
  'the courier waits for the team before bringing the package back'
);
select pg_temp.as_user('10000000-0000-4000-8000-000000000009');
select public.admin_resolve_delivery_incident(
  (select id from public.delivery_incidents where package_id = (select pkg3 from t_ids) limit 1),
  'RETURN_TO_SHOP', null);
select pg_temp.as_user('10000000-0000-4000-8000-000000000003');
select is(
  (select issue_resolution from public.get_courier_assignments() where package_id = (select pkg3 from t_ids)),
  'RETURN_TO_SHOP',
  'the courier sees the team''s decision on the mission'
);
reset role;
insert into public.delivery_evidence(package_id, assignment_id, courier_id, evidence_type, media_type, storage_path)
select pkg3, as3, '10000000-0000-4000-8000-000000000003'::uuid, 'RETURN', 'IMAGE', 'test/return-' || pkg3 || '.jpg' from t_ids;
select pg_temp.as_user('10000000-0000-4000-8000-000000000003');
select public.courier_return_to_shop((select pkg3 from t_ids));
reset role;
select ok(
  (select status::text from public.order_packages where id = (select pkg3 from t_ids)) = 'RETURNED'
  and (select status::text from public.delivery_assignments where id = (select as3 from t_ids)) = 'RETURNED'
  and exists (select 1 from public.notifications n where n.user_id = '10000000-0000-4000-8000-000000000003'
              and n.type = 'courier_issue_update')
  and exists (select 1 from public.notifications n where n.user_id = '10000000-0000-4000-8000-000000000002'
              and n.type = 'package_returned' and n.data->>'package_id' = (select pkg3::text from t_ids)),
  'the return ends the mission and tells the courier and the shop'
);

select * from finish();
rollback;
