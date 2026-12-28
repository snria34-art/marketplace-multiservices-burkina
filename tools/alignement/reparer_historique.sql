-- Réparation de l'historique des migrations de la base en ligne
-- (table supabase_migrations.schema_migrations, rien d'autre).
--
-- Ne touche ni aux tables de l'application, ni aux données, ni aux fonctions :
-- seule la liste « quelles migrations sont appliquées » est réécrite pour
-- porter les mêmes numéros que les fichiers du dépôt.
--
--  * Migrations appliquées en plusieurs morceaux (_p1, _p2…) : regroupées en
--    une ligne au numéro du fichier, avec tous leurs textes dans l'ordre.
--  * Migrations appliquées sous un autre numéro que leur fichier : renumérotées.
--  * client_errors_alerts_courier_photos : rattachée à
--    app_safety_switches_and_fee_mode (le fichier du dépôt contient les deux).
--  * rattrapage_base_en_ligne : ajoutée à l'historique sans être exécutée,
--    car tout ce qu'elle contient existe déjà en ligne.
--
-- Tout se fait dans une seule transaction, avec une copie de l'historique dans
-- private.schema_migrations_avant_alignement. À la fin, l'historique doit
-- contenir exactement les 515 numéros des fichiers du dépôt, sinon tout est
-- annulé.

begin;

create table private.schema_migrations_avant_alignement as
  select * from supabase_migrations.schema_migrations;
revoke all on private.schema_migrations_avant_alignement from public, anon, authenticated;

create temp table depot(version text primary key, name text not null) on commit drop;
insert into depot(version, name) values
    ('20261209162527', 'courier_map_coordinates'),
    ('20261209170115', 'bf_geo_snapshot_courier_contact'),
    ('20261209170410', 'order_route_points'),
    ('20261209180307', 'courier_availability_issues_distance'),
    ('20261209181650', 'admin_delivery_incidents'),
    ('20261209182722', 'courier_ratings'),
    ('20261209184106', 'courier_mission_places'),
    ('20261209185302', 'one_active_assignment_per_package'),
    ('20261209185846', 'role_delivery_chief'),
    ('20261209190131', 'delivery_companies_part1'),
    ('20261209190203', 'delivery_companies_part2'),
    ('20261209190300', 'delivery_companies_admin_notify_fix'),
    ('20261209192900', 'company_tariff'),
    ('20261209193500', 'ai_agents'),
    ('20261209195000', 'finance_owner_only'),
    ('20261209201500', 'checkout_keeps_sector_and_cleanup'),
    ('20261209202430', 'unpaid_order_expiry_address_photos'),
    ('20261209203837', 'app_safety_switches_and_fee_mode'),
    ('20261209230950', 'regroupement_categories_onglets_accueil'),
    ('20261210094148', 'finance_proprietaire_seul_et_telephones_boutique_masques'),
    ('20261210094203', 'interrupteurs_de_fonctions'),
    ('20261210094204', 'espace_proprietaire_apercu'),
    ('20261210095546', 'points_relais'),
    ('20261210100818', 'confiance_boutique'),
    ('20261210101032', 'centre_aide'),
    ('20261210101505', 'termes_interdits_produits'),
    ('20261210101650', 'cod_refus_repetes'),
    ('20261210101805', 'index_fraud_events_reviewed_by'),
    ('20261210105118', 'prix_livraison_proprietaire'),
    ('20261210120747', 'echantillons_et_revendeurs'),
    ('20261210122547', 'supprimer_index_en_double'),
    ('20261210124234', 'retour_sept_jours'),
    ('20261210130023', 'forfait_vendeur_pourcentage_ou_mensuel'),
    ('20261210135336', 'cash_livreurs_retard_24h'),
    ('20261210140816', 'sanctions_vendeurs_et_delais_litiges'),
    ('20261211042715', 'budget_habituel_client'),
    ('20261211050707', 'recherche_tri_prix_melange_similaires'),
    ('20261211052232', 'confirmation_commande_paiement_livraison'),
    ('20261211132000', 'commandes_a_payer_a_la_livraison'),
    ('20261211133001', 'vendeur_commandes_paiement_livraison'),
    ('20261211203258', 'blocage_retrait_cod_non_remis'),
    ('20261212143224', 'bf_quartiers_secteurs_manquants'),
    ('20261213170046', 'bf_regions_reforme_2025'),
    ('20261213202824', 'admin_partner_directory'),
    ('20261213202834', 'bf_geo_read_grants'),
    ('20261214162145', 'restaurant_meal_plans'),
    ('20261215084702', 'restaurant_meal_plans_fixes'),
    ('20261215084725', 'restore_security_definer_search_path'),
    ('20261215090730', 'security_hardening_policies_and_execute'),
    ('20261215090849', 'security_hardening_snapshot_execute'),
    ('20261215093121', 'admin_moderation_read_functions'),
    ('20261216141903', 'securite_avatars_liste_privee'),
    ('20261216141904', 'securite_points_relais_operateur'),
    ('20261216141935', 'securite_spatial_ref_sys_revocations'),
    ('20261217191305', 'profiles_limit_client_update_columns'),
    ('20261217204252', 'group_buy_cash_on_delivery'),
    ('20261218010000', 'product_page_detail_gallery_and_review_tags'),
    ('20261219170000', 'avis_reserves_aux_acheteurs'),
    ('20261219190000', 'accueil_visiteurs_sans_compte'),
    ('20261219230000', 'livraison_code_qr_usage_unique'),
    ('20261220040000', 'photos_exemple_mention_centree'),
    ('20261220100000', 'effacement_donnees_clients_6_mois'),
    ('20261222100000', 'livreur_alertes_gains_livraison_ratee'),
    ('20261222110000', 'livreur_especes_zone_vehicule'),
    ('20261222130000', 'livraison_qui_paie_missions'),
    ('20261222140000', 'agents_de_transport'),
    ('20261222150000', 'securite_acces_renforcee'),
    ('20261222160000', 'bf_secteurs_41_villes'),
    ('20261222180000', 'categories_par_boutique'),
    ('20261222190000', 'categories_poids_failles'),
    ('20261222200000', 'achat_groupe_qui_paie'),
    ('20261222203000', 'agent_paiement_a_la_livraison'),
    ('20261222234500', 'coupons_page_fetes'),
    ('20261223021500', 'agent_notifications_recentes'),
    ('20261223231500', 'robes_demo'),
    ('20261224000000', 'agents_achat_marche'),
    ('20261225000000', 'bugs_a_z'),
    ('20261225130000', 'reglages_achats_groupes'),
    ('20261225200000', 'commandes_jamais_bloquees'),
    ('20261225201000', 'panier_total_clair'),
    ('20261225202000', 'suivi_et_articles_vendeur'),
    ('20261225203000', 'relais_et_remise_avec_code'),
    ('20261226150000', 'analyse_a_z_corrections'),
    ('20261226200000', 'retour_colis_entreprise'),
    ('20261226210000', 'articles_archiver_categorie'),
    ('20261226211000', 'coupons_relais_modifiables'),
    ('20261226212000', 'retraits_et_heure_livraison'),
    ('20261227090000', 'une_famille_par_boutique'),
    ('20261227100000', 'famille_sortie_archives'),
    ('20261227110000', 'retours_traites'),
    ('20261227111000', 'prix_promos_et_commandes'),
    ('20261227112000', 'version_minimale'),
    ('20261227120000', 'cod_annulation_reverifiee'),
    ('20261227130000', 'poids_dans_les_commandes'),
    ('20261227131000', 'petits_defauts'),
    ('20261227140000', 'relecture_du_code'),
    ('20261227150000', 'paiement_mobile'),
    ('20261227160000', 'livraison_identite_verifiee'),
    ('20261228190000', 'achat_une_etape'),
    ('20261228200000', 'lot1_argent');

create temp table ligne on commit drop as
  select m.version, m.name, m.statements, m.created_by, d.version as cible
  from supabase_migrations.schema_migrations m
  join depot d on d.name = case
      when m.name = 'client_errors_alerts_courier_photos' then 'app_safety_switches_and_fee_mode'
      else regexp_replace(m.name, '_p[0-9]+$', '')
    end
  where m.version >= '20261209000000';

do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations where version >= '20261209000000')
     <> (select count(*) from ligne) then
    raise exception 'une migration en ligne n''a pas de fichier correspondant';
  end if;
  if exists (select 1 from depot d where not exists (select 1 from ligne l where l.cible = d.version)) then
    raise exception 'un fichier du dépôt n''a pas de migration correspondante en ligne';
  end if;
