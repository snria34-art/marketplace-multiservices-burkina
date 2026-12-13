-- Exporté depuis la base en ligne (supabase_migrations.schema_migrations) le 2026-12-02.
-- Migration déjà appliquée en production mais absente du dépôt : ne pas la rejouer à la main.

-- Corrige les 12 fonctions signalées en erreur par plpgsql_check
-- (analyse statique des 214 fonctions PL/pgSQL, 2 décembre 2026).
-- Chacune échouait à l'exécution sur le chemin concerné.
--
-- search_path
--   * create_accommodation_booking, create_vehicle_rental_booking,
--     process_payment_provider_event : search_path enregistré comme UN seul
--     schéma nommé "pg_catalog, public, private, pg_temp" (guillemets en
--     trop) ; aucun type/table public n'était résolu.
--   * confirm_package_delivery, confirm_package_pickup,
--     set_order_delivery_code : digest() vient de pgcrypto, installé dans
--     le schéma extensions, absent du search_path. Retrait et livraison des
--     colis impossibles.
-- Corps
--   * get_customer_payment_status : payments.currency est char(3) alors que
--     la fonction déclare text (écran détail de commande).
--   * get_seller_client_stats : alias o utilisé hors de sa sous-requête.
--   * claim_notification_for_push : « id » ambigu avec la colonne de sortie.
--   * admin_set_marketplace_module_enabled : colonne updated_by inexistante.
--   * add_to_cart : FOR SHARE appliqué au côté nullable d'un LEFT JOIN
--     (produits à stock suivi).
--   * finalize_seller_group : ON CONFLICT sans le prédicat de l'index
--     unique partiel uq_commission_order_group.
--
-- Signatures, SECURITY DEFINER et droits EXECUTE sont conservés.

alter function public.create_accommodation_booking(uuid, date, date, integer)
  set search_path = pg_catalog, public, private, pg_temp;
alter function public.create_vehicle_rental_booking(uuid, timestamptz, timestamptz)
  set search_path = pg_catalog, public, private, pg_temp;
alter function public.process_payment_provider_event(uuid, text, text, jsonb)
  set search_path = pg_catalog, public, pg_temp;

alter function public.confirm_package_delivery(uuid, text)
  set search_path = pg_catalog, public, extensions;
alter function public.confirm_package_pickup(uuid, text)
  set search_path = pg_catalog, public, extensions;
alter function public.set_order_delivery_code(uuid, text)
  set search_path = pg_catalog, public, extensions;

do $fix$
declare
  v_fn regprocedure;
  v_def text;
  v_new text;
  v_fixes constant jsonb := jsonb_build_array(
    jsonb_build_array('public.get_customer_payment_status(uuid)',
      '    p.currency,', '    p.currency::text,'),
    jsonb_build_array('public.get_seller_client_stats()',
      'count(distinct o.customer_id)', 'count(distinct client_counts.customer_id)'),
    jsonb_build_array('public.claim_notification_for_push(uuid)',
      E'      push_error=null\n  where id=p_notification_id;',
      E'      push_error=null\n  where public.notifications.id=p_notification_id;'),
    jsonb_build_array('public.admin_set_marketplace_module_enabled(text,boolean)',
      E'      updated_by = v_user,\n', ''),
    jsonb_build_array('public.add_to_cart(uuid,integer,uuid)',
      E'      and c.status = ''ACTIVE''\n    for share;',
      E'      and c.status = ''ACTIVE''\n    for share of c;'),
    jsonb_build_array('public.finalize_seller_group(uuid,numeric)',
      'on conflict (order_group_id) do nothing',
      'on conflict (order_group_id) where order_group_id is not null do nothing')
  );
  v_fix jsonb;
begin
  for v_fix in select value from jsonb_array_elements(v_fixes)
  loop
    v_fn := (v_fix->>0)::regprocedure;
    v_def := pg_catalog.pg_get_functiondef(v_fn);
    if pg_catalog.strpos(v_def, v_fix->>2) > 0 and (v_fix->>2) <> '' then
      continue; -- déjà corrigée
    end if;
    if pg_catalog.strpos(v_def, v_fix->>1) = 0 then
      if (v_fix->>2) = '' then continue; end if; -- suppression déjà faite
      raise exception 'plpgsql_fix_pattern_not_found: %', v_fn;
    end if;
    v_new := pg_catalog.replace(v_def, v_fix->>1, v_fix->>2);
    execute v_new;
  end loop;
end;
$fix$;
;
