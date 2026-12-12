-- Parrainage. Même base que private_coupons_scenarios.sql (+ migration referral_program).
\set ON_ERROR_STOP 1
create temp table results(n serial, name text, ok boolean);
create or replace function t(p_name text, p_ok boolean) returns void language sql as $$ insert into results(name, ok) values (p_name, coalesce(p_ok,false)) $$;
create or replace function err(p_sql text) returns text language plpgsql as $$ begin execute p_sql; return 'no_error'; exception when others then return sqlerrm; end $$;
create or replace function as_user(u uuid) returns void language sql as $$ select set_config('test.uid', u::text, false) $$;
insert into auth.users values ('b4000000-0000-0000-0000-00000000000b') on conflict do nothing;
insert into profiles(id, first_name, phone, status) values ('b4000000-0000-0000-0000-00000000000b','Fati','+22670000004','ACTIVE') on conflict do nothing;

-- Awa (b1) est la marraine ; Issa (b2, sans commande) le filleul.
select as_user('b1000000-0000-0000-0000-00000000000b');
create temp table awa as select my_referral() j;
select t('1 code de parrainage créé (6 caractères)', length((select j->>'code' from awa))=6);
select t('2 code stable au second appel', (my_referral()->>'code')=(select j->>'code' from awa));
select as_user('b2000000-0000-0000-0000-00000000000b');
select t('3 programme inactif : code refusé', err(format($$select apply_referral_code(%L)$$,(select j->>'code' from awa)))='referral_inactive');

select set_config('test.admin','yes',false); select set_config('test.code','ok',false); select as_user('e1000000-0000-0000-0000-00000000000e');
select t('4 remise >= minimum refusée', err($$select admin_set_referral_program(true,1000,1000,500,0)$$)='discount_above_minimum');
select admin_set_referral_program(true,1000,3000,500,0);
select set_config('test.admin','no',false);

select as_user('b2000000-0000-0000-0000-00000000000b');
create temp table ap as select apply_referral_code(lower((select j->>'code' from awa))) j;
select t('5 filleul : coupon FILLEUL de 1000 reçu', (select j->>'coupon_code' from ap) like 'FILLEUL-%' and (select discount_value from coupons where code=(select j->>'coupon_code' from ap))=1000);
select t('6 coupon filleul privé, 1 utilisation, réservé à Issa', (select visibility='PRIVATE' and max_uses=1 from coupons where code=(select j->>'coupon_code' from ap)) and exists (select 1 from coupon_recipients r join coupons c on c.id=r.coupon_id where c.code=(select j->>'coupon_code' from ap) and r.user_id='b2000000-0000-0000-0000-00000000000b'));
select t('7 second code refusé', err(format($$select apply_referral_code(%L)$$,(select j->>'code' from awa)))='referral_already_used');
select t('8 Awa notifiée du filleul', exists (select 1 from notifications where user_id='b1000000-0000-0000-0000-00000000000b' and type='referral_joined'));
select as_user('b1000000-0000-0000-0000-00000000000b');
select t('9 Awa (déjà cliente) ne peut pas être filleule', err($$select apply_referral_code('ZZZZZZ')$$)='referral_code_invalid' and (my_referral()->>'can_enter_code')::boolean = false);
select t('10 Awa : 1 invité, 0 récompensé', (my_referral()->>'invited')::int=1 and (my_referral()->>'rewarded')::int=0);
select as_user('b4000000-0000-0000-0000-00000000000b');
select t('11 son propre code refusé', err(format($$select apply_referral_code(%L)$$,(my_referral()->>'code')))='referral_self');

-- Première commande d'Issa livrée puis clôturée -> Awa reçoit PARRAIN
insert into orders(id, customer_id, status, subtotal, delivery_fee, discount_total, total, currency) values ('01000000-0000-0000-0000-0000000000a4','b2000000-0000-0000-0000-00000000000b','PAID',5000,0,0,5000,'XOF');
insert into order_groups(id, order_id, shop_id, status, subtotal) values ('0a000000-0000-0000-0000-0000000000a4','01000000-0000-0000-0000-0000000000a4','61000000-0000-0000-0000-000000000001','DELIVERED',5000);
update orders set status='DELIVERED' where id='01000000-0000-0000-0000-0000000000a4';
select t('12 pas de récompense avant la clôture', (select status from referrals where referred_id='b2000000-0000-0000-0000-00000000000b')='PENDING');
update orders set completed_at=now() where id='01000000-0000-0000-0000-0000000000a4';
select t('13 clôture : parrainage récompensé', (select status from referrals where referred_id='b2000000-0000-0000-0000-00000000000b')='REWARDED');
select t('14 Awa reçoit un coupon PARRAIN de 500', exists (select 1 from coupon_recipients r join coupons c on c.id=r.coupon_id where r.user_id='b1000000-0000-0000-0000-00000000000b' and c.code like 'PARRAIN-%' and c.discount_value=500));
select t('15 notification coupon envoyée à Awa', exists (select 1 from notifications where user_id='b1000000-0000-0000-0000-00000000000b' and type='coupon_granted' and body like '%PARRAIN-%'));
select set_config('test.admin','yes',false); select as_user('e1000000-0000-0000-0000-00000000000e');
select t('16 vue admin : 1 parrainage récompensé', (admin_referral_overview()->>'rewarded')::int=1);
select set_config('test.admin','no',false); select as_user('b2000000-0000-0000-0000-00000000000b');
select t('17 non-admin ne règle pas le programme', err($$select admin_set_referral_program(false,0,0,0,0)$$)='admin_required');

select n, name, case when ok then 'OK' else 'ÉCHEC' end from results order by n;
select count(*) filter (where ok) || '/' || count(*) bilan from results;
