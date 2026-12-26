-- Retraits vendeurs notés par l'équipe ; heure de livraison souhaitée vue par
-- le livreur (26 déc. 2026).
-- Comptes démo (seed.test.sql) : 0001 client, 0002 vendeur (Boutique Démo),
-- 0003 livreur, 0009 administrateur (propriétaire ici).
begin;
select plan(27);

alter table public.orders disable trigger user;
alter table public.order_groups disable trigger user;
alter table public.order_packages disable trigger user;

update public.profiles set status = 'ACTIVE'::public.account_status
where id in ('10000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002',
             '10000000-0000-4000-8000-000000000003', '10000000-0000-4000-8000-000000000009');
insert into public.admin_roles(name)
select 'Propriétaire'
where not exists (select 1 from public.admin_roles where name = 'Propriétaire');
insert into public.admin_users(user_id, admin_role_id, active)
select '10000000-0000-4000-8000-000000000009', id, true from public.admin_roles where name = 'Propriétaire'
on conflict (user_id) do update set admin_role_id = excluded.admin_role_id, active = true;
insert into public.courier_applications(user_id, vehicle_type, zone, phone, status, available)
values ('10000000-0000-4000-8000-000000000003', 'MOTO', 'Gounghin', '70000003', 'APPROVED', true)
on conflict (user_id) do update set status = 'APPROVED', available = true;
update public.sellers set business_phone = '70000002'
where user_id = '10000000-0000-4000-8000-000000000002';

create or replace function pg_temp.as_user(p_id text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_id, 'role', 'authenticated')::text, true);
$$;
create or replace function pg_temp.as_system() returns void language sql as $$
  select set_config('request.jwt.claims', '', true);
$$;

create temporary table t_ids on commit drop as
select gen_random_uuid() as p_old, gen_random_uuid() as p_new,
       gen_random_uuid() as order_id, gen_random_uuid() as group_id, gen_random_uuid() as pkg,
       gen_random_uuid() as asg,
       gen_random_uuid() as order2, gen_random_uuid() as group2, gen_random_uuid() as pkg2,
       (select id from public.sellers where user_id = '10000000-0000-4000-8000-000000000002') as seller_id,
       (select sh.id from public.shops sh join public.sellers s on s.id = sh.seller_id
         where s.user_id = '10000000-0000-4000-8000-000000000002' limit 1) as shop_id,
       date_trunc('minute', now() + interval '1 day') as wished_at;

select pg_temp.as_system();
insert into public.seller_payouts(id, seller_id, amount, currency, provider, status, requested_at)
select p_old, seller_id, 3000, 'XOF', 'WAVE', 'PENDING', now() - interval '2 hours' from t_ids;
insert into public.seller_payouts(id, seller_id, amount, currency, provider, status, requested_at)
select p_new, seller_id, 5000, 'XOF', 'ORANGE_MONEY', 'PENDING', now() from t_ids;

-- 1. Droits.
select ok(
  not has_function_privilege('anon', 'public.admin_list_seller_payouts(text)', 'EXECUTE')
  and has_function_privilege('authenticated', 'public.admin_list_seller_payouts(text)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.admin_mark_seller_payout_paid(uuid,text)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.admin_mark_seller_payout_failed(uuid,text)', 'EXECUTE')
  and has_function_privilege('authenticated', 'public.admin_mark_seller_payout_paid(uuid,text)', 'EXECUTE'),
  'payout tools need an account');
select ok(
  not has_function_privilege('anon', 'public.get_courier_assignments()', 'EXECUTE')
  and has_function_privilege('authenticated', 'public.get_courier_assignments()', 'EXECUTE')
  and not has_function_privilege('anon', 'public.courier_available_packages()', 'EXECUTE')
  and has_function_privilege('authenticated', 'public.courier_available_packages()', 'EXECUTE'),
  'courier mission lists keep their rights');
select has_column('public', 'seller_payouts', 'failure_reason', 'a failed payout keeps its reason');

-- 2. Seule l'équipe propriétaire voit la liste.
select pg_temp.as_user('10000000-0000-4000-8000-000000000002');
select throws_ok($$select * from public.admin_list_seller_payouts(null)$$, '42501', 'admin_access_required',
  'a seller cannot list every payout');
select throws_ok($$select public.admin_mark_seller_payout_paid((select p_new from t_ids), 'OM-1')$$,
  '42501', 'admin_access_required', 'a seller cannot mark a payout paid');

select pg_temp.as_user('10000000-0000-4000-8000-000000000009');
select is((select count(*)::int from public.admin_list_seller_payouts('PENDING')
            where payout_id in ((select p_old from t_ids), (select p_new from t_ids))), 2,
  'the team sees both pending payouts');
select ok((select l.ordinality from public.admin_list_seller_payouts('PENDING') with ordinality as l
            where l.payout_id = (select p_old from t_ids))
          < (select l.ordinality from public.admin_list_seller_payouts('PENDING') with ordinality as l
            where l.payout_id = (select p_new from t_ids)),
  'the oldest pending payout comes first');
select is((select phone from public.admin_list_seller_payouts('pending') where payout_id = (select p_new from t_ids)),
  '70000002', 'the seller phone is shown');
select is((select provider from public.admin_list_seller_payouts(null) where payout_id = (select p_new from t_ids)),
  'ORANGE_MONEY', 'the provider is shown');
select throws_ok($$select * from public.admin_list_seller_payouts('BIDON')$$, 'P0001', 'payout_status_invalid',
  'an unknown status is refused');

