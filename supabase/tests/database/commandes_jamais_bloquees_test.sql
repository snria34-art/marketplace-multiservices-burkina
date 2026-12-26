-- Commandes jamais bloquées (25 déc. 2026).
-- Comptes démo (seed.test.sql) : 0001 client, 0002 vendeur (Boutique Démo),
-- 0004 restaurant (Restaurant Démo), 0009 administrateur.
begin;
select plan(31);

update public.profiles set status = 'ACTIVE'::public.account_status
where id in ('10000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002',
             '10000000-0000-4000-8000-000000000004', '10000000-0000-4000-8000-000000000009');
insert into public.admin_roles(name)
select 'Propriétaire'
where not exists (select 1 from public.admin_roles where name = 'Propriétaire');
insert into public.admin_users(user_id, admin_role_id, active)
select '10000000-0000-4000-8000-000000000009', id, true from public.admin_roles where name = 'Propriétaire'
on conflict (user_id) do update set admin_role_id = excluded.admin_role_id, active = true;

create or replace function pg_temp.as_user(p_id text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_id, 'role', 'authenticated')::text, true);
$$;
create or replace function pg_temp.as_system() returns void language sql as $$
  select set_config('request.jwt.claims', '', true);
$$;

create temporary table t_ids as
select gen_random_uuid() o1, gen_random_uuid() g1a, gen_random_uuid() g1b, gen_random_uuid() p1a, gen_random_uuid() p1b,
       gen_random_uuid() o2, gen_random_uuid() g2, gen_random_uuid() p2,
       gen_random_uuid() o3, gen_random_uuid() g3, gen_random_uuid() p3,
       gen_random_uuid() o5, gen_random_uuid() g5, gen_random_uuid() p5,
       gen_random_uuid() o6, gen_random_uuid() g6,
       gen_random_uuid() o7, gen_random_uuid() r7,
       gen_random_uuid() o8, gen_random_uuid() r8,
       gen_random_uuid() o9, gen_random_uuid() g9,
       (select sh.id from public.shops sh join public.sellers s on s.id = sh.seller_id
         where s.user_id = '10000000-0000-4000-8000-000000000002' limit 1) shop_a,
       (select sh.id from public.shops sh join public.sellers s on s.id = sh.seller_id
         where s.user_id = '10000000-0000-4000-8000-000000000004' limit 1) shop_b;
grant select on t_ids to authenticated;

-- Données posées directement : déclencheurs coupés le temps des insertions.
alter table public.orders disable trigger user;
alter table public.order_groups disable trigger user;
alter table public.order_packages disable trigger user;

insert into public.orders(id, customer_id, status, subtotal, total, delivery_fee)
select x.id, '10000000-0000-4000-8000-000000000001'::uuid, x.st::public.order_status, x.sub, x.sub + 500, 500
from t_ids, lateral (values
  (o1, 'IN_TRANSIT', 2000), (o2, 'PAID', 1000), (o3, 'READY_FOR_PICKUP', 1000),
  (o5, 'IN_TRANSIT', 1000), (o6, 'PAID', 1000), (o7, 'DELIVERED', 1000),
  (o8, 'DELIVERED', 1000), (o9, 'CONFIRMED', 1000)) x(id, st, sub);

insert into public.order_groups(id, order_id, shop_id, status, subtotal)
select x.id, x.o, x.shop, x.st::public.order_status, 1000
from t_ids, lateral (values
  (g1a, o1, shop_a, 'IN_TRANSIT'), (g1b, o1, shop_b, 'CANCELLED'),
  (g2, o2, shop_a, 'PAID'), (g3, o3, shop_a, 'READY_FOR_PICKUP'),
  (g5, o5, shop_a, 'IN_TRANSIT'), (g9, o9, shop_b, 'CONFIRMED')) x(id, o, shop, st);
insert into public.order_groups(id, order_id, shop_id, status, subtotal, status_changed_at)
select g6, o6, shop_a, 'PAID'::public.order_status, 1000, now() - interval '30 hours' from t_ids;

insert into public.order_packages(id, order_group_id, status)
select x.id, x.g, x.st::public.delivery_status
from t_ids, lateral (values
  (p1a, g1a, 'IN_TRANSIT'), (p1b, g1b, 'CANCELLED'), (p2, g2, 'CREATED'),
  (p3, g3, 'PICKED_UP'), (p5, g5, 'RETURNED')) x(id, g, st);

