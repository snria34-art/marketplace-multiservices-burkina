-- Parcours prestataire : candidature, validation (identité requise),
-- publication, pause, validation des annonces sensibles et côté chauffeur.
begin;
select plan(25);

-- Comptes de test -----------------------------------------------------------
insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data)
values
  ('a0000000-0000-4000-8000-000000000001', '00000000-0000-0000-0000-000000000000',
   'authenticated', 'authenticated', 'presta@test.local', '{}'::jsonb),
  ('a0000000-0000-4000-8000-000000000002', '00000000-0000-0000-0000-000000000000',
   'authenticated', 'authenticated', 'admin@test.local', '{}'::jsonb),
  ('a0000000-0000-4000-8000-000000000003', '00000000-0000-0000-0000-000000000000',
   'authenticated', 'authenticated', 'chauffeur@test.local', '{}'::jsonb),
  ('a0000000-0000-4000-8000-000000000004', '00000000-0000-0000-0000-000000000000',
   'authenticated', 'authenticated', 'client@test.local', '{}'::jsonb);

update public.profiles set status = 'ACTIVE'
where id in ('a0000000-0000-4000-8000-000000000001',
             'a0000000-0000-4000-8000-000000000002',
             'a0000000-0000-4000-8000-000000000003',
             'a0000000-0000-4000-8000-000000000004');

insert into public.admin_roles (name, description)
values ('test_provider_admin', 'test') on conflict (name) do nothing;
insert into public.admin_users (user_id, admin_role_id, active)
select 'a0000000-0000-4000-8000-000000000002', id, true
from public.admin_roles where name = 'test_provider_admin';

