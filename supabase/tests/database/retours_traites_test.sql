-- Retours clients : la boutique et l'équipe les voient et les traitent (27 déc. 2026).
begin;
select plan(20);

-- Client démo (…0001), vendeur démo (…0002), second vendeur (…0004), équipe (…0009).
alter table public.products disable trigger user;
alter table public.orders disable trigger user;
alter table public.order_groups disable trigger user;
alter table public.order_items disable trigger user;

update public.profiles set status = 'ACTIVE'::public.account_status
where id in ('10000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002',
             '10000000-0000-4000-8000-000000000004', '10000000-0000-4000-8000-000000000009');

create or replace function pg_temp.as_user(p_id text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_id, 'role', 'authenticated')::text, true);
$$;
create or replace function pg_temp.as_system() returns void language sql as $$
  select set_config('request.jwt.claims', '', true);
$$;
create or replace function pg_temp.shop_of(p_user text) returns uuid language sql as $$
  select sh.id from public.shops sh join public.sellers s on s.id = sh.seller_id
  where s.user_id = p_user::uuid order by sh.created_at limit 1;
$$;

create temporary table t_ctx (k text primary key, v uuid) on commit drop;
insert into t_ctx values
  ('product', gen_random_uuid()), ('order', gen_random_uuid()), ('group', gen_random_uuid()),
  ('item1', gen_random_uuid()), ('item2', gen_random_uuid()), ('item3', gen_random_uuid()),
  ('r1', gen_random_uuid()), ('r2', gen_random_uuid()), ('r3', gen_random_uuid());
create or replace function pg_temp.id(p_k text) returns uuid language sql as $$
  select v from t_ctx where k = p_k;
$$;

select pg_temp.as_system();
insert into public.products(id, shop_id, name, slug, price, status)
values (pg_temp.id('product'), pg_temp.shop_of('10000000-0000-4000-8000-000000000002'), 'Pagne wax',
        'pagne-wax-retour-' || substring(md5(gen_random_uuid()::text), 1, 8), 5000, 'DRAFT');
insert into public.orders(id, customer_id, status, subtotal, total)
values (pg_temp.id('order'), '10000000-0000-4000-8000-000000000001', 'DELIVERED', 15000, 15000);
insert into public.order_groups(id, order_id, shop_id, status, subtotal)
values (pg_temp.id('group'), pg_temp.id('order'), pg_temp.shop_of('10000000-0000-4000-8000-000000000002'), 'DELIVERED', 15000);
insert into public.order_items(id, order_group_id, product_id, product_name, quantity, unit_price, total_price)
select pg_temp.id(k), pg_temp.id('group'), pg_temp.id('product'), 'Pagne wax', 1, 5000, 5000
  from (values ('item1'), ('item2'), ('item3')) v(k);
insert into public.returns(id, order_id, order_item_id, customer_id, reason, status)
select pg_temp.id(r), pg_temp.id('order'), pg_temp.id(i), '10000000-0000-4000-8000-000000000001', 'Taille trop petite', 'REQUESTED'
  from (values ('r1', 'item1'), ('r2', 'item2'), ('r3', 'item3')) v(r, i);

-- 1. Droits.
select ok(
  has_function_privilege('authenticated', 'public.seller_returns(uuid)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.seller_returns(uuid)', 'EXECUTE')
  and has_function_privilege('authenticated', 'public.seller_decide_return(uuid,boolean,text)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.seller_decide_return(uuid,boolean,text)', 'EXECUTE')
  and has_function_privilege('authenticated', 'public.admin_returns(text)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.admin_returns(text)', 'EXECUTE')
  and has_function_privilege('authenticated', 'public.admin_decide_return(uuid,boolean,text)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.admin_decide_return(uuid,boolean,text)', 'EXECUTE')
  and not has_function_privilege('authenticated', 'private.apply_return_decision(uuid,text,text,text)', 'EXECUTE'),
  'return functions are for signed-in users only; the shared helper stays private');

