begin;
select plan(9);

-- Client démo (…0001) avec une commande à payer de 2 500 F.
update public.profiles set status = 'ACTIVE'::public.account_status
where id = '10000000-0000-4000-8000-000000000001';

insert into public.orders(id, customer_id, status, subtotal, total)
values ('dd700000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001',
        'PENDING_PAYMENT', 2500, 2500);
insert into public.payments(id, order_id, provider, provider_reference, amount, status, metadata)
values ('dd700000-0000-4000-8000-0000000000a1', 'dd700000-0000-4000-8000-000000000001',
        'ORANGE_MONEY', 'SIM-ESSAI-1', 2500, 'PROCESSING',
        '{"gateway":"SIMULATION","next_action":{"type":"WAIT"},"started_at":"2026-12-27T10:00:00Z"}');

-- 1. Réservée au serveur.
select ok(
  not has_function_privilege('anon', 'public.mobile_money_reset_attempt(uuid,text,text)', 'EXECUTE')
  and not has_function_privilege('authenticated', 'public.mobile_money_reset_attempt(uuid,text,text)', 'EXECUTE')
  and has_function_privilege('service_role', 'public.mobile_money_reset_attempt(uuid,text,text)', 'EXECUTE'),
  'only the server can reset a mobile money attempt'
);

-- 2. Une autre référence (tentative déjà relancée) ne change rien.
select is(public.mobile_money_reset_attempt('dd700000-0000-4000-8000-0000000000a1', 'AUTRE', 'timeout'),
          false, 'a stale attempt reference is ignored');

-- 3. Échec : paiement remis en attente, commande toujours à payer.
select is(public.mobile_money_reset_attempt('dd700000-0000-4000-8000-0000000000a1', 'SIM-ESSAI-1', 'insufficient_funds'),
          true, 'the failed attempt is reset');
select is((select status::text from public.payments where id = 'dd700000-0000-4000-8000-0000000000a1'),
          'PENDING', 'the payment waits for a new attempt');
select is((select status::text from public.orders where id = 'dd700000-0000-4000-8000-000000000001'),
          'PENDING_PAYMENT', 'the order is NOT cancelled by a failed attempt');
select is((select metadata ->> 'last_error' from public.payments where id = 'dd700000-0000-4000-8000-0000000000a1'),
          'insufficient_funds', 'the reason is kept for the customer');
select ok((select provider_reference is null and not (metadata ? 'next_action') and (metadata ->> 'failed_attempts')::int = 1
           from public.payments where id = 'dd700000-0000-4000-8000-0000000000a1'),
          'the old reference and action are cleared and the attempt is counted');

-- 4. Un paiement réussi n'est jamais remis en attente.
update public.payments set status = 'SUCCEEDED', provider_reference = 'SIM-ESSAI-2'
where id = 'dd700000-0000-4000-8000-0000000000a1';
select is(public.mobile_money_reset_attempt('dd700000-0000-4000-8000-0000000000a1', 'SIM-ESSAI-2', 'timeout'),
          false, 'a succeeded payment is never reset');
select is((select status::text from public.payments where id = 'dd700000-0000-4000-8000-0000000000a1'),
          'SUCCEEDED', 'the succeeded payment stays succeeded');

select * from finish();
rollback;
