-- Corrections de la revue complète des bugs (25 déc. 2026).
begin;
select plan(12);

update public.profiles set status = 'ACTIVE'::public.account_status
where id in ('10000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000009');
update public.admin_users set active = true where user_id = '10000000-0000-4000-8000-000000000009';

create or replace function pg_temp.as_user(p_id text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_id, 'role', 'authenticated')::text, true);
$$;
create temporary table t_ctx (k text primary key, v text);

-- 1. Scan des billets de bus : appelable par un compte connecté (contrôles dans la fonction).
select ok(has_function_privilege('authenticated', 'public.validate_transport_ticket(uuid)', 'EXECUTE')
          and not has_function_privilege('anon', 'public.validate_transport_ticket(uuid)', 'EXECUTE'),
  'bus companies can call the ticket scan, visitors cannot');

-- 2. L'équipe répond à une demande d'aide : statut « ANSWERED », client prévenu.
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
insert into t_ctx select 'ticket', public.open_support_ticket('Colis en retard', 'COMMANDE', 'Ma commande n''est pas arrivée.')::text;
select pg_temp.as_user('10000000-0000-4000-8000-000000000009');
select lives_ok(format($$select public.support_reply(%L, 'Bonjour, nous regardons.')$$, (select v from t_ctx where k = 'ticket')),
  'the support team can reply');
select is((select status from public.support_tickets where id = (select v from t_ctx where k = 'ticket')::uuid), 'ANSWERED',
  'the ticket shows as answered');
select ok(exists (select 1 from public.notifications where user_id = '10000000-0000-4000-8000-000000000001'
                    and type = 'support_reply' and data->>'ticket_id' = (select v from t_ctx where k = 'ticket')),
  'the customer is told');
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select lives_ok(format($$select public.support_reply(%L, 'Merci')$$, (select v from t_ctx where k = 'ticket')),
  'the customer can answer back');

-- 3. Un paiement déjà remboursé en partie peut encore être remboursé (refus vendeur, litige).
select ok(pg_get_functiondef('private.queue_seller_refusal_refund(uuid,text)'::regprocedure) like '%''PARTIALLY_REFUNDED''%'
          and pg_get_functiondef('public.admin_resolve_dispute(uuid,text,numeric,text)'::regprocedure) like '%''PARTIALLY_REFUNDED''%'
          and pg_get_functiondef('public.admin_dispute_detail(uuid)'::regprocedure) like '%''PARTIALLY_REFUNDED''%',
  'partially refunded payments still count as paid');

-- 4. Fraudes à traiter : seulement les signalements ouverts ou en cours.
select ok(pg_get_functiondef('public.get_admin_dashboard()'::regprocedure) like '%where status in (''OPEN'', ''REVIEWING'')%',
  'dismissed or confirmed fraud reports are no longer counted');

-- 5. Plus de « Montant proposé :  F » quand aucun montant n'est donné.
select ok(pg_get_functiondef('public.market_refuse_list(uuid,text,text,numeric)'::regprocedure) like '%nullif(private.format_amount(round(p_proposed_amount)), '''')%'
          and pg_get_functiondef('public.market_pick_courier(uuid,uuid,numeric)'::regprocedure) like '%nullif(private.format_amount(round(p_delivery_fee)), '''')%'
          and pg_get_functiondef('public.agent_update_ride(uuid,text)'::regprocedure) like '%nullif(private.format_amount(r.fare_estimate), '''')%'
          and pg_get_functiondef('private.on_transport_request_created()'::regprocedure) like '%nullif(private.format_amount(new.fee), '''')%',
  'empty amounts are left out of messages');
select is(coalesce(' : ' || nullif(private.format_amount(null::numeric), '') || ' F', ''), '',
  'an empty amount gives no text');

-- 6. Marché : pas d'acceptation après le jour du marché ; changer de livreur.
select ok(pg_get_functiondef('public.market_accept_list(uuid)'::regprocedure) like '%market_date_invalid%',
  'a past market day cannot be accepted');
select ok(has_function_privilege('authenticated', 'public.market_release_courier(uuid)', 'EXECUTE')
          and not has_function_privilege('anon', 'public.market_release_courier(uuid)', 'EXECUTE')
          and not exists (select 1 from pg_proc where proname = 'patch_function_text'),
  'the agent can change courier; the patch helper is gone');

-- 7. Le vendeur lit les caractéristiques et les photos de ses articles non publiés.
select ok(exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'product_attributes'
                    and policyname = 'product_attributes_owner_read')
          and exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects'
                    and policyname = 'product_media_owner_read'),
  'sellers can read their own product attributes and photos');

select * from finish();
rollback;
