-- Exporté depuis la base en ligne (supabase_migrations.schema_migrations) le 2026-12-02.
-- Migration déjà appliquée en production mais absente du dépôt : ne pas la rejouer à la main.

-- Corrige deux fonctions livreur qui échouaient systématiquement
-- (détecté le 2 décembre 2026 par un scan des références manquantes).
--
-- 1. record_courier_location appelait extensions.st_setsrid,
--    extensions.st_makepoint et extensions.geography alors que PostGIS est
--    installé dans le schéma public : tout partage de position échouait.
--    Les appels deviennent non qualifiés ; le search_path de la fonction
--    (pg_catalog, extensions, public) les résout aujourd'hui dans public et
--    après un éventuel déplacement de PostGIS vers extensions (AUD-01).
--
-- 2. assign_package_to_courier vérifiait le livreur dans
--    public.delivery_drivers, table inexistante : aucune affectation
--    n'était possible. Un livreur est un profil ACTIVE portant le rôle
--    COURIER dans public.user_roles (comme private.has_role('COURIER')), et
--    delivery_assignments.courier_id référence profiles(id).
--
-- Corps, signatures, SECURITY DEFINER, search_path et droits EXECUTE sont
-- conservés (CREATE OR REPLACE ne modifie pas les ACL).

do $fix$
declare
  v_def text;
  v_new text;
begin
  v_def := pg_catalog.pg_get_functiondef(
    'public.record_courier_location(double precision,double precision,numeric)'::regprocedure);
  v_new := pg_catalog.replace(v_def, 'extensions.st_setsrid(', 'st_setsrid(');
  v_new := pg_catalog.replace(v_new, 'extensions.st_makepoint(', 'st_makepoint(');
  v_new := pg_catalog.replace(v_new, '::extensions.geography', '::geography');
  if v_new like '%extensions.st_%' or v_new like '%extensions.geography%' then
    raise exception 'record_courier_location_fix_incomplete';
  end if;
  if v_new <> v_def then
    execute v_new;
  end if;

  v_def := pg_catalog.pg_get_functiondef(
    'public.assign_package_to_courier(uuid,uuid)'::regprocedure);
  v_new := pg_catalog.regexp_replace(
    v_def,
    'select\s+1\s+from\s+public\.delivery_drivers\s+where\s+id\s*=\s*p_courier_id\s+and\s+active\s*=\s*true',
    'select 1
    from public.profiles pr
    join public.user_roles ur
      on ur.user_id = pr.id and ur.role = ''COURIER''::public.user_role
    where pr.id = p_courier_id
      and pr.status = ''ACTIVE''::public.account_status',
    'i'
  );
  if v_new like '%delivery_drivers%' then
    raise exception 'assign_package_to_courier_fix_incomplete';
  end if;
  if v_new <> v_def then
    execute v_new;
  end if;
end;
$fix$;
;
