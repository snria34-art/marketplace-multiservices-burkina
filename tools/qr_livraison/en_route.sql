-- BASE LOCALE DE CAPTURES UNIQUEMENT (GitHub Actions). Jamais sur la base hébergée.
-- Met la commande de démonstration « en route » avec le livreur de démonstration :
-- colis remis au livreur, livraison démarrée, photo de remise déjà prise.
\set ON_ERROR_STOP on
alter table public.orders disable trigger user;
alter table public.order_groups disable trigger user;
alter table public.order_packages disable trigger user;

create temporary table t_cmd as
select o.id as order_id
from public.orders o
where o.customer_id = (select id from auth.users where email = 'awa.demo@marketplace.test')
order by o.created_at desc limit 1;

-- Un colis par sous-commande (au cas où la commande n'en a pas encore).
insert into public.order_packages(order_group_id, status)
select og.id, 'CREATED' from public.order_groups og
where og.order_id = (select order_id from t_cmd)
  and not exists (select 1 from public.order_packages op where op.order_group_id = og.id);

update public.orders set status = 'IN_TRANSIT', updated_at = now() where id = (select order_id from t_cmd);
update public.order_groups set status = 'IN_TRANSIT' where order_id = (select order_id from t_cmd);
update public.order_packages op set status = 'IN_TRANSIT', picked_up_at = now(), updated_at = now()
  from public.order_groups og
 where op.order_group_id = og.id and og.order_id = (select order_id from t_cmd);

insert into public.delivery_assignments(package_id, courier_id, status, assigned_at, accepted_at)
select op.id, (select id from auth.users where email = 'livreur.demo@marketplace.test'), 'IN_TRANSIT', now(), now()
  from public.order_packages op join public.order_groups og on og.id = op.order_group_id
 where og.order_id = (select order_id from t_cmd);

insert into public.delivery_evidence(package_id, assignment_id, courier_id, evidence_type, media_type, storage_path)
select da.package_id, da.id, da.courier_id, 'DELIVERY', 'IMAGE', 'demo/remise-' || da.package_id || '.jpg'
  from public.delivery_assignments da
  join public.order_packages op on op.id = da.package_id
  join public.order_groups og on og.id = op.order_group_id
 where og.order_id = (select order_id from t_cmd);

alter table public.orders enable trigger user;
alter table public.order_groups enable trigger user;
alter table public.order_packages enable trigger user;

select og.order_id, op.id as package_id, op.status
  from public.order_packages op join public.order_groups og on og.id = op.order_group_id
 where og.order_id = (select order_id from t_cmd);