end
$$;

delete from supabase_migrations.schema_migrations m
using ligne l
where m.version = l.version;

insert into supabase_migrations.schema_migrations(version, name, statements, created_by)
select l.cible,
       d.name,
       (select array_agg(s order by l2.version, o)
          from ligne l2, unnest(l2.statements) with ordinality as u(s, o)
         where l2.cible = l.cible),
       min(l.created_by)
from ligne l
join depot d on d.version = l.cible
group by l.cible, d.name;

insert into supabase_migrations.schema_migrations(version, name, statements, created_by)
values ('20261228210000', 'rattrapage_base_en_ligne', array[$rattrapage$-- Rattrapage : trois changements faits directement sur la base en ligne, sans
-- migration. Avec ce fichier, une base refaite depuis le dépôt est identique à
-- la base en ligne (même empreinte : tables, colonnes, contraintes, index,
-- règles d'accès, droits, déclencheurs, fonctions).
-- Sur la base en ligne, ce fichier ne change rien : tout y existe déjà.

-- 1) admin_run_agent : colonnes préfixées par la table (g.code, g.name,
--    g.finance, g.sort) dans la boucle de l'orchestrateur, comme en ligne.
create or replace function public.admin_run_agent(p_code text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'pg_catalog', 'public'
as $function$
declare a public.ai_agents; v_owner boolean; r jsonb; c record; v_id uuid;
        v_all jsonb := '[]'::jsonb; v_alerts int := 0; v_orders bigint; v_revenue numeric;
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'admin_required' using errcode = '42501'; end if;
  v_owner := private.is_owner();
  select * into a from public.ai_agents where code = upper(coalesce(p_code, ''));
  if a.code is null then raise exception 'agent_not_found'; end if;
  if a.finance and not v_owner then raise exception 'owner_only' using errcode = '42501'; end if;

  if a.code = 'ORCHESTRATEUR' then
    for c in select g.code, g.name, g.finance from public.ai_agents g where g.code <> 'ORCHESTRATEUR' order by g.sort loop
      if c.finance and not v_owner then continue; end if;
      r := private.agent_eval(c.code);
      insert into public.ai_agent_runs(agent_code, status, summary, findings, finance, run_by)
      values (c.code, r->>'status', r->>'summary', r->'findings', c.finance, (select auth.uid()));
      if r->>'status' = 'ALERT' then
        v_alerts := v_alerts + 1;
        v_all := v_all || jsonb_build_array(jsonb_build_object('title', c.name || ' : ' || (r->>'summary'),
                                                              'count', jsonb_array_length(r->'findings')));
      end if;
    end loop;
    select count(*) into v_orders from public.orders
     where created_at >= date_trunc('day', now() - interval '1 day') and created_at < date_trunc('day', now());
    v_all := v_all || jsonb_build_array(jsonb_build_object('title', 'Commandes de la veille', 'count', v_orders));
    if v_owner then
      select coalesce(sum(total), 0) into v_revenue from public.orders
       where status::text not in ('PENDING_PAYMENT','CANCELLED','REFUNDED')
         and created_at >= date_trunc('day', now() - interval '1 day') and created_at < date_trunc('day', now());
      v_all := v_all || jsonb_build_array(jsonb_build_object('title', 'Chiffre d''affaires de la veille (FCFA)', 'count', round(v_revenue)));
    end if;
    r := jsonb_build_object('status', case when v_alerts = 0 then 'OK' else 'ALERT' end,
      'summary', case when v_alerts = 0 then 'Rien à signaler.' else v_alerts || ' agent(s) signalent des points à vérifier.' end,
      'findings', v_all);
  else
    r := private.agent_eval(a.code);
  end if;

  insert into public.ai_agent_runs(agent_code, status, summary, findings, finance, run_by)
  values (a.code, r->>'status', r->>'summary', r->'findings', a.finance, (select auth.uid()))
  returning id into v_id;
  return r || jsonb_build_object('id', v_id, 'agent', a.code);
end $function$;

-- 2) et 3) Index sur deux clés étrangères, créés en ligne pour les jointures.
create index if not exists idx_work_sessions_seller on public.work_sessions using btree (seller_id);
create index if not exists idx_company_orders_created_by on public.company_delivery_orders using btree (created_by);
$rattrapage$], null);

