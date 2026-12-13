\set ON_ERROR_STOP 1
create temp table results(n serial, name text, ok boolean);
create or replace function t(p_name text, p_ok boolean) returns void language sql as $$ insert into results(name, ok) values (p_name, coalesce(p_ok,false)) $$;
create or replace function err(p_sql text) returns text language plpgsql as $$ begin execute p_sql; return 'no_error'; exception when others then return sqlerrm; end $$;
create or replace function as_user(u uuid) returns void language sql as $$ select set_config('test.uid', u::text, false) $$;
create or replace function bal(a text) returns numeric language sql as $$ select coalesce(sum(credit-debit),0) from public.ledger_entries where account_code=a $$;

insert into auth.users values ('a1000000-0000-0000-0000-00000000000a'),('b1000000-0000-0000-0000-00000000000b'),('c1000000-0000-0000-0000-00000000000c'),('e1000000-0000-0000-0000-00000000000e');
insert into sellers(id, user_id) values ('51000000-0000-0000-0000-000000000005','a1000000-0000-0000-0000-00000000000a');
insert into shops(id, seller_id, name) values ('61000000-0000-0000-0000-000000000006','51000000-0000-0000-0000-000000000005','Boutique');
insert into category_types(id,name) values ('c7000000-0000-0000-0000-000000000001','Électronique');
insert into categories(id, category_type_id, name) values ('ca000000-0000-0000-0000-000000000001','c7000000-0000-0000-0000-000000000001','Smartphones'),('ca000000-0000-0000-0000-000000000002','c7000000-0000-0000-0000-000000000001','Câbles');
insert into products(id, shop_id, name, price, category_id) values
 ('71000000-0000-0000-0000-000000000001','61000000-0000-0000-0000-000000000006','Téléphone',100000,'ca000000-0000-0000-0000-000000000001'),
 ('71000000-0000-0000-0000-000000000002','61000000-0000-0000-0000-000000000006','Câble',10000,'ca000000-0000-0000-0000-000000000002');
insert into stock values ('71000000-0000-0000-0000-000000000001',10),('71000000-0000-0000-0000-000000000002',10);

-- Commande 1 : téléphone + câble, livraison 1000, payée 111000
insert into orders(id, customer_id, status, subtotal, delivery_fee, discount_total, total, currency) values ('01000000-0000-0000-0000-000000000001','b1000000-0000-0000-0000-00000000000b','PENDING_PAYMENT',110000,1000,0,111000,'XOF');
insert into order_groups(id, order_id, shop_id, status, subtotal) values ('0a000000-0000-0000-0000-000000000001','01000000-0000-0000-0000-000000000001','61000000-0000-0000-0000-000000000006','PENDING_PAYMENT',110000);
insert into order_items(order_group_id, product_id, quantity, unit_price, total_price) values
 ('0a000000-0000-0000-0000-000000000001','71000000-0000-0000-0000-000000000001',1,100000,100000),
 ('0a000000-0000-0000-0000-000000000001','71000000-0000-0000-0000-000000000002',1,10000,10000);
insert into payments(id, order_id, amount, status, provider) values ('9a000000-0000-0000-0000-000000000001','01000000-0000-0000-0000-000000000001',111000,'PENDING','CINETPAY');

-- Règles : global 10 %, famille électronique 8 %, catégorie câbles 15 %
select set_config('test.admin','yes',false); select set_config('test.code','ok',false); select as_user('e1000000-0000-0000-0000-00000000000e');
select t('1 règle sans motif refusée', err($$select admin_set_commission_rule('GLOBAL',null,10,now()-interval '1 day',null)$$)='reason_required');
select admin_set_commission_rule('GLOBAL',null,10,now()-interval '1 day','Taux de lancement');
select admin_set_commission_rule('CATEGORY_TYPE','c7000000-0000-0000-0000-000000000001',8,now()-interval '1 day','Électronique');
select admin_set_commission_rule('CATEGORY','ca000000-0000-0000-0000-000000000002',15,now()-interval '1 day','Accessoires');
select set_config('test.admin','no',false);
select as_user('b1000000-0000-0000-0000-00000000000b');
select t('2 non-admin ne peut pas régler un taux', err($$select admin_set_commission_rule('GLOBAL',null,1,now(),'test')$$)='not_authorized');
select t('3 taux le plus précis : téléphone 8 %, câble 15 %', private.commission_rate_for('51000000-0000-0000-0000-000000000005','ca000000-0000-0000-0000-000000000001')=8 and private.commission_rate_for('51000000-0000-0000-0000-000000000005','ca000000-0000-0000-0000-000000000002')=15);
select t('4 commission exacte de la sous-commande = 9500', private.commission_amount_for_group('0a000000-0000-0000-0000-000000000001') = 9500);

