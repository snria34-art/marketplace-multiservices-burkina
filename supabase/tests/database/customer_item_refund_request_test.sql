BEGIN;
SELECT plan(6);

SELECT ok(to_regclass('public.refund_request_items') IS NOT NULL, 'refund request items table exists');
SELECT ok((SELECT relrowsecurity FROM pg_class WHERE oid = 'public.refund_request_items'::regclass),
  'RLS is enabled on refund request items');
SELECT ok(
  NOT has_table_privilege('anon', 'public.refund_request_items', 'SELECT')
  AND NOT has_table_privilege('authenticated', 'public.refund_request_items', 'SELECT')
  AND NOT has_table_privilege('authenticated', 'public.refund_request_items', 'INSERT'),
  'API roles have no direct access to requested items'
);
SELECT ok(
  has_function_privilege('authenticated', 'public.request_item_refund(uuid,jsonb,text)', 'EXECUTE')
  AND NOT has_function_privilege('anon', 'public.request_item_refund(uuid,jsonb,text)', 'EXECUTE'),
  'only authenticated users can request an item refund'
);
SELECT ok(
  (SELECT prosrc NOT ILIKE '%''amount''%::numeric%from p_items%'
          AND prosrc ILIKE '%x(order_item_id uuid, quantity integer)%'
   FROM pg_proc WHERE proname = 'request_item_refund'),
  'the client sends item ids and quantities only; the amount is computed server-side'
);
SELECT ok(
  has_function_privilege('authenticated', 'public.get_refund_request_items(uuid)', 'EXECUTE')
  AND NOT has_function_privilege('anon', 'public.get_refund_request_items(uuid)', 'EXECUTE')
  AND (SELECT prosrc ILIKE '%private.is_admin()%' AND prosrc ILIKE '%o.customer_id = auth.uid()%'
       FROM pg_proc WHERE proname = 'get_refund_request_items'),
  'requested items are readable only by the order customer or an admin'
);

SELECT * FROM finish();
ROLLBACK;