-- 2. La boutique est prévenue de la demande.
select ok(exists (select 1 from public.notifications
                   where user_id = '10000000-0000-4000-8000-000000000002'
                     and type = 'seller_return_requested'
                     and data->>'return_id' = pg_temp.id('r1')::text
                     and data->>'order_id' = pg_temp.id('order')::text),
  'the shop is notified of a new return request');

-- 3. La boutique voit ses demandes, pas l'autre vendeur.
select pg_temp.as_user('10000000-0000-4000-8000-000000000002');
select is((select count(*)::int from public.seller_returns() where order_id = pg_temp.id('order') and status = 'REQUESTED'), 3,
  'the seller sees the return requests of the shop');
select is((select customer_first_name is not null and product_name = 'Pagne wax'
             from public.seller_returns() where id = pg_temp.id('r1')), true,
  'the seller sees the item and a first name for the customer');

select pg_temp.as_user('10000000-0000-4000-8000-000000000004');
select is((select count(*)::int from public.seller_returns() where order_id = pg_temp.id('order')), 0,
  'another seller does not see these returns');
select throws_ok(format($$select * from public.seller_returns(%L)$$, pg_temp.shop_of('10000000-0000-4000-8000-000000000002')),
  '42501', 'shop_not_owned', 'another seller cannot list a shop that is not theirs');
select throws_ok(format($$select public.seller_decide_return(%L, true, null)$$, pg_temp.id('r1')),
  '42501', 'shop_not_owned', 'another seller cannot decide');

-- 4. Le client ne décide pas lui-même.
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select throws_ok(format($$select public.seller_decide_return(%L, true, null)$$, pg_temp.id('r1')),
  '42501', 'shop_not_owned', 'the customer cannot accept the return');
select throws_ok(format($$select public.admin_decide_return(%L, true, null)$$, pg_temp.id('r1')),
  '42501', 'admin_required', 'the customer cannot use the team decision');

-- 5. La boutique accepte, ou refuse avec un motif.
select pg_temp.as_user('10000000-0000-4000-8000-000000000002');
select throws_ok(format($$select public.seller_decide_return(%L, false, '   ')$$, pg_temp.id('r3')),
  'P0001', 'return_note_required', 'a refusal needs a reason');
select is(public.seller_decide_return(pg_temp.id('r1'), true, null), 'APPROVED', 'the seller accepts the return');
select throws_ok(format($$select public.seller_decide_return(%L, false, 'Trop tard')$$, pg_temp.id('r1')),
  'P0001', 'return_already_decided', 'a decided return cannot be decided again');
select throws_ok(format($$select public.seller_decide_return(%L, true, null)$$, gen_random_uuid()),
  'P0001', 'return_not_found', 'an unknown return is reported');
select throws_ok($$select * from public.admin_returns()$$,
  '42501', 'admin_required', 'a seller cannot list every return');

select pg_temp.as_system();
select ok(exists (select 1 from public.notifications
                   where user_id = '10000000-0000-4000-8000-000000000001'
                     and type = 'return_decided'
                     and data->>'order_id' = pg_temp.id('order')::text
                     and data->>'status' = 'APPROVED')
          and exists (select 1 from public.return_events
                       where return_id = pg_temp.id('r1') and event_type = 'APPROVED'),
  'the customer is notified (the order opens) and the decision is in the history');

-- 6. L'équipe voit tout, décide et clôt.
select pg_temp.as_user('10000000-0000-4000-8000-000000000009');
select ok(exists (select 1 from public.admin_returns('REQUESTED') where id = pg_temp.id('r2'))
          and not exists (select 1 from public.admin_returns('REQUESTED') where id = pg_temp.id('r1')),
  'the team lists returns by status');
select is(public.admin_decide_return(pg_temp.id('r2'), false, 'Article porté'), 'REJECTED', 'the team can refuse a request');
select is((select decision_note from public.returns where id = pg_temp.id('r2')), 'Article porté',
  'the reason is kept for the customer');
select is(public.admin_decide_return(pg_temp.id('r1'), true, 'Remboursé en espèces'), 'CLOSED',
  'the team closes an accepted return');
select throws_ok($$select * from public.admin_returns('PERDU')$$,
  'P0001', 'invalid_status', 'an unknown status is refused');

reset role;
select * from finish();
rollback;