insert into public.payments(order_id, provider, provider_reference, amount, currency, status, metadata)
select x.o, x.prov, x.ref, 1500, 'XOF', x.st::public.payment_status, '{}'::jsonb
from t_ids, lateral (values
  (o2, 'CASH_ON_DELIVERY', null, 'PROCESSING'), (o3, 'CASH_ON_DELIVERY', null, 'PROCESSING'),
  (o5, 'CINETPAY', 'cjb-test-5', 'SUCCEEDED'), (o7, 'CASH_ON_DELIVERY', null, 'SUCCEEDED'),
  (o8, 'WAVE', 'cjb-test-8', 'SUCCEEDED'), (o9, 'WAVE', 'cjb-test-9', 'SUCCEEDED')) x(o, prov, ref, st);

insert into public.refunds(id, payment_id, order_id, amount, currency, reason, status)
select x.r, p.id, x.o, 500, 'XOF', 'Test', 'APPROVED'
from t_ids, lateral (values (r7, o7), (r8, o8)) x(r, o), public.payments p
where p.order_id = x.o;

alter table public.orders enable trigger user;
alter table public.order_groups enable trigger user;
alter table public.order_packages enable trigger user;

-- 1. Une boutique a refusé, l'autre livre : la commande passe « Livrée ».
select pg_temp.as_system();
update public.order_packages set status = 'DELIVERED', delivered_at = now()
where id = (select p1a from t_ids);
select is((select status::text from public.order_groups where id = (select g1a from t_ids)), 'DELIVERED',
  'the shop that delivered is marked delivered');
select is((select status::text from public.orders where id = (select o1 from t_ids)), 'DELIVERED',
  'the order is delivered even though the other shop refused');
select ok((select review_deadline_at is not null from public.orders where id = (select o1 from t_ids)),
  'the review window opens (reviews and seller settlement can follow)');
select is(public.sync_parent_order_status((select o1 from t_ids))::text, 'DELIVERED',
  'the parent status ignores cancelled shops');

-- 2. Le client annule une commande payée à la livraison.
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select lives_ok($$select public.customer_cancel_order((select o2 from t_ids), 'Plus besoin')$$,
  'the customer cancels a cash on delivery order before dispatch');
select is((select status::text from public.orders where id = (select o2 from t_ids)), 'CANCELLED',
  'the order is cancelled');
select ok((select status::text from public.order_groups where id = (select g2 from t_ids)) = 'CANCELLED'
          and (select status::text from public.order_packages where id = (select p2 from t_ids)) = 'CANCELLED'
          and (select status::text from public.payments where order_id = (select o2 from t_ids)) = 'CANCELLED',
  'shop part, package and cash payment are cancelled');
select ok(exists (select 1 from public.notifications where user_id = '10000000-0000-4000-8000-000000000002'
                    and type = 'order_cancelled_by_customer' and data->>'order_id' = (select o2::text from t_ids)),
  'the shop is told');
select ok(not exists (select 1 from public.notifications where user_id = '10000000-0000-4000-8000-000000000001'
                        and type = 'order_group_cancelled' and data->>'order_group_id' = (select g2::text from t_ids)),
  'the customer is not told the shop refused');
select is(public.my_order_cancel_reason((select o2 from t_ids)), 'CUSTOMER_COD',
  'the order page explains the customer cancelled before delivery');
select throws_ok($$select public.customer_cancel_order((select o3 from t_ids), 'Trop tard')$$,
  'P0001', 'group_cancellation_after_dispatch_not_allowed',
  'no cancel once the courier has the package');
select pg_temp.as_user('10000000-0000-4000-8000-000000000004');
select throws_ok($$select public.customer_cancel_order((select o3 from t_ids), 'Pas a moi')$$,
  'P0001', 'order_not_found_or_not_authorized', 'another customer cannot cancel the order');
select pg_temp.as_system();
select is(public.sync_parent_order_status((select o2 from t_ids))::text, 'CANCELLED',
  'when every shop is cancelled nothing is forced');
select ok(has_function_privilege('authenticated', 'public.customer_cancel_order(uuid,text)', 'EXECUTE')
          and not has_function_privilege('anon', 'public.customer_cancel_order(uuid,text)', 'EXECUTE')
          and not has_function_privilege('authenticated', 'private.process_unconfirmed_order_groups()', 'EXECUTE')
          and not has_function_privilege('authenticated', 'private.cancel_order_group_internal(uuid,text,uuid,text)', 'EXECUTE'),
  'customers can cancel; the automatic cleanup stays private');

-- 3. Commande jamais acceptée : rappel après 24 h, annulation après 48 h.
select private.process_unconfirmed_order_groups();
select ok((select seller_reminded_at is not null from public.order_groups where id = (select g6 from t_ids))
          and exists (select 1 from public.notifications where user_id = '10000000-0000-4000-8000-000000000002'
                        and type = 'order_confirm_reminder' and data->>'order_group_id' = (select g6::text from t_ids)),
  'after 24 hours the shop gets one reminder');
