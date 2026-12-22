-- Scénarios : vus récemment, recommandations, recherches, baisse de prix,
-- questions-réponses. Base de test « disc_test » (schéma minimal, voir commit).
\set ON_ERROR_STOP 0
\set A '00000000-0000-0000-0000-00000000000a'
\set B '00000000-0000-0000-0000-00000000000b'
\set C '00000000-0000-0000-0000-00000000000c'
\set D '00000000-0000-0000-0000-00000000000d'
\set SELLER '00000000-0000-0000-0000-0000000000f1'
\set RIZ1 '30000000-0000-0000-0000-000000000001'
\set RIZ2 '30000000-0000-0000-0000-000000000002'
\set RIZ3 '30000000-0000-0000-0000-000000000003'
\set TEL '30000000-0000-0000-0000-000000000004'
\set DRAFT '30000000-0000-0000-0000-000000000009'
create temp table results(n int, label text, ok boolean, got text);
grant all on results to anon, authenticated;
grant select on public.notifications to authenticated; -- lecture directe pour les vérifications du test
create function pg_temp.err(sql text) returns text language plpgsql as $$
begin execute sql; return 'aucune erreur'; exception when others then return sqlerrm; end $$;

-- 1. Vus récemment
set role authenticated; set test.uid = :'A';
select public.record_product_view(:'RIZ1');
select pg_sleep(0.01); select public.record_product_view(:'TEL');
select pg_sleep(0.01); select public.record_product_view(:'RIZ1');
select public.record_product_view(:'DRAFT');
insert into results select 1, 'vus récemment : le plus récent en premier, brouillon masqué',
  (array_agg(name))[1] = 'Riz parfumé 25 kg' and count(*) = 2, string_agg(name, ' | ')
  from public.my_recent_products();
insert into results select 2, 'compteur de vues incrémenté', (select view_count from public.product_views where user_id = :'A' and product_id = :'RIZ1') = 2, '';
set test.uid = :'B';
insert into results select 3, 'B ne voit pas l''historique de A', count(*) = 0, '' from public.my_recent_products();
insert into results select 4, 'B ne lit pas la table de A', count(*) = 0, '' from public.product_views;
reset role; set role anon; set test.uid = '';
insert into results select 5, 'visiteur : enregistrement ignoré sans erreur', pg_temp.err('select public.record_product_view(''30000000-0000-0000-0000-000000000001'')') like '%permission%', '';

-- 2. Recommandations
insert into results select 6, 'similaires à Riz parfumé : autres riz d''abord, pas lui-même, pas le brouillon',
  (array_agg(name))[1:2] <@ array['Riz local 50 kg','Riz brisé 25 kg'] and not ('Riz parfumé 25 kg' = any(array_agg(name))) and not ('Riz brouillon' = any(array_agg(name))),
  string_agg(name, ' | ') from public.recommended_products(:'RIZ1');
insert into results select 7, 'prix proche : Riz brisé (12 000) avant Riz local (27 500)',
  (array_agg(name))[1] = 'Riz brisé 25 kg', string_agg(name, ' | ') from public.recommended_products(:'RIZ1');
insert into results select 8, 'visiteur « pour vous » : plus récent d''abord', (array_agg(name))[1] = 'Chargeur', string_agg(name, ' | ') from public.recommended_products();
reset role; set role authenticated; set test.uid = :'C';
select public.record_product_view(:'RIZ3');
insert into results select 9, 'pour vous de C (a vu du riz) : riz d''abord', (array_agg(name))[1] like 'Riz%', string_agg(name, ' | ') from public.recommended_products();
insert into results select 10, 'pagination', count(*) = 2, '' from public.recommended_products(null, 2, 1);

-- 3. Recherches
set test.uid = :'A'; select public.log_search('  Riz   25kg '); select public.log_search('Téléphone');
select pg_sleep(0.01); select public.log_search('riz 25KG');
insert into results select 11, 'recherches récentes : dédoublonnées, la plus récente d''abord',
  public.my_recent_searches() = array['riz 25KG','Téléphone'], array_to_string(public.my_recent_searches(), ' | ');
set test.uid = :'B'; select public.log_search('telephone'); set test.uid = :'C'; select public.log_search('TELEPHONE');
insert into results select 12, 'populaires : « téléphone » (3 comptes) oui, « riz » (1 compte) non',
  array_length(public.popular_searches(), 1) = 1, array_to_string(public.popular_searches(), ' | ');
