-- Exporté depuis la base en ligne (supabase_migrations.schema_migrations) le 2026-12-02.
-- Migration déjà appliquée en production mais absente du dépôt : ne pas la rejouer à la main.

-- Corrige les fonctions qui appellent public.is_admin(), supprimée par
-- une migration antérieure (replace_public_admin_helper_in_rls).
--
-- PL/pgSQL résout chaque appel de fonction à l'exécution de l'expression,
-- même quand une autre branche du test suffirait : toutes ces fonctions
-- échouaient donc avec « function public.is_admin() does not exist ».
-- Fonctions touchées le 2 décembre 2026 :
--   request_refund (clients : demande de remboursement)
--   open_dispute (clients : ouverture de litige)
--   transition_order_group, validate_transport_ticket, set_account_status
--
-- La correction remplace l'appel par private.is_admin(), le contrôle admin
-- utilisé partout ailleurs. Le corps, la signature, SECURITY DEFINER, le
-- search_path et les droits EXECUTE existants sont conservés (CREATE OR
-- REPLACE ne modifie pas les ACL). public.is_admin() n'est pas recréée.

do $fix$
declare
  v_fn record;
  v_definition text;
begin
  for v_fn in
    select p.oid
    from pg_catalog.pg_proc p
    join pg_catalog.pg_namespace n on n.oid = p.pronamespace
    where n.nspname in ('public', 'private')
      and p.prosrc like '%public.is_admin()%'
  loop
    v_definition := pg_catalog.replace(
      pg_catalog.pg_get_functiondef(v_fn.oid),
      'public.is_admin()',
      'private.is_admin()'
    );
    execute v_definition;
  end loop;

  if exists (
    select 1
    from pg_catalog.pg_proc p
    join pg_catalog.pg_namespace n on n.oid = p.pronamespace
    where n.nspname in ('public', 'private')
      and p.prosrc like '%public.is_admin()%'
  ) then
    raise exception 'public_is_admin_reference_fix_incomplete';
  end if;
end;
$fix$;
;
