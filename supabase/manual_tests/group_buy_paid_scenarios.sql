\set ON_ERROR_STOP 1
create temp table results(n serial, name text, ok boolean);
create or replace function t(p_name text, p_ok boolean) returns void language sql as $$ insert into results(name, ok) values (p_name, coalesce(p_ok,false)) $$;
create or replace function err(p_sql text) returns text language plpgsql as $$ begin execute p_sql; return 'no_error'; exception when others then return sqlerrm; end $$;
create or replace function as_user(u uuid) returns void language sql as $$ select set_config('test.uid', u::text, false) $$;

insert into auth.users values ('a0000000-0000-0000-0000-00000000000a'),('b0000000-0000-0000-0000-00000000000b'),('c0000000-0000-0000-0000-00000000000c'),('d0000000-0000-0000-0000-00000000000d');
insert into profiles(id, first_name) values ('a0000000-0000-0000-0000-00000000000a','Aminata'),('b0000000-0000-0000-0000-00000000000b','Bo'),('c0000000-0000-0000-0000-00000000000c','Clément'),('d0000000-0000-0000-0000-00000000000d','Désiré');
insert into sellers(id, user_id) values ('50000000-0000-0000-0000-000000000005','d0000000-0000-0000-0000-00000000000d');
insert into shops(id, seller_id, location) values ('60000000-0000-0000-0000-000000000006','50000000-0000-0000-0000-000000000005','x');
insert into products(id, shop_id, name, price, group_price, group_target, group_duration_hours) values
 ('70000000-0000-0000-0000-000000000001','60000000-0000-0000-0000-000000000006','Ventilateur',10000,7000,3,24),
 ('70000000-0000-0000-0000-000000000002','60000000-0000-0000-0000-000000000006','Lampe',5000,4000,2,24),
 ('70000000-0000-0000-0000-000000000003','60000000-0000-0000-0000-000000000006','Sans offre',3000,null,2,24);
insert into stock values ('70000000-0000-0000-0000-000000000001',100),('70000000-0000-0000-0000-000000000002',100),('70000000-0000-0000-0000-000000000003',100);
insert into product_variants(id, product_id, price) values ('80000000-0000-0000-0000-000000000001','70000000-0000-0000-0000-000000000001',12000);
insert into delivery_pricing_rules(name, base_fee, per_km_fee, per_stop_fee) values ('Ville',500,100,0);
insert into delivery_addresses(id, customer_id, latitude, longitude) values
 ('90000000-0000-0000-0000-00000000000a','a0000000-0000-0000-0000-00000000000a',12.37,-1.52),
 ('90000000-0000-0000-0000-00000000000b','b0000000-0000-0000-0000-00000000000b',12.37,-1.52),
 ('90000000-0000-0000-0000-00000000000c','c0000000-0000-0000-0000-00000000000c',12.37,-1.52),
 ('90000000-0000-0000-0000-00000000000d','d0000000-0000-0000-0000-00000000000d',12.37,-1.52);

create temp table ctx(k text primary key, v uuid);

-- 1. Produit sans offre
select as_user('a0000000-0000-0000-0000-00000000000a');
select t('1 produit sans offre refusé', err($$select checkout_group_buy('70000000-0000-0000-0000-000000000003','{"id":"90000000-0000-0000-0000-00000000000a"}','cle-a-000001')$$) = 'group_buy_not_offered');
-- 2. Adresse d'un autre client
select t('2 adresse d''autrui refusée', err($$select checkout_group_buy('70000000-0000-0000-0000-000000000001','{"id":"90000000-0000-0000-0000-00000000000b"}','cle-a-000002')$$) = 'delivery_address_not_owned');
-- 3. Variante plus chère
select t('3 variante plus chère refusée', err($$select checkout_group_buy('70000000-0000-0000-0000-000000000001','{"id":"90000000-0000-0000-0000-00000000000a"}','cle-a-000003',null,1,'80000000-0000-0000-0000-000000000001')$$) = 'group_buy_variant_not_eligible');
-- 4. Devis
select t('4 devis 7000 + 1000 livraison', (quote_group_buy('70000000-0000-0000-0000-000000000001','{"id":"90000000-0000-0000-0000-00000000000a"}')->>'total')::numeric = 8000);
-- 5. A lance un groupe
insert into ctx select 'resA', null;
do $$ declare r jsonb; begin
  r := checkout_group_buy('70000000-0000-0000-0000-000000000001','{"id":"90000000-0000-0000-0000-00000000000a"}','cle-a-000010');
  insert into ctx values ('orderA',(r->>'order_id')::uuid),('group1',(r->>'group_buy_id')::uuid) on conflict (k) do update set v=excluded.v;
  perform t('5 A lance un groupe (started)', (r->>'started')::boolean);
