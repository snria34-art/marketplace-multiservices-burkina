-- Point relais confirmé par l'opérateur ; code de remise à 4 chiffres (25 déc. 2026).
begin;
select plan(39);

-- Client démo (…0001), vendeur démo (…0002), livreur démo (…0003), responsable du
-- point relais = restaurant démo (…0004), entreprise de livraison = transport démo
-- (…0006), équipe (…0009). Les déclencheurs des commandes sont coupés (montants,
-- fraude, écritures) sauf l'encaissement à la livraison, testé ici.
alter table public.orders disable trigger user;
alter table public.orders enable trigger trg_settle_cash_on_delivery;
alter table public.order_groups disable trigger user;
alter table public.order_packages disable trigger user;
alter table public.payments disable trigger user;

update public.profiles set status = 'ACTIVE'::public.account_status
where id in ('10000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002',
             '10000000-0000-4000-8000-000000000003', '10000000-0000-4000-8000-000000000004',
             '10000000-0000-4000-8000-000000000006', '10000000-0000-4000-8000-000000000009');
update public.admin_users set active = true where user_id = '10000000-0000-4000-8000-000000000009';
insert into public.courier_applications(user_id, vehicle_type, zone, phone, status, available)
values ('10000000-0000-4000-8000-000000000003', 'MOTO', 'Gounghin', '70000003', 'APPROVED', true)
on conflict (user_id) do update set status = 'APPROVED', available = true;

create or replace function pg_temp.as_user(p_id text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_id, 'role', 'authenticated')::text, true);
$$;
create or replace function pg_temp.code(p_type text, p_id uuid) returns text language sql as $$
  select code from private.handover_codes where source_type = p_type and source_id = p_id;
$$;
create or replace function pg_temp.wrong(p_type text, p_id uuid) returns text language sql as $$
  select lpad(((pg_temp.code(p_type, p_id)::integer + 1) % 10000)::text, 4, '0');
$$;

create temporary table t_ids on commit drop as
select gen_random_uuid() as order_id, gen_random_uuid() as group_id, gen_random_uuid() as pkg,
       gen_random_uuid() as asg, gen_random_uuid() as point, gen_random_uuid() as errand,
       gen_random_uuid() as company_order,
       (select sh.id from public.shops sh join public.sellers s on s.id = sh.seller_id
         where s.user_id = '10000000-0000-4000-8000-000000000002' limit 1) as shop_id;
create temporary table t_qr (qr text) on commit drop;

insert into public.pickup_points(id, name, address, city, active, operator_user_id)
select point, 'Boutique Relais Test', 'Près du marché', 'Ouagadougou', true,
       '10000000-0000-4000-8000-000000000004'::uuid from t_ids;
insert into public.orders(id, customer_id, status, subtotal, total)
select order_id, '10000000-0000-4000-8000-000000000001', 'PAID', 1000, 1000 from t_ids;
insert into public.order_groups(id, order_id, shop_id, status, subtotal)
select group_id, order_id, shop_id, 'PAID', 1000 from t_ids;
insert into public.order_packages(id, order_group_id, status, pickup_point_id)
select pkg, group_id, 'IN_TRANSIT'::public.delivery_status, point from t_ids;
insert into public.payments(order_id, provider, amount, currency, status)
select order_id, 'CASH_ON_DELIVERY', 1000, 'XOF', 'PROCESSING' from t_ids;
insert into public.delivery_assignments(id, package_id, courier_id, status, assigned_at)
select asg, pkg, '10000000-0000-4000-8000-000000000003'::uuid, 'IN_TRANSIT'::public.delivery_status, now() from t_ids;
insert into public.delivery_evidence(package_id, assignment_id, courier_id, evidence_type, media_type, storage_path)
select pkg, asg, '10000000-0000-4000-8000-000000000003'::uuid, 'DELIVERY', 'IMAGE', 'test/relais-' || pkg || '.jpg' from t_ids;

-- 1. Droits.
select ok(
  not has_function_privilege('anon', 'public.relay_confirm_received(uuid)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.relay_refuse_package(uuid,text)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.my_handover_code(text,uuid)', 'EXECUTE')
  and has_function_privilege('authenticated', 'public.relay_confirm_received(uuid)', 'EXECUTE')
  and has_function_privilege('authenticated', 'public.my_relay_point()', 'EXECUTE')
  and not has_function_privilege('authenticated', 'private.check_handover_code(text,uuid,text)', 'EXECUTE')
  and not has_table_privilege('authenticated', 'private.handover_codes', 'SELECT'),
  'relay and hand-over tools need an account; codes stay private');

-- 2. Le livreur dépose au relais : pas encore de gain, mission pas close.
select pg_temp.as_user('10000000-0000-4000-8000-000000000003');
select lives_ok($$select public.courier_drop_at_relay((select pkg from t_ids))$$, 'the courier drops the package');
select is((select status::text from public.delivery_assignments where id = (select asg from t_ids)), 'IN_TRANSIT',
  'the mission is not closed before the relay confirms');
