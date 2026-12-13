-- Coupons privés et première commande. À lancer après coupons_scenarios.sql
-- (même base), puis private_coupons_stub_extra.sql et la migration (hors patchs checkout/preview).
\set ON_ERROR_STOP 1
create temp table results(n serial, name text, ok boolean);
create or replace function t(p_name text, p_ok boolean) returns void language sql as $$ insert into results(name, ok) values (p_name, coalesce(p_ok,false)) $$;
create or replace function err(p_sql text) returns text language plpgsql as $$ begin execute p_sql; return 'no_error'; exception when others then return sqlerrm; end $$;
create or replace function as_user(u uuid) returns void language sql as $$ select set_config('test.uid', u::text, false) $$;
insert into auth.users values ('b2000000-0000-0000-0000-00000000000b'),('b3000000-0000-0000-0000-00000000000b') on conflict do nothing;
insert into profiles(id, first_name, phone, status) values
 ('b1000000-0000-0000-0000-00000000000b','Awa','+22670000001','ACTIVE'),
 ('b2000000-0000-0000-0000-00000000000b','Issa','70 00 00 02','ACTIVE'),
 ('b3000000-0000-0000-0000-00000000000b','Moussa','+22670000003','ACTIVE')
on conflict (id) do update set phone = excluded.phone;

-- Vendeur A : coupon privé pour ses clients
insert into coupons(id, seller_id, code, discount_type, discount_value, ends_at) values
 ('c0000000-0000-0000-0000-0000000000a1','51000000-0000-0000-0000-000000000001','FIDELEA','FIXED',500, now()+interval '10 days');
select as_user('a2000000-0000-0000-0000-00000000000a');
select t('1 autre vendeur ne peut pas modifier le coupon', err($$select set_coupon_options('c0000000-0000-0000-0000-0000000000a1','PRIVATE',false)$$)='coupon_not_owned');
select as_user('a1000000-0000-0000-0000-00000000000a');
select set_coupon_options('c0000000-0000-0000-0000-0000000000a1','PRIVATE',false);
select t('2 coupon passé en privé', (select visibility from coupons where code='FIDELEA')='PRIVATE');
select t('3 offert aux clients de A : 1 client (Awa)', seller_grant_coupon('c0000000-0000-0000-0000-0000000000a1')=1);
select t('4 pas de doublon au second envoi', seller_grant_coupon('c0000000-0000-0000-0000-0000000000a1')=0);
select t('5 Awa notifiée avec le code', (select count(*) from notifications where user_id='b1000000-0000-0000-0000-00000000000b' and type='coupon_granted' and body like '%FIDELEA%')=1);
select t('6 privé absent de la fiche produit', not exists (select 1 from jsonb_array_elements(product_coupons('71000000-0000-0000-0000-000000000001')) c where c->>'code'='FIDELEA'));
select t('7 Awa éligible', err($$select private.assert_coupon_eligible('c0000000-0000-0000-0000-0000000000a1','b1000000-0000-0000-0000-00000000000b')$$)='no_error');
select t('8 Issa (non bénéficiaire) : code présenté comme invalide', err($$select private.assert_coupon_eligible('c0000000-0000-0000-0000-0000000000a1','b2000000-0000-0000-0000-00000000000b')$$)='coupon_invalid');
select as_user('b1000000-0000-0000-0000-00000000000b');
select t('9 Mes coupons (Awa) contient FIDELEA utilisable', exists (select 1 from jsonb_array_elements(my_coupons()) c where c->>'code'='FIDELEA' and (c->>'usable')::boolean and (c->>'private')::boolean));
select as_user('b2000000-0000-0000-0000-00000000000b');
select t('10 Mes coupons (Issa) ne contient pas FIDELEA', not exists (select 1 from jsonb_array_elements(my_coupons()) c where c->>'code'='FIDELEA'));

-- Coupon plateforme BIENVENUE : première commande seulement
select set_config('test.admin','yes',false); select set_config('test.code','ok',false); select as_user('e1000000-0000-0000-0000-00000000000e');
create temp table bw as select admin_create_platform_coupon('BIENVENUE','FIXED',500,3000,null,now(),now()+interval '30 days') id;
select set_coupon_options((select id from bw),'PUBLIC',true);
select t('11 Awa a déjà commandé : refusée', err($$select private.assert_coupon_eligible((select id from bw),'b1000000-0000-0000-0000-00000000000b')$$)='coupon_first_order_only');
select t('12 Issa sans commande : acceptée', err($$select private.assert_coupon_eligible((select id from bw),'b2000000-0000-0000-0000-00000000000b')$$)='no_error');
select t('13 admin : liste avec option première commande', (select (c->>'first_order_only')::boolean from jsonb_array_elements(admin_list_platform_coupons()) c where c->>'code'='BIENVENUE'));

-- Coupon plateforme privé offert par téléphone
create temp table vip as select admin_create_platform_coupon('VIP2026','PERCENT',10,0,null,now(),now()+interval '30 days') id;
select set_coupon_options((select id from vip),'PRIVATE',false);
select t('14 offert par numéro sans indicatif (70 00 00 03 -> Moussa)', admin_grant_coupon((select id from vip),'70000003')=1);
select t('15 numéro inconnu refusé', err($$select admin_grant_coupon((select id from vip),'70999999')$$)='customer_not_found');
select set_config('test.code','',false);
select t('16 envoi à tous sans code personnel refusé', err($$select admin_grant_coupon((select id from vip),null,true)$$)='personal_code_required');
select set_config('test.code','ok',false);
select t('17 envoi à tous : 2 nouveaux bénéficiaires', admin_grant_coupon((select id from vip),null,true)=2);
select set_config('test.admin','no',false);
select t('18 non-admin refusé', err($$select admin_grant_coupon((select id from vip),'70000001')$$)='admin_required');

select n, name, case when ok then 'OK' else 'ÉCHEC' end from results order by n;
select count(*) filter (where ok) || '/' || count(*) bilan from results;