do $$
declare
  v_attendu text[] := array['20260921062008','20260921062021','20260921062038','20260921070602','20260921070626','20260921070704','20260921070731','20260921070800','20260921070812','20260921070826','20260921070855','20260921070904','20260921075610','20260921075645','20260921075833','20260921075846','20260921075858','20260921075910','20260921080155','20260921080203','20260921080216','20260921080228','20260921080237','20260921080245','20260921080251','20260921080259','20260921080321','20260921080332','20260921080340','20260921080421','20260921080446','20260921080510','20260921080528','20260921080608','20260921080625','20260921080633','20260921080821','20260921080838','20260921080849','20260921080918','20260921081017','20260921081024','20260921081250','20260921081306','20260921081316','20260921081447','20260921081452','20260921081500','20260921081643','20260921081734','20260921081745','20260921081755','20260921082056','20260921082110','20260921082131','20260921082149','20260921082240','20260921082633','20260921082645','20260921082711','20260921082730','20260921082742','20260921082838','20260921083003','20260921083125','20260921083136','20260921083152','20260921083209','20260921083356','20260921083415','20260921083424','20260921083456','20260921083527','20260921083638','20260921083650','20260921083706','20260921083720','20260921083906','20260921083915','20260921084009','20260921084027','20260921084412','20260921084442','20260921084454','20260921084527','20260921084637','20260921084649','20260921084802','20260921084810','20260921084949','20260921084959','20260921085013','20260921085030','20260921085212','20260921085223','20260921085231','20260921085251','20260921085803','20260921085824','20260921175523','20260921182426','20260921182442','20260921185308','20260921190558','20260921191734','20260921194100','20260921194258','20260921194344','20260921194428','20260921194507','20260921195015','20260921195049','20260921195336','20260921195924','20260921200005','20260921201057','20260921201104','20260921201348','20260921201402','20260921201501','20260921201831','20260921201948','20260921202658','20260921202728','20260921202754','20260921202809','20260921202914','20260921204719','20260921205039','20260921205521','20260921210203','20260921210246','20260921210259','20260921210516','20260921210716','20260921210839','20260921210849','20260921210947','20260921211030','20260921211111','20260921211222','20260921211231','20260921211448','20260921211519','20260921212254','20260921212500','20260921212611','20260921212651','20260921212748','20260921212802','20260921213207','20260921213230','20260921213244','20260921213506','20260921213546','20260921213709','20260921213909','20260921214232','20260921214420','20260921215030','20260921221035','20260921221302','20260921222227','20260921222251','20260921223113','20260921223238','20260921223416','20260921223927','20260921223942','20260921224022','20260921224053','20260921224319','20260921224517','20260921224846','20260924010051','20260924010113','20260924010215','20260924010247','20260924010513','20260924010627','20260924010741','20260924010845','20260924010953','20260924011020','20260924011049','20260924011251','20260924011343','20260924011453','20260924011537','20260924011632','20260924011752','20260924011837','20260924011907','20260924011943','20260924012043','20260924012113','20260924012139','20260924012218','20260924012249','20260924012309','20260924012549','20260924012655','20260924012715','20260924012852','20260924141837','20260924145822','20260924150723','20260924152558','20260924153531','20260924153559','20260924153851','20260924154147','20260924154602','20260924155018','20260924155223','20260924155908','20260924160012','20260924160050','20260924160206','20260924160226','20260924160300','20260924160400','20260924161113','20260924161216','20260924161310','20260924161411','20260924161533','20260924162700','20260924162813','20260924163151','20260924163354','20260924163409','20260924163505','20260924165459','20260924170119','20260924170634','20260924171005','20260924171157','20260924171253','20260924171331','20260924171405','20261011012030','20261011012043','20261103202446','20261103202503','20261103202542','20261103202630','20261103202645','20261103202714','20261103202733','20261103202753','20261103202838','20261103202847','20261103202939','20261103203001','20261103203035','20261103203046','20261103203136','20261103203650','20261103204352','20261103204857','20261103211034','20261103211142','20261103211236','20261103211258','20261103211349','20261103213823','20261103213852','20261103213924','20261103213933','20261103214043','20261103214122','20261103214312','20261103214404','20261103214426','20261103214440','20261103214525','20261103214621','20261103214643','20261103215010','20261103215027','20261103215059','20261103215141','20261103215223','20261103215304','20261103215413','20261103215450','20261103215604','20261103215821','20261103215825','20261103220142','20261103220248','20261103220334','20261103220425','20261103220457','20261103220502','20261103220526','20261103220618','20261103220710','20261103220723','20261103222252','20261103222507','20261103222537','20261103222600','20261103222712','20261103222748','20261103222821','20261104020500','20261105184635','20261105184743','20261105192629','20261105193040','20261105193330','20261105193436','20261105193607','20261105193703','20261105193940','20261105194019','20261105194137','20261105194234','20261105194405','20261105194532','20261106195420','20261106200419','20261106201034','20261106201211','20261106201627','20261106201705','20261106203915','20261106204520','20261106205236','20261106220518','20261106220850','20261106235154','20261106235226','20261106235601','20261106235956','20261107000545','20261107001051','20261107001842','20261107002105','20261107002124','20261107002316','20261107002512','20261107004702','20261107005325','20261107005637','20261115190000','20261115191336','20261118183000','20261118194500','20261118203000','20261118212000','20261120190000','20261120210000','20261120223000','20261202094849','20261202112806','20261202114149','20261202114801','20261202114951','20261202115003','20261202115514','20261202115739','20261202182330','20261202183856','20261202184003','20261202184019','20261202184310','20261202191252','20261202191636','20261202191841','20261202192025','20261202192112','20261202211105','20261202211129','20261202211149','20261202212537','20261202213545','20261202215856','20261202220319','20261202222401','20261202222807','20261202224311','20261202231057','20261202231148','20261202231200','20261203094749','20261203095340','20261203100747','20261203101814','20261203200431','20261203200522','20261203200726','20261203204739','20261203211818','20261203221818','20261203223316','20261203223609','20261203225615','20261203231200','20261203232230','20261203233418','20261204033913','20261204040552','20261204051753','20261204054825','20261204055838','20261204060134','20261204112902','20261204201852','20261204203542','20261204210712','20261205000556','20261209162527','20261209170115','20261209170410','20261209180307','20261209181650','20261209182722','20261209184106','20261209185302','20261209185846','20261209190131','20261209190203','20261209190300','20261209192900','20261209193500','20261209195000','20261209201500','20261209202430','20261209203837','20261209230950','20261210094148','20261210094203','20261210094204','20261210095546','20261210100818','20261210101032','20261210101505','20261210101650','20261210101805','20261210105118','20261210120747','20261210122547','20261210124234','20261210130023','20261210135336','20261210140816','20261211042715','20261211050707','20261211052232','20261211132000','20261211133001','20261211203258','20261212143224','20261213170046','20261213202824','20261213202834','20261214162145','20261215084702','20261215084725','20261215090730','20261215090849','20261215093121','20261216141903','20261216141904','20261216141935','20261217191305','20261217204252','20261218010000','20261219170000','20261219190000','20261219230000','20261220040000','20261220100000','20261222100000','20261222110000','20261222130000','20261222140000','20261222150000','20261222160000','20261222180000','20261222190000','20261222200000','20261222203000','20261222234500','20261223021500','20261223231500','20261224000000','20261225000000','20261225130000','20261225200000','20261225201000','20261225202000','20261225203000','20261226150000','20261226200000','20261226210000','20261226211000','20261226212000','20261227090000','20261227100000','20261227110000','20261227111000','20261227112000','20261227120000','20261227130000','20261227131000','20261227140000','20261227150000','20261227160000','20261228190000','20261228200000','20261228210000'];
begin
  if (select array_agg(version order by version) from supabase_migrations.schema_migrations)
     is distinct from (select array_agg(v order by v) from unnest(v_attendu) v) then
    raise exception 'l''historique ne correspond pas exactement aux fichiers du dépôt';
  end if;
end
$$;

commit;
