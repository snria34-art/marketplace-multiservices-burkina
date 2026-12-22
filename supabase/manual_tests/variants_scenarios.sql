-- Scénarios : variantes, minimum de commande, prix dégressifs.
-- Base locale : variants_stub.sql (stubs auth.uid, add_to_cart, require_recent_code).
-- Tout est annulé à la fin (ROLLBACK).
\set ON_ERROR_STOP on
begin;
create temp table r(n serial, label text, got text, expected text);
-- remise à zéro
delete from cart_items; delete from product_price_tiers; delete from product_variant_inventory;
delete from product_variants; update products set min_order_qty = 1;

-- vendeur
select set_config('test.uid','a1000000-0000-0000-0000-00000000000a',true);
select set_config('test.code','ok',true);
create temp table v as select
  seller_save_variant('71000000-0000-0000-0000-000000000001', null, 'Samyang', 300, null, 0, true, 2000) a,
  seller_save_variant('71000000-0000-0000-0000-000000000001', null, 'Shin', null, null, 1, true, 670) b;
insert into r(label,got,expected) select 'variantes créées', count(*)::text, '2' from product_variants;
-- prix modifié sans code -> refus
select set_config('test.code','',true);
insert into r(label,got,expected) select 'prix sans code', err(format(
  $q$select seller_save_variant('71000000-0000-0000-0000-000000000001', %L, 'Samyang', 330, null, 0, true, 0)$q$, (select a from v))), 'personal_code_required';
insert into r(label,got,expected) select 'paliers sans code', err($q$select seller_set_sales_rules('71000000-0000-0000-0000-000000000001', 2, '[{"min_qty":10,"discount_percent":5}]')$q$), 'personal_code_required';
select set_config('test.code','ok',true);
select seller_save_variant('71000000-0000-0000-0000-000000000001', (select a from v), 'Samyang', 330, null, 0, true, 0);
select seller_set_sales_rules('71000000-0000-0000-0000-000000000001', 2, '[{"min_qty":10,"discount_percent":5},{"min_qty":50,"discount_percent":10}]');
-- autre vendeur
select set_config('test.uid','c1000000-0000-0000-0000-00000000000c',true);
insert into r(label,got,expected) select 'autre vendeur', err($q$select seller_set_sales_rules('71000000-0000-0000-0000-000000000001', 1, '[]')$q$), 'product_not_owned';
-- lecture publique
create temp table o as select product_buy_options('71000000-0000-0000-0000-000000000001') j;
insert into r(label,got,expected) select 'options variantes', jsonb_array_length(j->'variants')::text, '2' from o;
insert into r(label,got,expected) select 'options minimum', j->>'min_order_qty', '2' from o;
insert into r(label,got,expected) select 'prix hérité', (select v2->>'price' from jsonb_array_elements(j->'variants') v2 where v2->>'name'='Shin'), '330' from o;
-- client
select set_config('test.uid','b1000000-0000-0000-0000-00000000000b',true);
insert into r(label,got,expected) select 'sous le minimum', err(format(
  $q$select add_variants_to_cart('71000000-0000-0000-0000-000000000001', '[{"variant_id":"%s","quantity":1}]'::jsonb)$q$, (select a from v))), 'min_order_not_reached';
insert into r(label,got,expected) select 'ajout multi-variantes', add_variants_to_cart('71000000-0000-0000-0000-000000000001',
  jsonb_build_array(jsonb_build_object('variant_id', (select a from v), 'quantity', 8),
                    jsonb_build_object('variant_id', (select b from v), 'quantity', 4)))::text, '2';
insert into r(label,got,expected) select 'prix palier 12 u. (-5 %)',
  private.tiered_unit_price('71000000-0000-0000-0000-000000000001', 330, (select id from carts limit 1))::text, '314';
update products set min_order_qty = 20;
insert into r(label,got,expected) select 'minimum au paiement',
  err($q$select private.assert_cart_min_orders((select id from carts limit 1))$q$), 'min_order_not_reached';

select n, label, got, expected, case when got like expected||'%' then 'OK' else 'ÉCHEC' end from r order by n;
select count(*) filter (where got like expected||'%') || '/' || count(*) as bilan from r;
rollback;