-- 3. Noter payé : code personnel récent et référence exigés.
delete from private.code_elevations where user_id = '10000000-0000-4000-8000-000000000009';
select throws_ok($$select public.admin_mark_seller_payout_paid((select p_new from t_ids), 'OM-123')$$,
  'P0001', 'personal_code_required', 'marking paid needs a recent personal code');
insert into private.code_elevations(user_id, expires_at)
values ('10000000-0000-4000-8000-000000000009', now() + interval '5 minutes')
on conflict (user_id) do update set expires_at = excluded.expires_at;
select throws_ok($$select public.admin_mark_seller_payout_paid((select p_new from t_ids), '  ')$$,
  'P0001', 'payout_reference_required', 'a transaction reference is required');
select is(public.admin_mark_seller_payout_paid((select p_new from t_ids), ' OM-123 '), true,
  'the team records the payout as paid');
select ok((select status = 'PAID' and provider_reference = 'OM-123' and paid_at is not null
             from public.seller_payouts where id = (select p_new from t_ids)),
  'the payout is paid with its reference');
select ok(exists (select 1 from public.notifications where user_id = '10000000-0000-4000-8000-000000000002'
                    and type = 'payout_paid' and data->>'payout_id' = (select p_new::text from t_ids)),
  'the seller is told the payout was paid');
select throws_ok($$select public.admin_mark_seller_payout_failed((select p_new from t_ids), 'Erreur')$$,
  'P0001', 'payout_not_pending', 'a paid payout cannot be marked failed');

-- 4. Noter échoué : motif exigé, gardé, montant recrédité.
select throws_ok($$select public.admin_mark_seller_payout_failed((select p_old from t_ids), '')$$,
  'P0001', 'payout_reason_required', 'a reason is required');
select is(public.admin_mark_seller_payout_failed((select p_old from t_ids), 'Numéro Wave injoignable'), true,
  'the team records the payout as failed');
select ok((select status = 'FAILED' and failure_reason = 'Numéro Wave injoignable'
             from public.seller_payouts where id = (select p_old from t_ids)),
  'the failure reason is kept');
select is((select sum(amount) from public.seller_ledger
            where reference_id = (select p_old from t_ids) and entry_type = 'PAYOUT_REVERSAL'), 3000::numeric,
  'the amount goes back to the seller balance');
select ok(exists (select 1 from public.notifications where user_id = '10000000-0000-4000-8000-000000000002'
                    and type = 'payout_failed' and body like '%Numéro Wave injoignable%'),
  'the seller is told why the payout failed');
select is((select count(*)::int from public.admin_list_seller_payouts('PENDING')
            where payout_id in ((select p_old from t_ids), (select p_new from t_ids))), 0,
  'handled payouts leave the pending list');

-- 5. Le vendeur lit le statut et le motif de ses versements.
select set_config('test.p_old', (select p_old::text from t_ids), true);
select pg_temp.as_user('10000000-0000-4000-8000-000000000002');
set local role authenticated;
select is((select failure_reason from public.seller_payouts where id = current_setting('test.p_old')::uuid),
  'Numéro Wave injoignable', 'the seller reads the failure reason');
reset role;

-- 6. Heure de livraison souhaitée : visible dans les missions du livreur.
select pg_temp.as_system();
insert into public.orders(id, customer_id, status, subtotal, total, requested_delivery_at)
select order_id, '10000000-0000-4000-8000-000000000001', 'PAID', 1000, 1000, wished_at from t_ids;
insert into public.order_groups(id, order_id, shop_id, status, subtotal)
select group_id, order_id, shop_id, 'PAID', 1000 from t_ids;
insert into public.order_packages(id, order_group_id, status)
select pkg, group_id, 'IN_TRANSIT'::public.delivery_status from t_ids;
insert into public.delivery_assignments(id, package_id, courier_id, status, assigned_at)
select asg, pkg, '10000000-0000-4000-8000-000000000003'::uuid, 'IN_TRANSIT'::public.delivery_status, now() from t_ids;

-- Dans la zone du livreur : la mission arrive en tête des missions disponibles.
insert into public.orders(id, customer_id, status, subtotal, total, requested_delivery_at, delivery_address)
select order2, '10000000-0000-4000-8000-000000000001', 'PAID', 1000, 1000, wished_at,
       '{"city":"Ouagadougou","sector":"Gounghin"}'::jsonb from t_ids;
insert into public.order_groups(id, order_id, shop_id, status, subtotal)
select group2, order2, shop_id, 'READY_FOR_PICKUP', 1000 from t_ids;
insert into public.order_packages(id, order_group_id, status)
select pkg2, group2, 'READY_FOR_PICKUP'::public.delivery_status from t_ids;

select pg_temp.as_user('10000000-0000-4000-8000-000000000003');
select is((select requested_delivery_at from public.get_courier_assignments() where package_id = (select pkg from t_ids)),
  (select wished_at from t_ids), 'the courier sees the delivery time the customer chose');
select is((select requested_delivery_at from public.courier_available_packages() where package_id = (select pkg2 from t_ids)),
  (select wished_at from t_ids), 'an available mission shows the chosen delivery time');
select ok(position('da.courier_id=v_user' in pg_get_functiondef('public.get_courier_assignments()'::regprocedure)) > 0
  and position('private.has_role(''COURIER''::public.user_role)' in pg_get_functiondef('public.get_courier_assignments()'::regprocedure)) > 0,
  'the courier still sees only their own missions');
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select throws_ok($$select * from public.get_courier_assignments()$$, '42501', 'courier_role_required',
  'a customer cannot read courier missions');

reset role;
select * from finish();
rollback;
