-- Stock par les employés, alertes de stock bas, numéros de commande.
\set ON_ERROR_STOP 1
create temp table results(n serial, name text, ok boolean);
create or replace function t(p_name text, p_ok boolean) returns void language sql as $$ insert into results(name, ok) values (p_name, coalesce(p_ok,false)) $$;
create or replace function err(p_sql text) returns text language plpgsql as $$ begin execute p_sql; return 'no_error'; exception when others then return sqlerrm; end $$;
create or replace function as_user(u uuid) returns void language sql as $$ select set_config('test.uid', u::text, false) $$;
insert into auth.users values ('d1000000-0000-0000-0000-00000000000d'),('d2000000-0000-0000-0000-00000000000d'),('d3000000-0000-0000-0000-00000000000d') on conflict do nothing;
insert into profiles(id, first_name) values ('d1000000-0000-0000-0000-00000000000d','Gérant'),('d2000000-0000-0000-0000-00000000000d','Vendeuse'),('d3000000-0000-0000-0000-00000000000d','Préparateur') on conflict do nothing;
insert into seller_staff(seller_id, user_id, role_code) values
 ('51000000-0000-0000-0000-000000000001','d1000000-0000-0000-0000-00000000000d','MANAGER'),
 ('51000000-0000-0000-0000-000000000001','d2000000-0000-0000-0000-00000000000d','VENDEUR'),
 ('51000000-0000-0000-0000-000000000001','d3000000-0000-0000-0000-00000000000d','PREPARATEUR');
insert into inventory(product_id, quantity, reserved_quantity) values ('71000000-0000-0000-0000-000000000001', 20, 2) on conflict (product_id) do update set quantity=20, reserved_quantity=2;
update products set low_stock_threshold = 3 where id='71000000-0000-0000-0000-000000000001';
delete from notifications where type='low_stock';

select as_user('a1000000-0000-0000-0000-00000000000a');
select t('1 propriétaire : arrivage +10 -> 30', adjust_stock('71000000-0000-0000-0000-000000000001', null, 10, 'arrivage')=30);
select t('2 casse sans note refusée', err($$select adjust_stock('71000000-0000-0000-0000-000000000001', null, -1, 'CASSE')$$)='stock_note_required');
select t('3 casse positive refusée', err($$select adjust_stock('71000000-0000-0000-0000-000000000001', null, 3, 'CASSE', 'carton')$$)='stock_delta_invalid');
select as_user('d1000000-0000-0000-0000-00000000000d');
select t('4 gérant sans journée ouverte refusé', err($$select adjust_stock('71000000-0000-0000-0000-000000000001', null, -1, 'PERTE', 'vol')$$)='agent_day_not_open');
insert into work_sessions(user_id) values ('d1000000-0000-0000-0000-00000000000d'),('d2000000-0000-0000-0000-00000000000d'),('d3000000-0000-0000-0000-00000000000d');
select t('5 gérant : perte -2 -> 28', adjust_stock('71000000-0000-0000-0000-000000000001', null, -2, 'PERTE', 'vol en rayon')=28);
select as_user('d2000000-0000-0000-0000-00000000000d');
select t('6 vendeur ne peut pas modifier le stock', err($$select adjust_stock('71000000-0000-0000-0000-000000000001', null, 1, 'ARRIVAGE')$$)='stock_forbidden');
select as_user('d3000000-0000-0000-0000-00000000000d');
select t('7 sous la quantité réservée refusé', err($$select adjust_stock('71000000-0000-0000-0000-000000000001', null, -27, 'CORRECTION', 'inventaire')$$)='stock_below_reserved');
select t('8 préparateur : correction -22 -> 6', adjust_stock('71000000-0000-0000-0000-000000000001', null, -22, 'CORRECTION', 'inventaire')=6);
select t('8b pas encore d''alerte (4 disponibles, seuil 3)', not exists (select 1 from notifications where type='low_stock'));
select adjust_stock('71000000-0000-0000-0000-000000000001', null, -3, 'CASSE', 'cartons mouillés');
select t('9 franchissement du seuil : alerte au propriétaire, gérant et préparateur (3)', (select count(*) from notifications where type='low_stock')=3);
select t('10 vendeur non alerté', not exists (select 1 from notifications where type='low_stock' and user_id='d2000000-0000-0000-0000-00000000000d'));
select adjust_stock('71000000-0000-0000-0000-000000000001', null, -1, 'CORRECTION', 'recompte');
select t('11 pas de seconde alerte sous le seuil', (select count(*) from notifications where type='low_stock')=3);
select t('12 historique : 5 mouvements avec auteur et note', jsonb_array_length(stock_movements('71000000-0000-0000-0000-000000000001'))=5 and (stock_movements('71000000-0000-0000-0000-000000000001')->0->>'by') is not null);
select t('13 alerte « Stock bas » avec 1 disponible', exists (select 1 from notifications where type='low_stock' and title='Stock bas' and body like '%: 1 disponible%'));
select as_user('c1000000-0000-0000-0000-00000000000c');
select t('14 étranger refusé', err($$select stock_movements('71000000-0000-0000-0000-000000000001')$$)='stock_forbidden');
select t('15 numéro de commande lisible', public.order_ref(123)='CMD-000123');

select n, name, case when ok then 'OK' else 'ÉCHEC' end from results order by n;
select count(*) filter (where ok) || '/' || count(*) bilan from results;