select ok(not exists (select 1 from public.courier_earnings where delivery_assignment_id = (select asg from t_ids)),
  'the courier is not paid before the relay confirms');
select ok((select relay_dropped_at is not null and relay_received_at is null from public.order_packages
            where id = (select pkg from t_ids)), 'the package waits for the relay');
select ok(exists (select 1 from public.notifications where user_id = '10000000-0000-4000-8000-000000000004'
                    and type = 'relay_drop_to_confirm'), 'the relay is asked to confirm');
select ok(not exists (select 1 from public.notifications where user_id = '10000000-0000-4000-8000-000000000001'
                        and type = 'relay_ready' and data->>'package_id' = (select pkg::text from t_ids)),
  'the customer is not told yet');
select ok(not exists (select 1 from public.get_courier_assignments() where package_id = (select pkg from t_ids)),
  'the dropped package leaves the courier''s missions');
select is(public.courier_cash_to_collect(array[(select pkg from t_ids)]), '{}'::jsonb,
  'the courier is not shown cash for a relay package');
select throws_ok($$select public.courier_drop_at_relay((select pkg from t_ids))$$, 'P0001', 'relay_drop_not_allowed',
  'the package cannot be dropped twice');

-- 3. Seul l'opérateur du relais choisi confirme.
select throws_ok($$select public.relay_confirm_received((select pkg from t_ids))$$, 'P0001', 'relay_confirm_not_allowed',
  'the courier cannot confirm for the relay');
select pg_temp.as_user('10000000-0000-4000-8000-000000000009');
select throws_ok($$select public.relay_confirm_received((select pkg from t_ids))$$, 'P0001', 'relay_confirm_not_allowed',
  'another account cannot confirm');
select pg_temp.as_user('10000000-0000-4000-8000-000000000004');
select ok(public.my_relay_point()->>'id' = (select point::text from t_ids), 'the operator is recognised');
select ok(exists (select 1 from jsonb_array_elements(public.my_relay_packages()->'packages') p
                   where p->>'id' = (select pkg::text from t_ids) and p->>'dropped_at' is not null
                     and (p->>'cash_to_collect')::numeric = 1000),
  'the operator sees the package to confirm and the cash to collect');

-- 4. Le relais refuse : la mission revient au livreur, l'équipe est prévenue.
select lives_ok($$select public.relay_refuse_package((select pkg from t_ids), 'Carton abîmé')$$, 'the relay refuses');
select ok((select relay_dropped_at is null from public.order_packages where id = (select pkg from t_ids))
          and (select status::text from public.delivery_assignments where id = (select asg from t_ids)) = 'IN_TRANSIT',
  'the mission goes back to the courier');
select ok(exists (select 1 from public.notifications where user_id = '10000000-0000-4000-8000-000000000003' and type = 'relay_refused')
          and exists (select 1 from public.notifications where user_id = '10000000-0000-4000-8000-000000000009' and type = 'admin_relay_refused'),
  'the courier and the team are told');
select pg_temp.as_user('10000000-0000-4000-8000-000000000003');
select ok(exists (select 1 from public.get_courier_assignments() where package_id = (select pkg from t_ids)),
  'the courier sees the mission again');

-- 5. Nouveau dépôt, puis confirmation : gain du livreur, client prévenu.
select lives_ok($$select public.courier_drop_at_relay((select pkg from t_ids))$$, 'the courier drops it again');
select pg_temp.as_user('10000000-0000-4000-8000-000000000004');
select lives_ok($$select public.relay_confirm_received((select pkg from t_ids))$$, 'the relay operator confirms');
select is((select status::text from public.delivery_assignments where id = (select asg from t_ids)), 'DELIVERED',
  'the courier mission is closed');
select ok(exists (select 1 from public.courier_earnings where delivery_assignment_id = (select asg from t_ids)),
  'the courier is paid once the relay confirms');
select ok(exists (select 1 from public.notifications where user_id = '10000000-0000-4000-8000-000000000001'
                    and type = 'relay_ready' and data->>'package_id' = (select pkg::text from t_ids)),
  'the customer is told the package is ready');

-- 6. Remise au client au relais : l'encaisseur est l'opérateur.
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
insert into t_qr select e->>'qr' from jsonb_array_elements(public.my_delivery_qr((select order_id from t_ids))->'packages') e;
select pg_temp.as_user('10000000-0000-4000-8000-000000000004');
select is(public.relay_hand_over((select pkg from t_ids), (select qr from t_qr limit 1)), true,
  'the relay hands the package over with the customer QR code');
reset role;
update public.orders set status = 'DELIVERED' where id = (select order_id from t_ids) and status::text <> 'DELIVERED';
select is((select metadata->>'collected_by' from public.payments where order_id = (select order_id from t_ids)),
  '10000000-0000-4000-8000-000000000004', 'the relay operator is noted as the one who collected the cash');