update public.order_groups set status_changed_at = now() - interval '50 hours' where id = (select g6 from t_ids);
select is(private.process_unconfirmed_order_groups(), 1, 'after 48 hours the shop part is cancelled');
select ok((select status::text from public.order_groups where id = (select g6 from t_ids)) = 'CANCELLED'
          and exists (select 1 from public.notifications where user_id = '10000000-0000-4000-8000-000000000002'
                        and type = 'order_auto_cancelled')
          and exists (select 1 from public.notifications where user_id = '10000000-0000-4000-8000-000000000001'
                        and type = 'order_group_cancelled' and title like '%pas répondu'),
  'shop and customer are told');

-- L'équipe annule une boutique qui n'est pas partie (code personnel exigé).
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select throws_ok($$select public.admin_cancel_order_group((select g9 from t_ids), 'Rupture de stock')$$,
  '42501', 'admin_required', 'a customer cannot use the team cancel');
select pg_temp.as_user('10000000-0000-4000-8000-000000000009');
insert into private.code_elevations(user_id, expires_at)
values ('10000000-0000-4000-8000-000000000009', now() + interval '5 minutes')
on conflict (user_id) do update set expires_at = excluded.expires_at;
select lives_ok($$select public.admin_cancel_order_group((select g9 from t_ids), 'Rupture de stock')$$,
  'the team cancels a shop part that has not left');
select ok(exists (select 1 from public.refunds where order_id = (select o9 from t_ids)
                    and status = 'REQUESTED' and amount = 1500
                    and reason like 'Commande annulée par le service client%'),
  'the online payment is queued for refund with a clear reason');

-- 4. Colis rapporté à la boutique : l'équipe clôt le retour.
select is((select count(*)::int from public.admin_returned_packages() where package_id = (select p5 from t_ids)), 1,
  'the team sees the package brought back');
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select throws_ok($$select public.admin_close_returned_package((select p5 from t_ids), 'REFUND')$$,
  '42501', 'admin_required', 'a customer cannot close a return');
select pg_temp.as_user('10000000-0000-4000-8000-000000000009');
delete from private.code_elevations where user_id = '10000000-0000-4000-8000-000000000009';
select throws_ok($$select public.admin_close_returned_package((select p5 from t_ids), 'REFUND')$$,
  'P0001', 'personal_code_required', 'closing a return needs a recent personal code');
insert into private.code_elevations(user_id, expires_at)
values ('10000000-0000-4000-8000-000000000009', now() + interval '5 minutes')
on conflict (user_id) do update set expires_at = excluded.expires_at;
select lives_ok($$select public.admin_close_returned_package((select p5 from t_ids), 'REFUND')$$,
  'the team closes the return with a refund');
select ok((select status::text from public.order_groups where id = (select g5 from t_ids)) = 'CANCELLED'
          and (select return_closed_at is not null and return_decision = 'REFUND'
                 from public.order_packages where id = (select p5 from t_ids))
          and (select status::text from public.orders where id = (select o5 from t_ids)) = 'CANCELLED',
  'the shop part and the order are closed');
select ok(exists (select 1 from public.refunds where order_id = (select o5 from t_ids)
                    and status = 'REQUESTED' and amount = 1500
                    and reason like 'Commande annulée : colis non livré%'),
  'a refund request is created for the online payment');
select throws_ok($$select public.admin_close_returned_package((select p5 from t_ids), 'REFUND')$$,
  'P0001', 'return_not_open', 'a return is closed only once');
select throws_ok($$select public.admin_close_returned_package((select p5 from t_ids), 'REDELIVER')$$,
  'P0001', 'redeliver_not_available', 'a new delivery is not offered for a returned package');

-- 5. Remboursement d'une commande payée à la livraison.
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select throws_ok($$select public.admin_complete_manual_refund((select r7 from t_ids), 'MOMO-123')$$,
  '42501', 'ADMIN_REQUIRED', 'a customer cannot close a refund');
select pg_temp.as_user('10000000-0000-4000-8000-000000000009');
select throws_ok($$select public.admin_complete_manual_refund((select r7 from t_ids), 'MOMO-123')$$,
  'P0001', 'refund_allocations_required_or_unbalanced',
  'a cash on delivery refund can now be closed by hand (next check: split between shops)');
select throws_ok($$select public.admin_complete_manual_refund((select r8 from t_ids), 'W-1')$$,
  'P0001', 'manual_completion_not_for_provider', 'Wave refunds still go through the provider');

select * from finish();
rollback;
