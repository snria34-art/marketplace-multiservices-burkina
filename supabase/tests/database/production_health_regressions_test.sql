BEGIN;
SELECT plan(6);

-- Régressions trouvées le 2 décembre 2026 (scan des références + plpgsql_check).
SELECT ok(
  NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
              WHERE n.nspname IN ('public','private') AND p.prosrc LIKE '%delivery_drivers%'),
  'no function references the non-existent delivery_drivers table'
);
SELECT ok(
  (SELECT prosrc NOT LIKE '%extensions.st_%' FROM pg_proc
   WHERE oid = 'public.record_courier_location(double precision,double precision,numeric)'::regprocedure),
  'courier location uses PostGIS through the search_path'
);
SELECT ok(
  (SELECT bool_and(array_to_string(proconfig, ',') LIKE '%extensions%') FROM pg_proc
   WHERE oid IN ('public.confirm_package_delivery(uuid,text)'::regprocedure,
                 'public.confirm_package_pickup(uuid,text)'::regprocedure,
                 'public.set_order_delivery_code(uuid,text)'::regprocedure)),
  'delivery code functions can resolve pgcrypto digest()'
);
SELECT ok(
  NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
              WHERE n.nspname IN ('public','private')
                AND EXISTS (SELECT 1 FROM unnest(p.proconfig) c WHERE c LIKE 'search_path="%,%"')),
  'no function has a quoted multi-schema search_path'
);
SELECT ok(
  (SELECT prosrc LIKE '%p.currency::text%' FROM pg_proc
   WHERE oid = 'public.get_customer_payment_status(uuid)'::regprocedure),
  'customer payment status returns currency as text'
);
SELECT ok(
  has_column_privilege('authenticated', 'public.reviews', 'issue_codes', 'SELECT')
  AND NOT has_column_privilege('anon', 'public.reviews', 'customer_id', 'SELECT'),
  'sellers can read review issue codes without exposing customer identity'
);

SELECT * FROM finish();
ROLLBACK;