set test.uid = :'A'; select public.clear_my_searches('telephone');
insert into results select 13, 'effacer une recherche', public.my_recent_searches() = array['riz 25KG'], array_to_string(public.my_recent_searches(), ' | ');
select public.clear_my_searches();
insert into results select 14, 'tout effacer', cardinality(public.my_recent_searches()) = 0, '';
insert into results select 15, 'lecture directe de l''historique interdite', pg_temp.err('select * from public.search_queries') like '%permission%', '';

-- 4. Baisse de prix
reset role; set test.uid = '';
insert into public.product_favorites(product_id, user_id) values (:'RIZ1', :'A'), (:'RIZ1', :'B');
update public.products set price = 15000 where id = :'RIZ1';
insert into results select 16, 'baisse de prix : 2 favoris notifiés', count(*) = 2, min(body) from public.notifications where type = 'price_drop';
update public.products set price = 14000 where id = :'RIZ1';
insert into results select 17, 'pas de 2e alerte le même jour', count(*) = 2, '' from public.notifications where type = 'price_drop';
update public.products set price = 20000 where id = :'RIZ2';
insert into results select 18, 'hausse ou produit non favori : rien', count(*) = 2, '' from public.notifications where type = 'price_drop';

-- 5. Questions-réponses
set role authenticated; set test.uid = :'A';
select public.ask_product_question(:'RIZ1', 'Livrez-vous à Bobo-Dioulasso ?') as q1 \gset
insert into results select 19, 'question posée, vendeur notifié', count(*) = 1, '' from public.notifications where type = 'product_question' and user_id = :'SELLER';
insert into results select 20, 'question trop courte refusée', pg_temp.err('select public.ask_product_question(''30000000-0000-0000-0000-000000000001'', ''ok'')') like '%too_short%', '';
insert into results select 21, 'produit brouillon refusé', pg_temp.err('select public.ask_product_question(''30000000-0000-0000-0000-000000000009'', ''Disponible ?'')') like '%product_not_found%', '';
insert into results select 22, 'A voit sa question en attente (mine)', (public.product_questions(:'RIZ1')->0->>'mine')::boolean, '';
set test.uid = :'B';
insert into results select 23, 'B ne voit pas la question sans réponse', jsonb_array_length(public.product_questions(:'RIZ1')) = 0, '';
insert into results select 24, 'B ne peut pas répondre', pg_temp.err(format('select public.answer_product_question(%L, %L)', :'q1', 'Oui bien sûr')) like '%not_allowed%', pg_temp.err(format('select public.answer_product_question(%L, %L)', :'q1', 'Oui bien sûr'));
set test.uid = :'SELLER';
insert into results select 25, 'vendeur : 1 question en attente', jsonb_array_length(public.seller_product_questions()) = 1, public.seller_product_questions()::text;
select public.answer_product_question(:'q1', 'Oui, sous 48 h.');
insert into results select 26, 'réponse : acheteur notifié', count(*) = 1, '' from public.notifications where type = 'product_answer' and user_id = :'A';
insert into results select 27, 'plus rien en attente chez le vendeur', jsonb_array_length(public.seller_product_questions()) = 0, '';
reset role; set role anon; set test.uid = '';
insert into results select 28, 'visiteur voit la question répondue, sans identité', jsonb_array_length(public.product_questions(:'RIZ1')) = 1 and not (public.product_questions(:'RIZ1')->0 ? 'user_id'), public.product_questions(:'RIZ1')->0->>'answer';
insert into results select 29, 'visiteur ne peut pas poser de question', pg_temp.err(format('select public.ask_product_question(%L, %L)', :'RIZ1', 'Question anonyme')) like '%permission%', '';
reset role; set role authenticated; set test.uid = :'D'; set test.admin = '1';
select public.admin_hide_product_question(:'q1');
reset role; set role anon; set test.uid = ''; set test.admin = '';
insert into results select 30, 'question masquée par l''admin', jsonb_array_length(public.product_questions(:'RIZ1')) = 0, '';
reset role;

select n, case when ok then 'OK' else 'ÉCHEC' end as r, label, got from results order by n;
select count(*) filter (where ok) || '/' || count(*) as total from results;
