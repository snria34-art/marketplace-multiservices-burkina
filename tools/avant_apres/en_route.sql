-- BASE LOCALE DE CAPTURES UNIQUEMENT. La commande payée à la livraison part avec le livreur démo.
\set ON_ERROR_STOP on
alter table public.orders disable trigger user;
alter table public.order_groups disable trigger user;
alter table public.order_packages disable trigger user;
update public.orders set status = 'IN_TRANSIT', updated_at = now() where id = :'oid';
update public.order_groups set status = 'IN_TRANSIT' where order_id = :'oid';
update public.order_packages op set status = 'IN_TRANSIT', picked_up_at = now(), updated_at = now()
  from public.order_groups og where op.order_group_id = og.id and og.order_id = :'oid';
insert into public.delivery_assignments(package_id, courier_id, status, assigned_at, accepted_at)
select op.id, (select id from auth.users where email = 'livreur.demo@marketplace.test'), 'IN_TRANSIT', now(), now()
  from public.order_packages op join public.order_groups og on og.id = op.order_group_id
 where og.order_id = :'oid';
insert into public.courier_locations(courier_id, location, recorded_at)
select id, st_setsrid(st_makepoint(-1.5250, 12.3690), 4326)::geography, now() from auth.users where email = 'livreur.demo@marketplace.test';
alter table public.orders enable trigger user;
alter table public.order_groups enable trigger user;
alter table public.order_packages enable trigger user;
