-- Vente au comptoir, caisse, annulation, rapport. Suite de staff_stock_scenarios.sql.
\set ON_ERROR_STOP 1
create temp table results(n serial, name text, ok boolean);
create or replace function t(p_name text, p_ok boolean) returns void language sql as $$ insert into results(name, ok) values (p_name, coalesce(p_ok,false)) $$;
create or replace function err(p_sql text) returns text language plpgsql as $$ begin execute p_sql; return 'no_error'; exception when others then return sqlerrm; end $$;
create or replace function as_user(u uuid) returns void language sql as $$ select set_config('test.uid', u::text, false) $$;
update inventory set quantity = 50, reserved_quantity = 0 where product_id = '71000000-0000-0000-0000-000000000001';
update products set price = 1000 where id = '71000000-0000-0000-0000-000000000001';
delete from work_sessions; insert into work_sessions(user_id) values ('d1000000-0000-0000-0000-00000000000d'),('d2000000-0000-0000-0000-00000000000d'),('d3000000-0000-0000-0000-00000000000d');
select set_config('test.code','ok',false);

-- Vendeuse (d2)
select as_user('d2000000-0000-0000-0000-00000000000d');
select t('1 vente en espèces sans caisse ouverte refusée', err($$select record_counter_sale('61000000-0000-0000-0000-000000000001','[{"product_id":"71000000-0000-0000-0000-000000000001","quantity":2}]','CASH',5000)$$)='cash_session_not_open');
select open_cash_session('61000000-0000-0000-0000-000000000001', 5000);
create temp table s1 as select record_counter_sale('61000000-0000-0000-0000-000000000001','[{"product_id":"71000000-0000-0000-0000-000000000001","quantity":3}]','CASH',5000) r;
select t('2 vente : total 3000, monnaie 2000, reçu VC', (select (r->>'total')::numeric=3000 and (r->>'change_given')::numeric=2000 and r->>'ref' like 'VC-%' from s1));
select t('3 stock décrémenté (50 -> 47) avec mouvement', (select quantity from inventory where product_id='71000000-0000-0000-0000-000000000001')=47 and exists (select 1 from inventory_movements where reason='COUNTER_SALE' and quantity_delta=-3));
select record_counter_sale('61000000-0000-0000-0000-000000000001','[{"product_id":"71000000-0000-0000-0000-000000000001","quantity":2}]','MOBILE_MONEY',null,'70 11 22 33');
select t('4 stock insuffisant refusé', err($$select record_counter_sale('61000000-0000-0000-0000-000000000001','[{"product_id":"71000000-0000-0000-0000-000000000001","quantity":999}]','MOBILE_MONEY')$$)='insufficient_stock');
select t('5 montant reçu trop faible refusé', err($$select record_counter_sale('61000000-0000-0000-0000-000000000001','[{"product_id":"71000000-0000-0000-0000-000000000001","quantity":1}]','CASH',500)$$)='amount_received_too_low');
select t('6 produit d''une autre boutique refusé', err($$select record_counter_sale('61000000-0000-0000-0000-000000000001','[{"product_id":"72000000-0000-0000-0000-000000000002","quantity":1}]','OTHER')$$)='product_not_in_shop');
select t('7 la vendeuse ne peut pas annuler', err(format($$select void_counter_sale(%L,'erreur de saisie')$$,(select r->>'id' from s1)))='void_forbidden');
select t('8 caisse : 2 ventes, espèces 3000, MM 2000, attendu 8000', (select (j->>'sales_count')::int=2 and (j->>'cash_sales')::numeric=3000 and (j->>'mobile_money_sales')::numeric=2000 and (j->>'expected_cash')::numeric=8000 from (select my_cash_session() j) x));

-- Préparateur : pas de vente
select as_user('d3000000-0000-0000-0000-00000000000d');
select t('9 préparateur ne vend pas', err($$select open_cash_session('61000000-0000-0000-0000-000000000001',0)$$)='counter_forbidden');

-- Gérant annule la vente s1 (code personnel exigé)
select as_user('d1000000-0000-0000-0000-00000000000d');
select set_config('test.code','',false);
select t('10 annulation sans code refusée', err(format($$select void_counter_sale(%L,'erreur de saisie')$$,(select r->>'id' from s1)))='personal_code_required');
select set_config('test.code','ok',false);
select void_counter_sale((select (r->>'id')::uuid from s1), 'erreur de saisie');
select t('11 annulée : stock remis (45 -> 48)', (select quantity from inventory where product_id='71000000-0000-0000-0000-000000000001')=48 and (select status from counter_sales where id=(select (r->>'id')::uuid from s1))='VOIDED');
select t('12 deuxième annulation refusée', err(format($$select void_counter_sale(%L,'encore une fois')$$,(select r->>'id' from s1)))='sale_already_voided');

-- Clôture vendeuse
select as_user('d2000000-0000-0000-0000-00000000000d');
select t('13 écart sans explication refusé', err($$select close_cash_session(4500)$$)='cash_difference_note_required');
create temp table cl as select close_cash_session(4500, 'pièce de 500 manquante') j;
select t('14 clôture : attendu 5000 (vente annulée exclue), écart -500', (select (j->>'expected_cash')::numeric=5000 and (j->>'difference')::numeric=-500 from cl));
select t('15 propriétaire notifié de l''écart', exists (select 1 from notifications where user_id='a1000000-0000-0000-0000-00000000000a' and type='cash_session_closed' and title like '%écart%'));
select t('16 vente espèces après clôture refusée', err($$select record_counter_sale('61000000-0000-0000-0000-000000000001','[{"product_id":"71000000-0000-0000-0000-000000000001","quantity":1}]','CASH')$$)='cash_session_not_open');
select t('17 la vendeuse ne voit pas le rapport', err($$select seller_staff_report()$$)='report_forbidden');

-- Rapport propriétaire
select as_user('a1000000-0000-0000-0000-00000000000a');
create temp table rp as select seller_staff_report() j;
select t('18 rapport : vendeuse 1 vente 2000, 1 annulée, écart -500', exists (select 1 from rp, jsonb_array_elements(j->'people') p where p->>'user_id'='d2000000-0000-0000-0000-00000000000d' and (p->>'counter_total')::numeric=2000 and (p->>'voided')::int=1 and (p->>'cash_difference')::numeric=-500));
select t('19 rapport : total comptoir 2000', (select (j->'totals'->>'counter')::numeric from rp)=2000);
select t('20 propriétaire : ventes du jour (2)', jsonb_array_length(counter_sales_today())=2);

select n, name, case when ok then 'OK' else 'ÉCHEC' end from results order by n;
select count(*) filter (where ok) || '/' || count(*) bilan from results;