end $$;
select t('6 groupe invisible avant paiement (PENDING)', (select status from group_buys where id=(select v from ctx where k='group1'))='PENDING' and (select count(*) from group_buy_public_previews('70000000-0000-0000-0000-000000000001'))=0);
select t('7 commande à 8000 au prix groupé', (select total from orders where id=(select v from ctx where k='orderA'))=8000 and (select unit_price from order_items oi join order_groups og on og.id=oi.order_group_id where og.order_id=(select v from ctx where k='orderA'))=7000);
select t('8 même clé = même commande', (checkout_group_buy('70000000-0000-0000-0000-000000000001','{"id":"90000000-0000-0000-0000-00000000000a"}','cle-a-000010')->>'order_id')::uuid = (select v from ctx where k='orderA'));
select t('9 nouvelle demande pendant paiement en attente refusée', err($$select checkout_group_buy('70000000-0000-0000-0000-000000000001','{"id":"90000000-0000-0000-0000-00000000000a"}','cle-a-000011',(select v from ctx where k='group1'))$$) = 'group_buy_unavailable');
-- 10. Paiement de A
update orders set status='PAID' where id=(select v from ctx where k='orderA');
select t('10 paiement A : groupe OPEN, 1 payé', (select status||current_quantity from group_buys where id=(select v from ctx where k='group1'))='OPEN1');
select t('11 aperçu public : Ami…', (select participants->0->>'name' from group_buy_public_previews('70000000-0000-0000-0000-000000000001'))='Ami…');
select t('12 ancienne voie join_group_buy fermée', err($$select join_group_buy((select v from ctx where k='group1'))$$)='group_buy_requires_payment');
select t('13 préparation bloquée avant réussite (orders)', err($$update orders set status='PREPARING' where id=(select v from ctx where k='orderA')$$)='group_buy_not_complete');
select t('14 préparation bloquée avant réussite (order_groups)', err($$update order_groups set status='PREPARING' where order_id=(select v from ctx where k='orderA')$$)='group_buy_not_complete');
-- B rejoint sans payer
select as_user('b0000000-0000-0000-0000-00000000000b');
do $$ declare r jsonb; begin
  r := checkout_group_buy('70000000-0000-0000-0000-000000000001','{"id":"90000000-0000-0000-0000-00000000000b"}','cle-b-000001',(select v from ctx where k='group1'));
  insert into ctx values ('orderB1',(r->>'order_id')::uuid);
  perform t('15 B rejoint le groupe de A', (r->>'group_buy_id')::uuid=(select v from ctx where k='group1') and not (r->>'started')::boolean);
