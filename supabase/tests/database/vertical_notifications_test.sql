BEGIN;
SELECT plan(9);

SELECT ok(
  (SELECT count(*) = 6 FROM pg_trigger t
   WHERE NOT t.tgisinternal AND t.tgname IN (
     'creative_bookings_notification',
     'real_estate_visit_requests_notification',
     'service_requests_professional_provider_notification',
     'service_quotes_notification',
     'agriculture_order_requests_notification',
     'health_order_requests_notification')),
  'the six vertical notification triggers are installed'
);

SELECT ok(
  NOT EXISTS (
    SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'private'
      AND p.proname IN ('vertical_notify','provider_user_id','format_amount',
        'notify_creative_booking','notify_real_estate_visit_request',
        'notify_professional_request_provider','notify_service_quote',
        'notify_agriculture_order_request','notify_health_order_request')
      AND (has_function_privilege('anon', p.oid, 'EXECUTE')
           OR has_function_privilege('authenticated', p.oid, 'EXECUTE'))
  ),
  'notification helpers are not executable by API roles'
);

SELECT ok(
  NOT EXISTS (
    SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'private' AND p.proname LIKE 'notify\_%' ESCAPE '\'
      AND p.proname IN ('notify_creative_booking','notify_real_estate_visit_request',
        'notify_professional_request_provider','notify_service_quote',
        'notify_agriculture_order_request','notify_health_order_request')
      AND (NOT p.prosecdef OR p.proconfig IS NULL OR NOT ('search_path=""' = ANY (p.proconfig)))
  ),
  'trigger functions are SECURITY DEFINER with an empty search_path'
);

SELECT is(private.format_amount(150000), '150 000', 'amounts use a space thousands separator');
SELECT is(private.format_amount(2.5), '2,5', 'fractional quantities keep their decimals');

SELECT ok(
  (SELECT prosrc NOT ILIKE '%product_name%' AND prosrc NOT ILIKE '%prescription%'
   FROM pg_proc WHERE proname = 'notify_health_order_request'),
  'health notifications never include the product name or prescription details'
);

SELECT ok(
  (SELECT bool_and(prosrc NOT ILIKE '%display_name%' AND prosrc NOT ILIKE '%phone%'
                   AND prosrc NOT ILIKE '%first_name%' AND prosrc NOT ILIKE '%last_name%')
   FROM pg_proc WHERE proname IN ('notify_real_estate_visit_request','notify_creative_booking',
     'notify_professional_request_provider','notify_agriculture_order_request')),
  'provider notifications carry no customer identity'
);

SELECT ok(
  (SELECT prosrc ILIKE '%auth.uid() is not distinct from new.customer_id%'
   FROM pg_proc WHERE proname = 'notify_creative_booking'),
  'creative cancellations notify the provider only when the customer cancels'
);

SELECT ok(
  (SELECT bool_and(prosrc ILIKE '%exception when others then%')
   FROM pg_proc WHERE proname IN ('notify_creative_booking','notify_real_estate_visit_request',
     'notify_professional_request_provider','notify_service_quote',
     'notify_agriculture_order_request','notify_health_order_request')),
  'a notification failure never aborts the business transaction'
);

SELECT * FROM finish();
ROLLBACK;
