begin;
select plan(44);

-- Client démo (…0001), autre client (…0002), livreur démo (…0003),
-- agent d'achat = mécanicien démo (…0005), équipe (…0009).
update public.profiles set status = 'ACTIVE'::public.account_status
where id in ('10000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002',
             '10000000-0000-4000-8000-000000000003', '10000000-0000-4000-8000-000000000005',
             '10000000-0000-4000-8000-000000000009');
update public.admin_users set active = true where user_id = '10000000-0000-4000-8000-000000000009';
insert into private.code_elevations(user_id, expires_at)
values ('10000000-0000-4000-8000-000000000009', now() + interval '1 hour')
on conflict (user_id) do update set expires_at = excluded.expires_at;
insert into public.courier_applications(user_id, vehicle_type, zone, phone, status, available)
values ('10000000-0000-4000-8000-000000000003', 'MOTO', 'Rood Woko', '70000003', 'APPROVED', true)
on conflict (user_id) do update set zone = excluded.zone, status = 'APPROVED', available = true;
delete from public.kyc_submissions where user_id = '10000000-0000-4000-8000-000000000005';
insert into public.kyc_submissions(user_id, full_name, id_type, id_number, city, id_front_path, id_back_path, selfie_path, status)
values ('10000000-0000-4000-8000-000000000005', 'Agent Marché', 'CNIB', 'B7654321', 'Ouagadougou', 'a', 'b', 'c', 'PENDING');

create or replace function pg_temp.as_user(p_id text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_id, 'role', 'authenticated')::text, true);
$$;
create temporary table t_ctx (k text primary key, v text);
create or replace function pg_temp.ctx(p_k text) returns text language sql as $$ select v from t_ctx where k = p_k $$;
create or replace function pg_temp.errand() returns public.market_errands language sql as $$
  select * from public.market_errands where id = pg_temp.ctx('errand')::uuid $$;
-- Jour d'aujourd'hui et un autre jour de la semaine (1 = lundi … 7 = dimanche).
insert into t_ctx values ('today', extract(isodow from private.market_today())::text),
                         ('other', (extract(isodow from private.market_today())::int % 7 + 1)::text);

-- 1. Droits.
select ok(
  not has_function_privilege('anon', 'public.market_send_list(uuid,date,jsonb,numeric,jsonb,text,text)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.request_market_agent(text,text,text,integer[])', 'EXECUTE')
  and not has_function_privilege('authenticated', 'private.market_errand_json(public.market_errands,text)', 'EXECUTE')
  and not has_function_privilege('authenticated', 'private.purge_old_market_errands(integer)', 'EXECUTE')
  and has_function_privilege('authenticated', 'public.my_market_errands()', 'EXECUTE'),
  'market tools need an account and helpers stay private');
select ok(not has_table_privilege('authenticated', 'public.market_errands', 'SELECT')
          and not has_table_privilege('anon', 'public.market_errands', 'SELECT'),
  'nobody reads the lists directly');

-- 2. Un client n'a pas d'espace agent.
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select throws_ok($$select public.agent_market_errands()$$, '42501', 'agent_not_approved',
  'a customer has no market agent space');

-- 3. Inscription de l'agent et validation.
select pg_temp.as_user('10000000-0000-4000-8000-000000000005');
select throws_ok($$select public.request_market_agent('Awa Marché', 'Marché Rood Woko', '70000005', '{}')$$,
  'P0001', 'market_days_required', 'the agent must choose market days');
select lives_ok(format($$select public.request_market_agent('Awa Marché', 'Marché Rood Woko', '70 00 00 05', array[%s, 9])$$,
  pg_temp.ctx('other')), 'a person asks to become a market agent');
select is((select market_days from public.transport_agent_applications
           where user_id = '10000000-0000-4000-8000-000000000005' and kind = 'MARKET'),
  array[pg_temp.ctx('other')::smallint], 'only valid days are kept');
select is((select status from public.transport_agent_applications
           where user_id = '10000000-0000-4000-8000-000000000005' and kind = 'MARKET'), 'PENDING', 'the request waits for the team');
select ok(exists (select 1 from public.notifications where user_id = '10000000-0000-4000-8000-000000000009'
                  and type = 'admin_transport_agent_request' and title like '%achat%'), 'the team is told');