end $$;
select t('16 B non compté avant paiement', (select current_quantity from group_buys where id=(select v from ctx where k='group1'))=1 and jsonb_array_length((select participants from group_buy_public_previews('70000000-0000-0000-0000-000000000001')))=1);
select t('17 B bloqué tant que paiement en attente', err($$select checkout_group_buy('70000000-0000-0000-0000-000000000001','{"id":"90000000-0000-0000-0000-00000000000b"}','cle-b-000002',(select v from ctx where k='group1'))$$)='group_buy_payment_pending');
update orders set status='CANCELLED' where id=(select v from ctx where k='orderB1');
select t('18 paiement B échoué : membre annulé, groupe toujours OPEN', (select status from group_buy_members where order_id=(select v from ctx where k='orderB1'))='CANCELLED' and (select status from group_buys where id=(select v from ctx where k='group1'))='OPEN');
do $$ declare r jsonb; begin
  r := checkout_group_buy('70000000-0000-0000-0000-000000000001','{"id":"90000000-0000-0000-0000-00000000000b"}','cle-b-000003');
  insert into ctx values ('orderB2',(r->>'order_id')::uuid);
  perform t('19 B réessaie sans id : rejoint le groupe ouvert existant', (r->>'group_buy_id')::uuid=(select v from ctx where k='group1'));
end $$;
update orders set status='PAID' where id=(select v from ctx where k='orderB2');
select t('20 B payé : 2/3, OPEN', (select status||current_quantity from group_buys where id=(select v from ctx where k='group1'))='OPEN2');
select t('21 B ne peut pas rejoindre deux fois', err($$select checkout_group_buy('70000000-0000-0000-0000-000000000001','{"id":"90000000-0000-0000-0000-00000000000b"}','cle-b-000004',(select v from ctx where k='group1'))$$)='group_buy_already_joined');
select as_user('c0000000-0000-0000-0000-00000000000c');
do $$ declare r jsonb; begin
  r := checkout_group_buy('70000000-0000-0000-0000-000000000001','{"id":"90000000-0000-0000-0000-00000000000c"}','cle-c-000001',(select v from ctx where k='group1'));
  insert into ctx values ('orderC',(r->>'order_id')::uuid);
end $$;
update orders set status='PAID' where id=(select v from ctx where k='orderC');
select t('22 C payé : groupe SUCCESS 3/3', (select status||current_quantity from group_buys where id=(select v from ctx where k='group1'))='SUCCESS3');
select t('23 préparation autorisée après réussite', err($$update orders set status='PREPARING' where id=(select v from ctx where k='orderA')$$)='no_error');
select t('24 groupe réussi n''est plus proposé', (select count(*) from group_buy_public_previews('70000000-0000-0000-0000-000000000001'))=0);
-- Échec et remboursement
select as_user('a0000000-0000-0000-0000-00000000000a');
do $$ declare r jsonb; begin
  r := checkout_group_buy('70000000-0000-0000-0000-000000000002','{"id":"90000000-0000-0000-0000-00000000000a"}','cle-a-000020');
  insert into ctx values ('orderA2',(r->>'order_id')::uuid),('group2',(r->>'group_buy_id')::uuid);
end $$;
insert into payments(order_id, amount, status) select id, total, 'SUCCEEDED' from orders where id=(select v from ctx where k='orderA2');
update orders set status='PAID' where id=(select v from ctx where k='orderA2');
select as_user('d0000000-0000-0000-0000-00000000000d');
do $$ declare r jsonb; begin
  r := checkout_group_buy('70000000-0000-0000-0000-000000000002','{"id":"90000000-0000-0000-0000-00000000000d"}','cle-d-000001',(select v from ctx where k='group2'));
  insert into ctx values ('orderD',(r->>'order_id')::uuid);