select is((select metadata->>'collected_at_relay' from public.payments where order_id = (select order_id from t_ids)),
  (select point::text from t_ids), 'the relay is noted on the payment');

-- 7. Course au marché : le code du client est exigé.
insert into public.market_errands(id, customer_id, agent_user_id, market, market_date, items, budget, agent_fee,
  delivery_address, customer_phone, status, spent_amount, courier_user_id, courier_status, delivery_fee)
select errand, '10000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000005', 'Rood Woko',
       current_date, '[{"name":"Tomates","quantity":"1 kg"}]'::jsonb, 3000, 500, '{"label":"Gounghin"}'::jsonb,
       '70000001', 'PICKED_UP', 3000, '10000000-0000-4000-8000-000000000003', 'ACCEPTED', 1000
  from t_ids;
select ok(pg_temp.code('MARKET_ERRAND', (select errand from t_ids)) ~ '^[0-9]{4}$', 'a 4-digit code is created');
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select is(public.my_handover_code('MARKET_ERRAND', (select errand from t_ids)),
  pg_temp.code('MARKET_ERRAND', (select errand from t_ids)), 'the customer sees the code');
select pg_temp.as_user('10000000-0000-4000-8000-000000000002');
select is(public.my_handover_code('MARKET_ERRAND', (select errand from t_ids)), null, 'nobody else sees it');
select pg_temp.as_user('10000000-0000-4000-8000-000000000003');
select is(public.courier_market_update((select errand from t_ids), 'DELIVERED',
  pg_temp.wrong('MARKET_ERRAND', (select errand from t_ids))), false, 'a wrong code is refused');
select is((select status from public.market_errands where id = (select errand from t_ids)), 'PICKED_UP',
  'the errand is not delivered with a wrong code');
select is(public.courier_market_update((select errand from t_ids), 'DELIVERED', null), false,
  'no code, no delivery');
select is(public.courier_market_update((select errand from t_ids), 'DELIVERED',
  pg_temp.code('MARKET_ERRAND', (select errand from t_ids))), true, 'the right code is accepted');
select is((select status from public.market_errands where id = (select errand from t_ids)), 'DELIVERED',
  'the errand is delivered');

-- 8. Course d'entreprise : code exigé, 5 essais faux = blocage 30 minutes.
reset role;
insert into public.delivery_companies(owner_id, name, phone, city, status)
values ('10000000-0000-4000-8000-000000000006', 'Rapide Test', '70000006', 'Ouagadougou', 'APPROVED')
on conflict (owner_id) do update set status = 'APPROVED';
insert into public.company_delivery_orders(id, company_id, created_by, tracking_code, recipient_name,
  pickup_address, delivery_address, status, courier_id)
select company_order, (select id from public.delivery_companies where owner_id = '10000000-0000-4000-8000-000000000006'),
       '10000000-0000-4000-8000-000000000006', 'TST-REMISE-' || left(company_order::text, 8), 'Awa',
       '{"label":"Zogona"}'::jsonb, '{"label":"Tampouy"}'::jsonb, 'PICKED_UP', '10000000-0000-4000-8000-000000000003'
  from t_ids;
select pg_temp.as_user('10000000-0000-4000-8000-000000000006');
select is(public.my_handover_code('COMPANY_ORDER', (select company_order from t_ids)),
  pg_temp.code('COMPANY_ORDER', (select company_order from t_ids)), 'the company sees the code for its recipient');
select pg_temp.as_user('10000000-0000-4000-8000-000000000003');
select is(public.courier_company_order_step((select company_order from t_ids), 'deliver',
  pg_temp.wrong('COMPANY_ORDER', (select company_order from t_ids))), null, 'a wrong code is refused');
select public.courier_company_order_step((select company_order from t_ids), 'deliver',
  pg_temp.wrong('COMPANY_ORDER', (select company_order from t_ids))) from generate_series(1, 4);
select throws_ok(format($$select public.courier_company_order_step(%L, 'deliver', %L)$$,
  (select company_order from t_ids), pg_temp.code('COMPANY_ORDER', (select company_order from t_ids))),
  'P0001', 'code_attempts_locked', 'after 5 wrong codes even the right code waits 30 minutes');
select ok(exists (select 1 from public.notifications where user_id = '10000000-0000-4000-8000-000000000009'
                    and type = 'admin_handover_code_locked'), 'the team is told about the lock');
reset role;
update private.handover_codes set locked_until = now() - interval '1 second'
 where source_type = 'COMPANY_ORDER' and source_id = (select company_order from t_ids);
select pg_temp.as_user('10000000-0000-4000-8000-000000000003');
select is(public.courier_company_order_step((select company_order from t_ids), 'deliver',
  pg_temp.code('COMPANY_ORDER', (select company_order from t_ids))), 'DELIVERED', 'the right code delivers');

reset role;
select * from finish();
rollback;