select pg_temp.as_user('10000000-0000-4000-8000-000000000009');
select lives_ok($$select public.admin_review_transport_agent(
  (select id from public.transport_agent_applications where user_id = '10000000-0000-4000-8000-000000000005' and kind = 'MARKET'),
  true)$$, 'the team approves the agent without any vehicle');
select ok(exists (select 1 from public.notifications where user_id = '10000000-0000-4000-8000-000000000005'
                  and type = 'market_agent_approved'), 'the agent is told to open the market space');

-- 4. Le client choisit un jour et un agent.
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select is(jsonb_array_length(public.market_agents_for_day(private.market_today())), 0,
  'no agent on a day they are not at the market');
select throws_ok(format($$select public.market_send_list(%L, private.market_today(),
  '[{"name":"Tomates","qty":"2 tas"}]', 3000, '{"label":"Secteur 15"}', '70000001')$$,
  (select id from public.transport_agent_applications where user_id = '10000000-0000-4000-8000-000000000005' and kind = 'MARKET')),
  'P0001', 'agent_not_at_market', 'a list cannot be sent for a day the agent is away');

select pg_temp.as_user('10000000-0000-4000-8000-000000000005');
select lives_ok($$select public.market_agent_update('Marché Rood Woko', '70000005', array[1,2,3,4,5,6,7])$$,
  'the agent changes the market days');

select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select is(public.market_agents_for_day(private.market_today())->0->>'name', 'Awa Marché', 'the agent is listed for today');
insert into t_ctx values ('agent', (public.market_agents_for_day(private.market_today())->0->>'agent_id'));
select throws_ok(format($$select public.market_send_list(%L, private.market_today(),
  '[{"name":"Tomates"}]', 400, '{"label":"Secteur 15"}', '70000001')$$, pg_temp.ctx('agent')),
  'P0001', 'budget_invalid', 'a tiny amount is refused');
select throws_ok(format($$select public.market_send_list(%L, private.market_today(),
  '[{"name":"x"}]', 3000, '{"label":"Secteur 15"}', '70000001')$$, pg_temp.ctx('agent')),
  'P0001', 'items_invalid', 'an empty list is refused');
insert into t_ctx values ('errand', public.market_send_list(pg_temp.ctx('agent')::uuid, private.market_today(),
  '[{"name":"Tomates","qty":"2 tas"},{"name":"Oignons","qty":"1 kg"},{"name":"Soumbala"}]', 3000,
  '{"label":"Secteur 15, près de l''école","latitude":12.37,"longitude":-1.52}', '70 00 00 01', 'Pas trop mûres')::text);
select is((pg_temp.errand()).agent_fee, 500::numeric, 'the agent fee is noted on the list');
select ok(exists (select 1 from public.notifications where user_id = '10000000-0000-4000-8000-000000000005'
                  and type = 'market_agent_new_list'), 'the agent gets an alert');

-- 5. L'agent voit la liste sans le téléphone, refuse avec une raison.
select pg_temp.as_user('10000000-0000-4000-8000-000000000005');
select ok((public.agent_market_errands()->0->>'customer_phone') is null
          and (public.agent_market_errands()->0->>'budget')::numeric = 3000
          and jsonb_array_length(public.agent_market_errands()->0->'items') = 3,
  'the agent sees the list and the amount, not the phone yet');
select throws_ok(format($$select public.market_refuse_list(%L, 'OTHER')$$, pg_temp.ctx('errand')),
  'P0001', 'reason_required', 'another reason needs a few words');
select throws_ok(format($$select public.market_refuse_list(%L, 'PRICES_UP', null, 2000)$$, pg_temp.ctx('errand')),
  'P0001', 'proposed_amount_invalid', 'the proposed amount must be higher');
select lives_ok(format($$select public.market_refuse_list(%L, 'INSUFFICIENT_AMOUNT', null, 5000)$$, pg_temp.ctx('errand')),
  'the agent refuses: amount too low');

select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select ok(public.my_market_errands()->0->>'refuse_label' = 'Montant insuffisant'
          and (public.my_market_errands()->0->>'proposed_amount')::numeric = 5000,
  'the customer sees the reason and the proposed amount');