create function pg_temp.act_as(p_user uuid) returns void language sql as $$
  select set_config('request.jwt.claims',
    json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  select set_config('request.jwt.claim.sub', p_user::text, true);
$$;
grant execute on function pg_temp.act_as(uuid) to authenticated;

-- Droits ---------------------------------------------------------------------
select ok(
  has_function_privilege('authenticated', 'public.provider_save_listing(text,jsonb,uuid)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.provider_save_listing(text,jsonb,uuid)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.submit_service_provider_application(text,text,text)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.admin_review_provider_application(uuid,text,text)', 'EXECUTE')
  and not has_function_privilege('authenticated', 'private.pp_text(jsonb,text,integer,boolean)', 'EXECUTE'),
  'only signed-in accounts reach the provider functions; helpers stay private'
);

select ok(
  not has_table_privilege('authenticated', 'public.beauty_services', 'INSERT')
  and not has_table_privilege('authenticated', 'public.real_estate_listings', 'UPDATE'),
  'listing tables stay read-only for signed-in accounts'
);

-- Candidature ----------------------------------------------------------------
select pg_temp.act_as('a0000000-0000-4000-8000-000000000001');
set local role authenticated;

select isnt(
  public.submit_service_provider_application('BEAUTY', 'Salon Wendkouni', 'Coiffure et tresses'),
  null, 'a provider can apply'
);
select throws_ok(
  $$ select public.submit_service_provider_application('BEAUTY', 'Salon bis', null) $$,
  '23505', null, 'a second pending application is refused'
);
select throws_ok(
  $$ select public.provider_save_listing('BEAUTY', '{"name":"Tresses"}'::jsonb) $$,
  '42501', 'verified_provider_required', 'a pending provider cannot publish'
);
select is(
  (public.get_my_service_provider() -> 'provider' ->> 'verification_status'),
  'PENDING', 'the provider sees the application as pending'
);

-- Validation -----------------------------------------------------------------
reset role;
select pg_temp.act_as('a0000000-0000-4000-8000-000000000002');
set local role authenticated;

select is(
  (select count(*)::int from public.admin_list_pending_provider_applications()
   where user_id = 'a0000000-0000-4000-8000-000000000001'),
  1, 'the admin sees the pending application'
);
select throws_ok(
  $$ select public.admin_review_provider_application(
       (select provider_id from public.admin_list_pending_provider_applications()
        where user_id = 'a0000000-0000-4000-8000-000000000001'),
       'APPROVE', null) $$,
  'P0001', 'personal_code_required',
  'a decision needs the admin personal code'
);

reset role;
insert into private.code_elevations (user_id, expires_at)
values ('a0000000-0000-4000-8000-000000000002', now() + interval '1 hour');
select pg_temp.act_as('a0000000-0000-4000-8000-000000000002');
set local role authenticated;

select throws_ok(
  $$ select public.admin_review_provider_application(
       (select provider_id from public.admin_list_pending_provider_applications()
        where user_id = 'a0000000-0000-4000-8000-000000000001'),
       'APPROVE', null) $$,
  '42501', 'provider_kyc_documents_required',
  'approval needs a verified identity'
);

reset role;
insert into public.kyc_submissions (user_id, full_name, id_type, id_number,
  id_front_path, id_back_path, selfie_path, status)
values ('a0000000-0000-4000-8000-000000000001', 'Awa Ouedraogo', 'CNIB', 'B12345678',
        'test/recto.jpg', 'test/verso.jpg', 'test/selfie.jpg', 'PENDING');
select pg_temp.act_as('a0000000-0000-4000-8000-000000000002');
set local role authenticated;

select ok(
  public.admin_review_provider_application(
    (select provider_id from public.admin_list_pending_provider_applications()
        where user_id = 'a0000000-0000-4000-8000-000000000001'),
    'APPROVE', null),
  'the admin approves once the identity document is sent'
);

reset role;
select is(
  (select status from public.kyc_submissions
   where user_id = 'a0000000-0000-4000-8000-000000000001'),
  'APPROVED', 'approving the application also validates the identity document'
);
select pg_temp.act_as('a0000000-0000-4000-8000-000000000002');
set local role authenticated;

-- Publication ----------------------------------------------------------------
reset role;
select pg_temp.act_as('a0000000-0000-4000-8000-000000000001');
set local role authenticated;

select isnt(
  public.provider_save_listing('BEAUTY',
    '{"name":"Tresses africaines","price":"5000","duration_minutes":"120"}'::jsonb),
  null, 'a verified provider publishes a service'
);
select is(
  jsonb_array_length(public.provider_my_listings('BEAUTY')), 1,
  'the provider sees the new service'
);
select throws_ok(
  $$ select public.provider_save_listing('BEAUTY', '{"name":"","price":"10"}'::jsonb) $$,
  '22023', 'name_required', 'a name is required'
);
select throws_ok(
  $$ select public.provider_save_listing('BEAUTY', '{"name":"X","price":"-5"}'::jsonb) $$,
  '22023', 'price_invalid', 'negative prices are refused'
);
select ok(
  public.provider_set_listing_active('BEAUTY',
    (public.provider_my_listings('BEAUTY') -> 0 ->> 'id')::uuid, false),
  'the provider pauses the service'
);
select is(
  (public.provider_my_listings('BEAUTY') -> 0 ->> 'active'), 'false',
  'the paused service is inactive'
);

select isnt(
  public.provider_save_listing('REAL_ESTATE',
    '{"listing_type":"RENT","title":"Villa F4 Ouaga 2000","price":"250000","city":"Ouagadougou"}'::jsonb),
  null, 'a verified provider submits a property'
);
select is(
  (public.provider_my_listings('REAL_ESTATE') -> 0 ->> 'verification_status'),
  'PENDING', 'a property waits for review before going public'
);
select throws_ok(
  $$ select public.provider_save_listing('TRANSPORT_STATION', '{"name":"Gare"}'::jsonb) $$,
  '42501', 'verified_transport_company_required',
  'transport listings need a verified transport company'
);

-- Validation d'annonce -------------------------------------------------------
reset role;
select pg_temp.act_as('a0000000-0000-4000-8000-000000000002');
set local role authenticated;

select is(
  jsonb_array_length(public.admin_list_pending_listings()), 1,
  'the admin sees the property to review'
);
select ok(
  public.admin_review_listing('REAL_ESTATE',
    (public.admin_list_pending_listings() -> 0 ->> 'id')::uuid, 'APPROVE', null),
  'the admin approves the property'
);

-- Courses --------------------------------------------------------------------
reset role;
insert into public.service_providers (user_id, provider_type, display_name, verification_status, active)
values ('a0000000-0000-4000-8000-000000000003', 'MOTO_TAXI', 'Moto Issa', 'VERIFIED', true);
insert into public.ride_requests (id, customer_id, pickup, destination, status)
values ('b0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000004',
        '{"label":"Zogona"}'::jsonb, '{"label":"Gounghin"}'::jsonb, 'REQUESTED');
select pg_temp.act_as('a0000000-0000-4000-8000-000000000003');
set local role authenticated;

select throws_ok(
  $$ select public.driver_accept_ride('b0000000-0000-4000-8000-000000000001') $$,
  '42501', 'active_vehicle_required', 'a driver needs a registered vehicle'
);
select lives_ok(
  $$ select public.provider_save_listing('RIDE_VEHICLE',
       '{"vehicle_type":"Moto","registration":"11 GH 2233"}'::jsonb) $$,
  'the driver registers a vehicle'
);
select ok(
  public.driver_accept_ride('b0000000-0000-4000-8000-000000000001')
  and public.driver_update_ride('b0000000-0000-4000-8000-000000000001', 'IN_RIDE')
  and public.driver_update_ride('b0000000-0000-4000-8000-000000000001', 'COMPLETED'),
  'a driver takes, starts and completes a ride'
);

reset role;
select * from finish();
rollback;
