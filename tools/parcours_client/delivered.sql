-- BASE LOCALE DE CAPTURES UNIQUEMENT : fait passer la commande de démonstration
-- à « livrée » pour montrer l'écran d'avis client.
\set ON_ERROR_STOP off
update public.order_groups set status = 'DELIVERED'
 where order_id in (select id from public.orders where customer_id = (select id from auth.users where email = 'awa.demo@marketplace.test'));
update public.orders set status = 'DELIVERED', delivered_at = now()
 where customer_id = (select id from auth.users where email = 'awa.demo@marketplace.test');
update public.orders set status = 'DELIVERED'
 where customer_id = (select id from auth.users where email = 'awa.demo@marketplace.test');
select id, status from public.orders where customer_id = (select id from auth.users where email = 'awa.demo@marketplace.test');
