begin;
select plan(12);

-- Comptes démo (seed.test.sql) : 0001 client, 0002 vendeur, 0009 administrateur.
insert into public.admin_roles(name)
select 'Propriétaire'
where not exists (select 1 from public.admin_roles where name = 'Propriétaire');
insert into public.admin_roles(name)
select 'Équipe test'
where not exists (select 1 from public.admin_roles where name = 'Équipe test');

-- Le vendeur démo joue le propriétaire, l'administrateur démo un membre d'équipe.
insert into public.admin_users(user_id, admin_role_id, active)
select '10000000-0000-4000-8000-000000000002', id, true from public.admin_roles where name = 'Propriétaire'
on conflict (user_id) do update set admin_role_id = excluded.admin_role_id, active = true;
insert into public.admin_users(user_id, admin_role_id, active)
select '10000000-0000-4000-8000-000000000009', id, true from public.admin_roles where name = 'Équipe test'
on conflict (user_id) do update set admin_role_id = excluded.admin_role_id, active = true;
update public.profiles set status = 'ACTIVE'::public.account_status
where id in ('10000000-0000-4000-8000-000000000001',
             '10000000-0000-4000-8000-000000000002',
             '10000000-0000-4000-8000-000000000009');

select ok(
  not has_function_privilege('authenticated', 'private.guard_money_decision()', 'EXECUTE')
  and not has_function_privilege('authenticated', 'private.guard_account_status_change()', 'EXECUTE')
  and not has_function_privilege('authenticated', 'private.guard_service_booking()', 'EXECUTE'),
  'the new guards cannot be called from the API'
);

select ok(
  (select count(*) from pg_trigger
   where not tgisinternal and tgname in (
     'refunds_decision_requires_code', 'trg_seller_payouts_require_code',
     'trg_profiles_status_requires_code', 'trg_service_bookings_guard')) = 4,
  'refunds, payouts, account status and service bookings are guarded by triggers'
);

-- Un membre d'équipe connecté ne peut pas suspendre le propriétaire.
select set_config('request.jwt.claims',
  '{"sub":"10000000-0000-4000-8000-000000000009","role":"authenticated"}', true);
insert into private.code_elevations(user_id, expires_at)
values ('10000000-0000-4000-8000-000000000009', now() + interval '5 minutes')
on conflict (user_id) do update set expires_at = excluded.expires_at;

select throws_ok(
  $$select public.admin_set_account_status('10000000-0000-4000-8000-000000000002'::uuid, 'SUSPENDED'::public.account_status, 'test')$$,
  '42501',
  'owner_account_protected',
  'a team admin cannot suspend the owner account'
);

-- Sans code personnel récent, même un administrateur ne peut pas suspendre un client.
delete from private.code_elevations where user_id = '10000000-0000-4000-8000-000000000009';
select throws_ok(
  $$select public.admin_set_account_status('10000000-0000-4000-8000-000000000001'::uuid, 'SUSPENDED'::public.account_status, 'test')$$,
  'P0001',
  'personal_code_required',
  'suspending an account requires a recent personal code'
);

-- Avec un code récent, l'administrateur peut suspendre puis réactiver un client.
insert into private.code_elevations(user_id, expires_at)
values ('10000000-0000-4000-8000-000000000009', now() + interval '5 minutes')
on conflict (user_id) do update set expires_at = excluded.expires_at;
select lives_ok(
  $$select public.admin_set_account_status('10000000-0000-4000-8000-000000000001'::uuid, 'SUSPENDED'::public.account_status, 'test')$$,
  'with a recent personal code an admin can suspend a customer'
);
select lives_ok(
  $$select public.admin_set_account_status('10000000-0000-4000-8000-000000000001'::uuid, 'ACTIVE'::public.account_status, 'test')$$,
  'and reactivate them'
);

select ok(
  (select array_agg(action order by action) from public.account_actions
   where target_user_id = '10000000-0000-4000-8000-000000000001') = array['REACTIVATE','SUSPEND'],
  'the account log records SUSPEND then REACTIVATE'
);

-- Versements : sans code récent, le changement de statut est refusé.
select set_config('request.jwt.claims', '', true);
insert into public.seller_payouts(seller_id, amount, status)
select se.id, 1000, 'PENDING' from public.sellers se
where se.user_id = '10000000-0000-4000-8000-000000000002' limit 1;

select set_config('request.jwt.claims',
  '{"sub":"10000000-0000-4000-8000-000000000002","role":"authenticated"}', true);
delete from private.code_elevations where user_id = '10000000-0000-4000-8000-000000000002';
select throws_ok(
  $$update public.seller_payouts set status = 'PAID'
    where seller_id in (select id from public.sellers where user_id = '10000000-0000-4000-8000-000000000002')$$,
  'P0001',
  'personal_code_required',
  'marking a payout as paid requires a recent personal code'
);

-- Traitement automatique (pas d'utilisateur connecté) : pas de code demandé.
select set_config('request.jwt.claims', '', true);
select lives_ok(
  $$update public.seller_payouts set status = 'FAILED'
    where seller_id in (select id from public.sellers where user_id = '10000000-0000-4000-8000-000000000002')$$,
  'background jobs without a signed-in user are not blocked'
);

-- Réservations de services : le client ne choisit ni le statut ni le prix.
create temporary table t_service on commit drop as
select s.id, s.price from public.services s limit 1;
insert into public.services(provider_id, category, name, price)
select sp.id, 'test', 'Service test sécurité', 5000
from public.service_providers sp
where not exists (select 1 from t_service)
limit 1;
insert into t_service select s.id, s.price from public.services s
where not exists (select 1 from t_service) limit 1;

select set_config('request.jwt.claims',
  '{"sub":"10000000-0000-4000-8000-000000000001","role":"authenticated"}', true);
insert into public.service_bookings(service_id, customer_id, scheduled_at, status, total_amount)
select id, '10000000-0000-4000-8000-000000000001', now() + interval '1 day', 'COMPLETED', 1
from t_service;

select ok(
  (select b.status = 'REQUESTED' and b.total_amount is not distinct from t.price
   from public.service_bookings b join t_service t on t.id = b.service_id
   where b.customer_id = '10000000-0000-4000-8000-000000000001'
   order by b.created_at desc limit 1),
  'a new booking starts as REQUESTED at the service price, whatever the customer sends'
);

select throws_ok(
  $$update public.service_bookings set status = 'COMPLETED'
    where customer_id = '10000000-0000-4000-8000-000000000001'$$,
  '42501',
  'booking_status_locked',
  'a customer cannot mark their own booking as completed'
);

select lives_ok(
  $$update public.service_bookings set status = 'CANCELLED'
    where customer_id = '10000000-0000-4000-8000-000000000001'$$,
  'a customer can still cancel their own booking'
);

select * from finish();
rollback;