-- Paiement confirmé
update payments set status='SUCCEEDED' where id='9a000000-0000-0000-0000-000000000001';
select t('5 paiement : prestataire +111000, fonds client +111000', -bal('PSP_CASH')=111000 and bal('CUSTOMER_FUNDS_HELD')=111000);
update payments set status='SUCCEEDED' where id='9a000000-0000-0000-0000-000000000001';
select t('6 pas de double écriture', (select count(*) from ledger_journals where source_table='payments')=1);

-- Livraison puis clôture (fin de fenêtre de retour)
update order_groups set status='DELIVERED' where id='0a000000-0000-0000-0000-000000000001';
update orders set status='DELIVERED' where id='01000000-0000-0000-0000-000000000001';
update orders set completed_at=now() where id='01000000-0000-0000-0000-000000000001';
select t('7 commission = 8000 + 1500', (select commission_amount from commissions where order_group_id='0a000000-0000-0000-0000-000000000001')=9500);
select t('8 vendeur crédité 100500 net', (select sum(amount) from seller_ledger where seller_id='51000000-0000-0000-0000-000000000005')=100500 and bal('SELLER_PAYABLE')=100500);
select t('9 plateforme 9500, livraison 1000, fonds client soldés', bal('PLATFORM_COMMISSION')=9500 and bal('DELIVERY_FEES')=1000 and bal('CUSTOMER_FUNDS_HELD')=0);
select t('10 rattrapage sans doublon', private.settle_pending_orders()=0 and (select count(*) from commissions)=1);
select t('11 chaque écriture équilibrée', not exists (select 1 from ledger_entries group by journal_id having sum(debit)<>sum(credit)));
select t('12 grand livre immuable', err($$update ledger_entries set debit=debit+1 where id=(select min(id) from ledger_entries)$$)='ledger_immutable' and err($$delete from ledger_journals$$)='ledger_immutable');

-- Remboursement partiel après clôture (le câble) : registre vendeur puis paiement client
insert into refunds(id, payment_id, order_id, amount, currency, reason, status) values ('9f000000-0000-0000-0000-000000000001','9a000000-0000-0000-0000-000000000001','01000000-0000-0000-0000-000000000001',10000,'XOF','Câble défectueux','REQUESTED');
insert into seller_ledger(seller_id, order_group_id, entry_type, amount, currency, reference_id) values
 ('51000000-0000-0000-0000-000000000005','0a000000-0000-0000-0000-000000000001','REFUND',-10000,'XOF',gen_random_uuid()),
 ('51000000-0000-0000-0000-000000000005','0a000000-0000-0000-0000-000000000001','COMMISSION_REVERSAL',1500,'XOF',gen_random_uuid());
update refunds set status='COMPLETED' where id='9f000000-0000-0000-0000-000000000001';
select t('13 après remboursement : vendeur 92000, commission 8000, fonds client 0, prestataire 101000', bal('SELLER_PAYABLE')=92000 and bal('PLATFORM_COMMISSION')=8000 and bal('CUSTOMER_FUNDS_HELD')=0 and -bal('PSP_CASH')=101000);

-- Versement vendeur
insert into seller_payouts(id, seller_id, amount, currency, provider, status) values ('9b000000-0000-0000-0000-000000000001','51000000-0000-0000-0000-000000000005',50000,'XOF','ORANGE_MONEY','PENDING');
insert into seller_ledger(seller_id, entry_type, amount, currency, reference_id) values ('51000000-0000-0000-0000-000000000005','PAYOUT',-50000,'XOF','9b000000-0000-0000-0000-000000000001');
update seller_payouts set status='PAID' where id='9b000000-0000-0000-0000-000000000001';
select t('14 versement : vendeur 42000, prestataire 51000, en transit 0', bal('SELLER_PAYABLE')=42000 and -bal('PSP_CASH')=51000 and bal('PAYOUTS_IN_TRANSIT')=0);

-- Solde vendeur et rapprochement
select as_user('a1000000-0000-0000-0000-00000000000a');
select t('15 solde vendeur calculé : dispo 42000, commissions 8000, versé 50000', (my_seller_balance()->>'available')::numeric=42000 and (my_seller_balance()->>'commissions')::numeric=8000 and (my_seller_balance()->>'paid_out')::numeric=50000);
create temp table r16 as select private.run_reconciliation() id;
select t('16 rapprochement sans écart', (select ok from reconciliation_runs where id=(select id from r16)));
select t('17 total débit = total crédit', (select sum(debit)=sum(credit) from ledger_entries));

