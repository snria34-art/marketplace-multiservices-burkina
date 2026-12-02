BEGIN;
SELECT plan(2);

-- Régression du 2 décembre 2026 : public.is_admin() avait été supprimée mais
-- restait appelée par request_refund, open_dispute et trois fonctions serveur,
-- qui échouaient toutes à l'exécution.
SELECT ok(
  to_regprocedure('public.is_admin()') IS NOT NULL
  OR NOT EXISTS (
    SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname IN ('public','private') AND p.prosrc LIKE '%public.is_admin()%'
  ),
  'no function calls the removed public.is_admin() helper'
);

SELECT ok(
  (SELECT bool_and(p.prosrc LIKE '%private.is_admin()%')
   FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public'
     AND p.proname IN ('request_refund','open_dispute','transition_order_group',
                       'validate_transport_ticket','set_account_status')),
  'refund, dispute and admin transitions use private.is_admin()'
);

SELECT * FROM finish();
ROLLBACK;