select lives_ok(format($$select public.market_resend_list(%L, 5000)$$, pg_temp.ctx('errand')),
  'the customer raises the amount and resends');

-- 6. Un autre client ne touche pas à la liste.
select pg_temp.as_user('10000000-0000-4000-8000-000000000002');
select throws_ok(format($$select public.market_cancel_list(%L)$$, pg_temp.ctx('errand')),
  'P0001', 'not_found', 'another customer cannot cancel the list');

-- 7. Acceptation, achat, livreur.
select pg_temp.as_user('10000000-0000-4000-8000-000000000005');
select lives_ok(format($$select public.market_accept_list(%L)$$, pg_temp.ctx('errand')), 'the agent accepts');
select is(public.agent_market_errands()->0->>'customer_phone', '70000001', 'the agent now sees the phone');

select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select throws_ok(format($$select public.market_cancel_list(%L)$$, pg_temp.ctx('errand')),
  'P0001', 'invalid_status', 'an accepted list cannot be cancelled by the customer');

select pg_temp.as_user('10000000-0000-4000-8000-000000000005');
select throws_ok(format($$select public.market_mark_bought(%L, 6000)$$, pg_temp.ctx('errand')),
  'P0001', 'spent_amount_invalid', 'the agent never spends more than the customer amount');
select lives_ok(format($$select public.market_mark_bought(%L, 4500)$$, pg_temp.ctx('errand')), 'the agent notes the purchase');
select ok(public.market_couriers(pg_temp.ctx('errand')::uuid) @> '[{"courier_id":"10000000-0000-4000-8000-000000000003","near":true}]',
  'the nearby approved courier is listed with his phone');
select throws_ok(format($$select public.market_pick_courier(%L, '10000000-0000-4000-8000-000000000001')$$, pg_temp.ctx('errand')),
  'P0001', 'courier_unavailable', 'only an approved courier can be chosen');
select lives_ok(format($$select public.market_pick_courier(%L, '10000000-0000-4000-8000-000000000003', 1000)$$,
  pg_temp.ctx('errand')), 'the agent chooses the courier');
select ok(exists (select 1 from public.notifications where user_id = '10000000-0000-4000-8000-000000000003'
                  and type = 'courier_market_request'), 'the courier gets an alert');

select pg_temp.as_user('10000000-0000-4000-8000-000000000003');
select ok((public.courier_market_jobs()->0->>'customer_phone') is null
          and public.courier_market_jobs()->0->>'agent_phone' = '70000005',
  'before accepting, the courier sees the agent, not the customer');
select lives_ok(format($$select public.courier_market_answer(%L, true)$$, pg_temp.ctx('errand')), 'the courier accepts');
select throws_ok(format($$select public.courier_market_update(%L, 'DELIVERED')$$, pg_temp.ctx('errand')),
  'P0001', 'invalid_status', 'delivery comes after pick-up');
select lives_ok(format($$select public.courier_market_update(%L, 'PICKED_UP')$$, pg_temp.ctx('errand')),
  'the courier picks up the purchases');
select is(public.courier_market_update(pg_temp.ctx('errand')::uuid, 'DELIVERED', null), false,
  'no delivery without the customer code');
select is(public.courier_market_update(pg_temp.ctx('errand')::uuid, 'DELIVERED',
  (select code from private.handover_codes where source_type = 'MARKET_ERRAND' and source_id = pg_temp.ctx('errand')::uuid)),
  true, 'the courier delivers with the customer code');

-- 8. Fin : total, gains de l'agent, note.
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select is((public.my_market_errands()->0->>'total_to_pay')::numeric, 6000::numeric,
  'the customer pays purchases + agent fee + delivery');
select ok(exists (select 1 from public.transport_agent_earnings where user_id = '10000000-0000-4000-8000-000000000005'
                  and kind = 'MARKET' and amount = 500), 'the agent fee is recorded');
select lives_ok(format($$select public.market_rate_agent(%L, 5, 'Très bien')$$, pg_temp.ctx('errand')),
  'the customer rates the agent');

-- 9. Effacement après 6 mois.
reset role;
update public.market_errands set updated_at = now() - interval '7 months' where id = pg_temp.ctx('errand')::uuid;
select is(private.purge_old_market_errands(6), 1, 'finished lists older than 6 months are erased');

select * from finish();
rollback;