end $$;
update group_buys set starts_at=now()-interval '2 days', ends_at=now()-interval '1 minute' where id=(select v from ctx where k='group2');
select t('25 fin du délai : 1 groupe clos', private.close_expired_group_buys()=1);
select t('26 groupe FAILED, A remboursement demandé 5000', (select status from group_buys where id=(select v from ctx where k='group2'))='FAILED' and (select status from group_buy_members where order_id=(select v from ctx where k='orderA2'))='REFUND_PENDING' and (select amount from refunds where order_id=(select v from ctx where k='orderA2'))=5000);
select private.close_expired_group_buys();
select t('27 pas de double remboursement', (select count(*) from refunds where order_id=(select v from ctx where k='orderA2'))=1);
insert into payments(order_id, amount, status) select id, total, 'SUCCEEDED' from orders where id=(select v from ctx where k='orderD');
update orders set status='PAID' where id=(select v from ctx where k='orderD');
select t('28 paiement arrivé après l''échec : remboursé', (select status from group_buy_members where order_id=(select v from ctx where k='orderD'))='REFUND_PENDING' and (select count(*) from refunds where order_id=(select v from ctx where k='orderD'))=1);
select t('29 commande d''un groupe échoué non expédiable', err($$update orders set status='PREPARING' where id=(select v from ctx where k='orderA2')$$)='group_buy_not_complete');
-- Groupe lancé jamais payé
do $$ declare r jsonb; begin
  r := checkout_group_buy('70000000-0000-0000-0000-000000000002','{"id":"90000000-0000-0000-0000-00000000000d"}','cle-d-000002');
  insert into ctx values ('group3',(r->>'group_buy_id')::uuid);
end $$;
update group_buys set starts_at=now()-interval '3 hours' where id=(select v from ctx where k='group3');
select private.close_expired_group_buys();
select t('30 groupe lancé non payé depuis 2 h : annulé', (select status from group_buys where id=(select v from ctx where k='group3'))='CANCELLED');
select t('31 stock réservé (3 ventilateurs)', (select qty from stock where product_id='70000000-0000-0000-0000-000000000001')=96);
select t('32 vendeur ne peut fixer un prix groupé >= prix', err($$update products set group_price=10000 where id='70000000-0000-0000-0000-000000000001'$$) like '%products_group_offer_valid%');

update sellers set user_id='a0000000-0000-0000-0000-00000000000a';
select as_user('b0000000-0000-0000-0000-00000000000b');
select t('33 autre vendeur ne peut pas régler l''offre', err($$select set_product_group_offer('70000000-0000-0000-0000-000000000003',2000,2,24)$$)='product_not_owned');
select as_user('a0000000-0000-0000-0000-00000000000a');
select t('34 code personnel exigé', err($$select set_product_group_offer('70000000-0000-0000-0000-000000000003',2000,2,24)$$)='personal_code_required');
select set_config('test.code','ok',false);
create temp table r35 as select err($$select set_product_group_offer('70000000-0000-0000-0000-000000000003',2000,4,48)$$) e;
select t('35 offre enregistrée avec code', (select e from r35)='no_error' and (select group_price||'/'||group_target||'/'||group_duration_hours from products where id='70000000-0000-0000-0000-000000000003')='2000.00/4/24');
create temp table r36 as select err($$select set_product_group_offer('70000000-0000-0000-0000-000000000003',null,2,24)$$) e;
select t('36 désactivation', (select e from r36)='no_error' and (select group_price from products where id='70000000-0000-0000-0000-000000000003') is null);

select t('37 durée toujours 24 h (48 refusé en direct)', err($$update products set group_duration_hours=48 where id='70000000-0000-0000-0000-000000000001'$$) like '%products_group_offer_valid%');

select t('38 notif : groupe lancé (A)', (select count(*) from notifications where type='group_buy_started' and user_id='a0000000-0000-0000-0000-00000000000a')>=1);
select t('39 notif : A prévenu quand B puis C paient (B seul, C complète)', (select count(*) from notifications where type='group_buy_joined' and user_id='a0000000-0000-0000-0000-00000000000a')=1);
select t('40 notif : 3 payés + fournisseur prévenus de la réussite', (select count(*) from notifications where type='group_buy_success')=3 and (select count(*) from notifications where type='group_buy_seller_ready')=1);
select t('41 notif : échec annoncé aux payés', (select count(*) from notifications where type='group_buy_failed' and user_id='a0000000-0000-0000-0000-00000000000a')=1);

select n, case when ok then 'OK ' else 'ÉCHEC' end, name from results order by n;
select count(*) filter (where ok) || '/' || count(*) as total from results;
