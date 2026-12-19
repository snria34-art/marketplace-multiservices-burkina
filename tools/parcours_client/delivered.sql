-- BASE LOCALE DE CAPTURES UNIQUEMENT : fait passer la commande de démonstration
-- à « livrée » pour montrer l'écran d'avis client.
\set ON_ERROR_STOP off
update public.order_groups set status = 'DELIVERED'
 where order_id in (select id from public.orders where customer_id = '10000000-0000-4000-8000-000000000001');
update public.orders set status = 'DELIVERED', delivered_at = now()
 where customer_id = '10000000-0000-4000-8000-000000000001';
update public.orders set status = 'DELIVERED'
 where customer_id = '10000000-0000-4000-8000-000000000001';
select id, status from public.orders where customer_id = '10000000-0000-4000-8000-000000000001';
