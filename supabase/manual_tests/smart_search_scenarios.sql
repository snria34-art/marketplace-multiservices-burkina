-- Scénarios de la recherche intelligente et du retrait des produits périmés.
-- Base de test : voir le jeu de données dans le commit (search_test).
\set ON_ERROR_STOP 1
create temp table results(n int, label text, ok boolean, got text);
grant all on results to anon;
set role anon;
insert into results select 1,'telephone sans accent trouve Téléphone', count(*)>=1, string_agg(name,' | ') from public.search_products('telephone') ;
insert into results select 2,'mots dans le désordre (25 riz parfume)', count(*)=1 and min(name)='Riz parfumé 25 kg', string_agg(name,' | ') from public.search_products('25 riz parfume');
insert into results select 3,'majuscules (RIZ) : 2 actifs, brouillon exclu', count(*)=2, string_agg(name,' | ') from public.search_products('RIZ');
insert into results select 4,'nom de boutique (electro)', count(*)=2, string_agg(name,' | ') from public.search_products('electro');
insert into results select 5,'description (batterie)', count(*)=1, string_agg(name,' | ') from public.search_products('batterie');
insert into results select 6,'mot absent → rien', count(*)=0, string_agg(name,' | ') from public.search_products('riz ordinateur');
insert into results select 7,'vide → rien', count(*)=0, '' from public.search_products('   ');
insert into results select 8,'jokers neutralisés (%)', count(*)=0, string_agg(name,' | ') from public.search_products('%');
insert into results select 9,'nom avant description : Téléphone avant Chargeur', (array_agg(name))[1]='Téléphone simple double SIM', string_agg(name,' | ') from public.search_products('telephone');
insert into results select 10,'périmé masqué, frais visible', count(*)=1 and min(name)='Yaourt frais', string_agg(name,' | ') from public.search_products('yaourt');
insert into results select 11,'limite respectée', count(*)=1, '' from public.search_products('riz', null, 1, 0);
insert into results select 12,'pagination (offset 1)', count(*)=1, string_agg(name,' | ') from public.search_products('riz', null, 1, 1);
reset role;
insert into results select 13,'expire_products retire 1 produit', private.expire_products()=1, '';
insert into results select 14,'yaourt périmé désormais INACTIVE', (select status::text from public.products where name='Yaourt périmé')='INACTIVE', '';
insert into results select 15,'2e passage : rien à retirer', private.expire_products()=0, '';
insert into results select 16,'anon ne peut pas lancer expire_products', not has_function_privilege('anon','private.expire_products()','EXECUTE'), '';
select n, case when ok then 'OK ' else 'ÉCHEC' end, label, got from results order by n;
select count(*) filter (where ok) || '/' || count(*) as total from results;
