\set ON_ERROR_STOP 0
\set A '00000000-0000-0000-0000-00000000000a'
\set B '00000000-0000-0000-0000-00000000000b'
\set RIZ1 '30000000-0000-0000-0000-000000000001'
\set RIZ2 '30000000-0000-0000-0000-000000000002'
\set TEL '30000000-0000-0000-0000-000000000004'
\set DRAFT '30000000-0000-0000-0000-000000000009'
create temp table results(n int, label text, ok boolean, got text);
grant all on results to anon, authenticated;
create function pg_temp.buy(cust uuid, prod uuid, qty int, st public.order_status, age interval) returns void language plpgsql as $$
declare o uuid; g uuid; begin
 insert into public.orders(customer_id,status,created_at) values (cust,st,now()-age) returning id into o;
 insert into public.order_groups(order_id,status,created_at) values (o,st,now()-age) returning id into g;
 insert into public.order_items(order_group_id,product_id,quantity) values (g,prod,qty); end $$;
-- A achète 2 fois le riz (client fidèle), B 1 fois ; une commande annulée et une non payée ne comptent pas.
select pg_temp.buy(:'A', :'RIZ1', 3, 'DELIVERED', '20 days');
select pg_temp.buy(:'A', :'RIZ1', 2, 'PAID', '1 day');
select pg_temp.buy(:'B', :'RIZ1', 1, 'CONFIRMED', '2 days');
select pg_temp.buy(:'B', :'RIZ1', 50, 'CANCELLED', '1 day');
select pg_temp.buy(:'B', :'RIZ1', 40, 'PENDING_PAYMENT', '1 day');
select pg_temp.buy(:'B', :'TEL', 1, 'DELIVERED', '30 days');
insert into public.reviews(customer_id,product_id,rating,status) values (:'A',:'RIZ1',5,'PUBLISHED'),(:'B',:'RIZ1',4,'PUBLISHED'),(:'B',:'RIZ1',1,'HIDDEN');
insert into results select 1,'calcul : une ligne par produit actif', private.refresh_product_sales_stats() = 6, '';
insert into results select 2,'ventes totales riz = 6 (annulée et non payée exclues)', sold_total = 6, sold_total::text from public.product_sales_stats where product_id = :'RIZ1';
insert into results select 3,'ventes 7 jours riz = 3', sold_7d = 3, sold_7d::text from public.product_sales_stats where product_id = :'RIZ1';
insert into results select 4,'1 client fidèle (A)', repeat_buyers = 1, repeat_buyers::text from public.product_sales_stats where product_id = :'RIZ1';
insert into results select 5,'avis publiés seulement : 2, moyenne 4.5', reviews_count = 2 and rating_avg = 4.5, reviews_count||' / '||rating_avg from public.product_sales_stats where product_id = :'RIZ1';
insert into results select 6,'brouillon absent des stats', count(*) = 0, '' from public.product_sales_stats where product_id = :'DRAFT';
set role anon;
insert into results select 7,'Top ventes : riz parfumé en tête', (array_agg(name))[1] = 'Riz parfumé 25 kg', string_agg(name,' | ') from public.top_products();
insert into results select 8,'Top ventes par catégorie', count(*) = 3, string_agg(name,' | ') from public.top_products(array['c0000000-0000-0000-0000-00000000000a']::uuid[]);
insert into results select 9,'visiteur lit les stats publiques', count(*) = 6, '' from public.product_sales_stats;
insert into results select 10,'preuve sociale riz : 6 vendus, 2 avis, n°1 catégorie', (public.product_social_proof(:'RIZ1')->>'sold_total')::int = 6 and (public.product_social_proof(:'RIZ1')->>'category_rank')::int = 1, public.product_social_proof(:'RIZ1')::text;
insert into results select 11,'brouillon : pas de preuve sociale', public.product_social_proof(:'DRAFT') is null, '';
insert into results select 12,'visiteur ne peut pas lancer le calcul', not has_function_privilege('anon','private.refresh_product_sales_stats()','EXECUTE'), '';
insert into results select 13,'visiteur ne peut pas modifier les stats', not has_table_privilege('anon','public.product_sales_stats','UPDATE'), '';
reset role;
insert into results select 14,'recalcul idempotent', private.refresh_product_sales_stats() = 6, '';
select n, case when ok then 'OK' else 'ÉCHEC' end r, label, got from results order by n;
select count(*) filter (where ok)||'/'||count(*) total from results;
