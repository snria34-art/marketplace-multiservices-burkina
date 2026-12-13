-- Coupons : répartition, comptabilité, refus, coupons plateforme, délai d'expédition.
-- Base : copie vide de la base « finance » + coupons_stub_extra.sql + migration (hors checkout_cart).
\set ON_ERROR_STOP 1
create temp table results(n serial, name text, ok boolean);
create or replace function t(p_name text, p_ok boolean) returns void language sql as $$ insert into results(name, ok) values (p_name, coalesce(p_ok,false)) $$;
create or replace function err(p_sql text) returns text language plpgsql as $$ begin execute p_sql; return 'no_error'; exception when others then return sqlerrm; end $$;
create or replace function as_user(u uuid) returns void language sql as $$ select set_config('test.uid', u::text, false) $$;
create or replace function bal(a text) returns numeric language sql as $$ select coalesce(sum(credit-debit),0) from public.ledger_entries where account_code=a $$;
create or replace function sbal(s uuid) returns numeric language sql as $$ select coalesce(sum(credit-debit),0) from public.ledger_entries where account_code='SELLER_PAYABLE' and seller_id=s $$;

insert into auth.users values ('a1000000-0000-0000-0000-00000000000a'),('a2000000-0000-0000-0000-00000000000a'),('b1000000-0000-0000-0000-00000000000b'),('e1000000-0000-0000-0000-00000000000e');
insert into sellers(id, user_id) values ('51000000-0000-0000-0000-000000000001','a1000000-0000-0000-0000-00000000000a'),('52000000-0000-0000-0000-000000000002','a2000000-0000-0000-0000-00000000000a');
insert into shops(id, seller_id, name) values ('61000000-0000-0000-0000-000000000001','51000000-0000-0000-0000-000000000001','A'),('62000000-0000-0000-0000-000000000002','52000000-0000-0000-0000-000000000002','B');
insert into category_types(id,name) values ('c7000000-0000-0000-0000-000000000001','Divers');
insert into categories(id, category_type_id, name) values ('ca000000-0000-0000-0000-000000000001','c7000000-0000-0000-0000-000000000001','Divers');
insert into products(id, shop_id, name, price, category_id) values
 ('71000000-0000-0000-0000-000000000001','61000000-0000-0000-0000-000000000001','PA',1000,'ca000000-0000-0000-0000-000000000001'),
 ('72000000-0000-0000-0000-000000000002','62000000-0000-0000-0000-000000000002','PB',1000,'ca000000-0000-0000-0000-000000000001');
select set_config('test.admin','yes',false); select set_config('test.code','ok',false); select as_user('e1000000-0000-0000-0000-00000000000e');
select admin_set_commission_rule('GLOBAL',null,10,now()-interval '1 day','Taux test');

-- Coupons
insert into coupons(id, seller_id, code, discount_type, discount_value, ends_at) values
 ('c0000000-0000-0000-0000-000000000001','51000000-0000-0000-0000-000000000001','VENDEURA','FIXED',2000, now()+interval '1 day');
create temp table pc as select admin_create_platform_coupon('bienvenue10','percent',10,0,100,now(),now()+interval '7 days') id;
select t('1 coupon plateforme créé (code normalisé)', (select code from coupons where id=(select id from pc))='BIENVENUE10' and (select seller_id from coupons where id=(select id from pc)) is null);
select set_config('test.code','',false);
select t('2 coupon plateforme sans code personnel refusé', err($$select admin_create_platform_coupon('AUTRE','FIXED',500,1000)$$)='personal_code_required');
select set_config('test.code','ok',false);
select t('3 remise fixe >= minimum refusée', err($$select admin_create_platform_coupon('MAUVAIS','FIXED',1000,1000)$$)='discount_above_minimum');
select set_config('test.admin','no',false);
select t('4 non-admin refusé', err($$select admin_create_platform_coupon('X123','FIXED',100,1000)$$)='admin_required');

create or replace function mk(o uuid, ga uuid, sa numeric, gb uuid, sb numeric, fee numeric, coupon uuid, disc numeric) returns void language plpgsql as $$
begin
  insert into orders(id, customer_id, status, subtotal, delivery_fee, discount_total, total, currency)
  values (o,'b1000000-0000-0000-0000-00000000000b','PENDING_PAYMENT',coalesce(sa,0)+coalesce(sb,0),fee,disc,coalesce(sa,0)+coalesce(sb,0)+fee-disc,'XOF');
  if ga is not null then
    insert into order_groups(id, order_id, shop_id, status, subtotal) values (ga,o,'61000000-0000-0000-0000-000000000001','PENDING_PAYMENT',sa);
    insert into order_items(order_group_id, product_id, quantity, unit_price, total_price) values (ga,'71000000-0000-0000-0000-000000000001',sa/1000,1000,sa);
  end if;
  if gb is not null then
    insert into order_groups(id, order_id, shop_id, status, subtotal) values (gb,o,'62000000-0000-0000-0000-000000000002','PENDING_PAYMENT',sb);
    insert into order_items(order_group_id, product_id, quantity, unit_price, total_price) values (gb,'72000000-0000-0000-0000-000000000002',sb/1000,1000,sb);
  end if;
  perform private.allocate_order_discount(o, coupon, disc);
  insert into coupon_usage(coupon_id,user_id,order_id) values (coupon,'b1000000-0000-0000-0000-00000000000b',o);
  insert into payments(order_id, amount, status, provider) values (o,coalesce(sa,0)+coalesce(sb,0)+fee-disc,'PENDING','WAVE');
  update payments set status='SUCCEEDED' where order_id=o;
  update order_groups set status='PAID' where order_id=o;
