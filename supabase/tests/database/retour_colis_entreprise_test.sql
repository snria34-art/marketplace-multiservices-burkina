-- Course d'entreprise « Livraison impossible » : le colis revient avant l'annulation (26 déc. 2026).
begin;
select plan(8);

update public.profiles set status = 'ACTIVE'::public.account_status
where id in ('10000000-0000-4000-8000-000000000003', '10000000-0000-4000-8000-000000000006');

create or replace function pg_temp.as_user(p_id text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_id, 'role', 'authenticated')::text, true);
$$;

insert into public.delivery_companies(owner_id, name, phone, city, status)
values ('10000000-0000-4000-8000-000000000006', 'Rapide Test', '70000006', 'Ouagadougou', 'APPROVED')
on conflict (owner_id) do update set status = 'APPROVED';
insert into public.delivery_company_couriers(company_id, courier_id, status)
select id, '10000000-0000-4000-8000-000000000003', 'ACTIVE' from public.delivery_companies
 where owner_id = '10000000-0000-4000-8000-000000000006'
on conflict (company_id, courier_id) do update set status = 'ACTIVE';

create temp table t_ids as select gen_random_uuid() as o1, gen_random_uuid() as o2;
insert into public.company_delivery_orders(id, company_id, created_by, tracking_code, recipient_name,
  pickup_address, delivery_address, status, courier_id)
select v.id, (select id from public.delivery_companies where owner_id = '10000000-0000-4000-8000-000000000006'),
       '10000000-0000-4000-8000-000000000006', 'TST-RETOUR-' || left(v.id::text, 8), 'Awa',
       '{"label":"Zogona"}'::jsonb, '{"label":"Tampouy"}'::jsonb, 'PICKED_UP', '10000000-0000-4000-8000-000000000003'
  from t_ids, lateral (values (o1), (o2)) v(id);

-- 1. L'entreprise déclare la livraison impossible : retour en cours, pas annulée.
select pg_temp.as_user('10000000-0000-4000-8000-000000000006');
select public.company_cancel_order((select o1 from t_ids));
select is((select status from public.company_delivery_orders where id = (select o1 from t_ids)), 'RETURNING',
  'a picked-up order becomes a return, not cancelled');
select is((select count(*)::int from public.company_couriers() where courier_id = '10000000-0000-4000-8000-000000000003'
             and active_orders >= 2), 1, 'the return still counts as active for the courier');
select throws_ok($$select public.company_remove_courier('10000000-0000-4000-8000-000000000003')$$,
  'P0001', 'courier_has_active_orders', 'a courier carrying a return cannot be removed');

-- 2. Le livreur la voit encore et confirme le retour.
select pg_temp.as_user('10000000-0000-4000-8000-000000000003');
select ok(exists (select 1 from public.courier_company_orders() where id = (select o1 from t_ids) and status = 'RETURNING'),
  'the courier still sees the order until the parcel is back');
select throws_ok(format($$select public.courier_company_order_step(%L, 'deliver', null)$$, (select o1 from t_ids)),
  'P0001', 'invalid_step', 'a return cannot be marked delivered');
select is(public.courier_company_order_step((select o1 from t_ids), 'return',
    (select code from private.handover_codes where source_type = 'COMPANY_ORDER'
       and source_id = (select o1 from t_ids))), 'CANCELLED',
  'the courier confirms the parcel was brought back with the company code');

-- 3. L'entreprise peut aussi confirmer elle-même le retour.
select pg_temp.as_user('10000000-0000-4000-8000-000000000006');
select public.company_cancel_order((select o2 from t_ids));
select public.company_cancel_order((select o2 from t_ids));
select is((select status from public.company_delivery_orders where id = (select o2 from t_ids)), 'CANCELLED',
  'the company can close a return once it has the parcel');
select throws_ok(format($$select public.company_cancel_order(%L)$$, (select o2 from t_ids)),
  'P0001', 'order_not_cancellable', 'a closed order cannot be cancelled again');

reset role;
select * from finish();
rollback;
