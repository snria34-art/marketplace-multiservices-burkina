-- BASE LOCALE DE CAPTURES UNIQUEMENT. Commande à 2 boutiques : la 1re refuse, la 2e livre.
-- Seule la dernière étape (colis de la 2e boutique livré) passe par les vrais déclencheurs
-- de la base, ceux de main (avant) ou de la branche (après).
\set ON_ERROR_STOP on
alter table public.orders disable trigger user;
alter table public.order_groups disable trigger user;
alter table public.order_packages disable trigger user;
update public.orders set status = 'IN_TRANSIT', updated_at = now() where id = :'oid';
update public.order_groups set status = 'CANCELLED'
 where order_id = :'oid' and shop_id = 'de300000-0000-4000-8000-000000000101';
update public.order_packages op set status = 'CANCELLED', updated_at = now()
  from public.order_groups og
 where op.order_group_id = og.id and og.order_id = :'oid' and og.shop_id = 'de300000-0000-4000-8000-000000000101';
update public.order_groups set status = 'IN_TRANSIT'
 where order_id = :'oid' and shop_id <> 'de300000-0000-4000-8000-000000000101';
update public.order_packages op set status = 'IN_TRANSIT', picked_up_at = now(), updated_at = now()
  from public.order_groups og
 where op.order_group_id = og.id and og.order_id = :'oid' and og.shop_id <> 'de300000-0000-4000-8000-000000000101';
alter table public.orders enable trigger user;
alter table public.order_groups enable trigger user;
alter table public.order_packages enable trigger user;
update public.order_packages op set status = 'DELIVERED', delivered_at = now(), updated_at = now()
  from public.order_groups og
 where op.order_group_id = og.id and og.order_id = :'oid' and og.shop_id <> 'de300000-0000-4000-8000-000000000101';
select o.status as commande, o.review_deadline_at is not null as avis_possible,
       string_agg(og.status::text, ', ') as boutiques
  from public.orders o join public.order_groups og on og.order_id = o.id
 where o.id = :'oid' group by o.id;