end $$;
create or replace function finish(o uuid) returns void language plpgsql as $$
begin
  update order_groups set status='DELIVERED' where order_id=o and status <> 'CANCELLED';
  update orders set status='DELIVERED' where id=o;
  update orders set completed_at=now() where id=o;
end $$;

-- Commande 1 : coupon vendeur A (2000) ; A 10000 + B 5000 + livraison 1000 -> payé 14000
select mk('01000000-0000-0000-0000-000000000001','0a000000-0000-0000-0000-000000000001',10000,'0b000000-0000-0000-0000-000000000001',5000,1000,'c0000000-0000-0000-0000-000000000001',2000);
select t('5 remise vendeur affectée à la seule boutique A', (select discount_amount from order_groups where id='0a000000-0000-0000-0000-000000000001')=2000 and (select discount_funded_by from order_groups where id='0a000000-0000-0000-0000-000000000001')='SELLER' and (select discount_amount from order_groups where id='0b000000-0000-0000-0000-000000000001')=0);
select as_user('a1000000-0000-0000-0000-00000000000a');
select t('6 solde en attente A net du coupon (8000)', (my_seller_balance()->>'pending')::numeric=8000);
select finish('01000000-0000-0000-0000-000000000001');
select t('7 A : 10000 - 1000 commission - 2000 coupon = 7000', sbal('51000000-0000-0000-0000-000000000001')=7000);
select t('8 B : 5000 - 500 = 4500', sbal('52000000-0000-0000-0000-000000000002')=4500);
select t('9 fonds client soldés après commande 1', bal('CUSTOMER_FUNDS_HELD')=0);
select t('10 solde vendeur A : coupons 2000', (my_seller_balance()->>'coupons')::numeric=2000 and (my_seller_balance()->>'available')::numeric=7000);

-- Commande 2 : coupon plateforme 10 % ; A 6000 + B 4000 + 500 -> remise 1000 répartie 600/400
select mk('01000000-0000-0000-0000-000000000002','0a000000-0000-0000-0000-000000000002',6000,'0b000000-0000-0000-0000-000000000002',4000,500,(select id from pc),1000);
select t('11 remise plateforme répartie 600 / 400', (select discount_amount from order_groups where id='0a000000-0000-0000-0000-000000000002')=600 and (select discount_amount from order_groups where id='0b000000-0000-0000-0000-000000000002')=400);
select finish('01000000-0000-0000-0000-000000000002');
select t('12 coupon plateforme : vendeurs non touchés (A +5400, B +3600)', sbal('51000000-0000-0000-0000-000000000001')=12400 and sbal('52000000-0000-0000-0000-000000000002')=8100);
select t('13 charge plateforme 1000 et fonds client soldés', -bal('PLATFORM_ADJUSTMENTS')=1000 and bal('CUSTOMER_FUNDS_HELD')=0);
select set_config('test.admin','yes',false);
select t('14 coût du coupon plateforme visible par l''admin (1000)', (select (c->>'cost')::numeric from jsonb_array_elements(admin_list_platform_coupons()) c where c->>'code'='BIENVENUE10')=1000);
select set_config('test.admin','no',false);

-- Commande 3 : coupon vendeur, puis refus du vendeur -> remboursement du payé (8000 - 1000)
insert into coupons(id, seller_id, code, discount_type, discount_value, ends_at) values
 ('c0000000-0000-0000-0000-000000000003','51000000-0000-0000-0000-000000000001','VENDEURA2','FIXED',1000, now()+interval '1 day');
select mk('01000000-0000-0000-0000-000000000003','0a000000-0000-0000-0000-000000000003',8000,null,null,0,'c0000000-0000-0000-0000-000000000003',1000);
create temp table rf as select private.queue_seller_refusal_refund('0a000000-0000-0000-0000-000000000003','Rupture de stock') id;
select t('15 refus : remboursement 7000 (payé réel)', (select amount from refunds where id=(select id from rf))=7000);
update refunds set status='COMPLETED' where id=(select id from rf);
update order_groups set status='CANCELLED' where id='0a000000-0000-0000-0000-000000000003';
select t('16 refus : fonds client à 0, vendeur non débité du coupon', bal('CUSTOMER_FUNDS_HELD')=0 and sbal('51000000-0000-0000-0000-000000000001')=12400);

-- Rapprochement global
create temp table r17 as select private.run_reconciliation() id;
select t('17 rapprochement : aucun écart de fonds client', not exists (select 1 from jsonb_array_elements((select issues from reconciliation_runs where id=(select id from r17))) i where i->>'type' <> 'commission_globale_absente'));
select t('18 chaque écriture équilibrée', not exists (select 1 from ledger_entries group by journal_id having sum(debit)<>sum(credit)));
select t('19 pas de double règlement', private.settle_pending_orders()=0 and (select count(*) from seller_ledger where entry_type='COUPON')=1);

-- Délai d'expédition
select as_user('a1000000-0000-0000-0000-00000000000a');
select seller_set_handling_hours('61000000-0000-0000-0000-000000000001', 24);
select t('20 délai réglé à 24 h', (select handling_hours from shops where id='61000000-0000-0000-0000-000000000001')=24);
select t('21 boutique d''un autre vendeur refusée', err($$select seller_set_handling_hours('62000000-0000-0000-0000-000000000002', 5)$$)='shop_not_owned');
select t('22 délai hors limites refusé', err($$select seller_set_handling_hours('61000000-0000-0000-0000-000000000001', 500)$$)='handling_hours_invalid');

select n, name, case when ok then 'OK' else 'ÉCHEC' end from results order by n;
select count(*) filter (where ok) || '/' || count(*) bilan from results;
