-- Fonctions client remises en place : droits et refus de base.
begin;
select plan(6);

select ok(
  has_function_privilege('authenticated', 'public.cancel_customer_order_before_pickup(uuid,text)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.cancel_customer_order_before_pickup(uuid,text)', 'EXECUTE'),
  'only signed-in customers can cancel'
);
select ok(
  has_function_privilege('authenticated', 'public.confirm_customer_order_received(uuid)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.confirm_customer_order_received(uuid)', 'EXECUTE'),
  'only signed-in customers can confirm receipt'
);
select ok(
  has_function_privilege('authenticated', 'public.get_customer_order_delivery_assignments(uuid)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.get_customer_order_delivery_assignments(uuid)', 'EXECUTE'),
  'delivery tracking is for signed-in customers'
);
select ok(
  not has_function_privilege('anon', 'public.admin_upsert_marketplace_setting(text,jsonb)', 'EXECUTE'),
  'settings cannot be changed anonymously'
);

insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data)
values ('b0000000-0000-4000-8000-000000000001', '00000000-0000-0000-0000-000000000000',
        'authenticated', 'authenticated', 'cliente@test.local', '{}'::jsonb);
update public.profiles set status = 'ACTIVE' where id = 'b0000000-0000-4000-8000-000000000001';
select set_config('request.jwt.claims',
  '{"sub":"b0000000-0000-4000-8000-000000000001","role":"authenticated"}', true);
select set_config('request.jwt.claim.sub', 'b0000000-0000-4000-8000-000000000001', true);
set local role authenticated;

select is(
  public.get_my_order_cancel_eligibility(gen_random_uuid()),
  false, 'an unknown order is never cancellable'
);
select throws_ok(
  $$ select public.cancel_customer_order_before_pickup(gen_random_uuid(), 'Je me suis trompée') $$,
  '42501', 'order_not_found_or_not_owned', 'a customer cannot cancel an order that is not theirs'
);

select * from finish();
rollback;