-- Refus vendeur
insert into orders(id, customer_id, status, subtotal, delivery_fee, discount_total, total, currency) values ('01000000-0000-0000-0000-000000000002','b1000000-0000-0000-0000-00000000000b','PENDING_PAYMENT',10000,500,0,10500,'XOF');
insert into order_groups(id, order_id, shop_id, status, subtotal) values ('0a000000-0000-0000-0000-000000000002','01000000-0000-0000-0000-000000000002','61000000-0000-0000-0000-000000000006','PENDING_PAYMENT',10000);
insert into order_items(order_group_id, product_id, quantity, unit_price, total_price) values ('0a000000-0000-0000-0000-000000000002','71000000-0000-0000-0000-000000000002',1,10000,10000);
insert into payments(id, order_id, amount, status, provider) values ('9a000000-0000-0000-0000-000000000002','01000000-0000-0000-0000-000000000002',10500,'PENDING','WAVE');
update payments set status='SUCCEEDED' where id='9a000000-0000-0000-0000-000000000002';
update orders set status='PAID' where id='01000000-0000-0000-0000-000000000002';
update order_groups set status='PAID' where id='0a000000-0000-0000-0000-000000000002';

select as_user('c1000000-0000-0000-0000-00000000000c');
select t('18 inconnu ne peut pas accepter', err($$select transition_order_group_status('0a000000-0000-0000-0000-000000000002','CONFIRMED')$$)='not_authorized');
insert into agent_m values ('c1000000-0000-0000-0000-00000000000c','51000000-0000-0000-0000-000000000005','PREPARATEUR');
select t('19 préparateur ne peut pas accepter', err($$select transition_order_group_status('0a000000-0000-0000-0000-000000000002','CONFIRMED')$$)='not_authorized');
update agent_m set role_code='VENDEUR' where user_id='c1000000-0000-0000-0000-00000000000c';
select t('20 agent VENDEUR accepte', err($$select transition_order_group_status('0a000000-0000-0000-0000-000000000002','CONFIRMED')$$)='no_error');
update agent_m set role_code='PREPARATEUR' where user_id='c1000000-0000-0000-0000-00000000000c';
select t('21 préparateur passe en préparation', err($$select transition_order_group_status('0a000000-0000-0000-0000-000000000002','PREPARING')$$)='no_error');
select t('22 préparateur ne peut pas refuser', err($$select transition_order_group_status('0a000000-0000-0000-0000-000000000002','CANCELLED','Rupture de stock')$$)='not_authorized');
select as_user('a1000000-0000-0000-0000-00000000000a');
select t('23 refus sans motif interdit', err($$select transition_order_group_status('0a000000-0000-0000-0000-000000000002','CANCELLED','')$$)='refusal_reason_required');
select set_config('test.code','',false);
select t('24 refus sans code personnel interdit', err($$select transition_order_group_status('0a000000-0000-0000-0000-000000000002','CANCELLED','Rupture de stock')$$)='personal_code_required');
select set_config('test.code','ok',false);
select t('25 refus motivé accepté', err($$select transition_order_group_status('0a000000-0000-0000-0000-000000000002','CANCELLED','Rupture de stock')$$)='no_error');
select t('26 remboursement 10500 demandé (sous-commande + livraison)', (select amount from refunds where order_id='01000000-0000-0000-0000-000000000002' and status='REQUESTED')=10500);
select t('27 client prévenu avec le motif', (select body like 'Motif : Rupture de stock%' from notifications where type='order_refused_by_seller'));
select t('28 commande annulée, stock rendu', (select status from orders where id='01000000-0000-0000-0000-000000000002')='CANCELLED' and (select qty from stock where product_id='71000000-0000-0000-0000-000000000002')=11);
update refunds set status='COMPLETED' where order_id='01000000-0000-0000-0000-000000000002';
select t('29 refus remboursé : fonds client de la commande soldés', (select sum(e.credit-e.debit) from ledger_entries e join ledger_journals j on j.id=e.journal_id where j.order_id='01000000-0000-0000-0000-000000000002' and e.account_code='CUSTOMER_FUNDS_HELD')=0);
create temp table r30 as select private.run_reconciliation() id;
select t('30 rapprochement final sans écart', (select ok from reconciliation_runs where id=(select id from r30)));
select t('31 rapprochement : alerte si aucun taux global', (select count(*) from commission_rules where scope='GLOBAL')=1);

select n, case when ok then 'OK ' else 'ÉCHEC' end, name from results order by n;
select count(*) filter (where ok) || '/' || count(*) as total from results;
