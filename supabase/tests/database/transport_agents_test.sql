begin;
select plan(50);

-- Client démo (…0001), mécanicien démo (…0005), transport démo (…0006), équipe (…0009).
update public.profiles set status = 'ACTIVE'::public.account_status, phone = '70000001'
where id = '10000000-0000-4000-8000-000000000001';
update public.profiles set status = 'ACTIVE'::public.account_status
where id in ('10000000-0000-4000-8000-000000000005', '10000000-0000-4000-8000-000000000006',
             '10000000-0000-4000-8000-000000000009');
update public.admin_users set active = true where user_id = '10000000-0000-4000-8000-000000000009';
insert into private.code_elevations(user_id, expires_at)
values ('10000000-0000-4000-8000-000000000009', now() + interval '1 hour')
on conflict (user_id) do update set expires_at = excluded.expires_at;
delete from public.transport_agent_locations;

create or replace function pg_temp.as_user(p_id text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_id, 'role', 'authenticated')::text, true);
$$;
create or replace function pg_temp.app(p_user text, p_kind text) returns uuid language sql as $$
  select id from public.transport_agent_applications where user_id = p_user::uuid and kind = p_kind;
$$;

-- 1. Droits.
select ok(
  not has_function_privilege('anon', 'public.request_transport_agent(text,text,text,text,text,integer)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.agent_open_requests(text)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.admin_review_transport_agent(uuid,boolean,text)', 'EXECUTE')
  and not has_function_privilege('authenticated', 'private.record_agent_earning(uuid,text,text,uuid,numeric)', 'EXECUTE')
  and not has_function_privilege('authenticated', 'private.notify_transport_agents(text,text,text,text,jsonb)', 'EXECUTE')
  and has_function_privilege('authenticated', 'public.my_transport_activity()', 'EXECUTE'),
  'agent tools need an account and helpers stay private'
);

-- 2. Un client ordinaire n'a pas d'espace agent.
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select throws_ok($$select public.agent_open_requests('TAXI')$$, '42501', 'agent_not_approved',
  'a customer cannot see the agent requests');
select throws_ok($$select public.request_transport_agent('PILOTE', 'Moi', 'Ouaga', '70000000')$$, 'P0001',
  'kind_invalid', 'an unknown agent type is refused');

-- 3. Inscription taxi : demande, véhicule, pièce, validation.
select pg_temp.as_user('10000000-0000-4000-8000-000000000006');
select lives_ok($$select public.request_transport_agent('TAXI', 'Taxi Démo', 'Ouagadougou', '70 00 00 06', 'MOTO')$$,
  'a driver can ask to become a taxi agent');
select is((select status from public.transport_agent_applications
           where id = pg_temp.app('10000000-0000-4000-8000-000000000006', 'TAXI')), 'PENDING', 'the request waits for the team');
select ok(exists (select 1 from public.notifications where user_id = '10000000-0000-4000-8000-000000000009'
                  and type = 'admin_transport_agent_request'), 'the team is told about the request');

select pg_temp.as_user('10000000-0000-4000-8000-000000000009');
select throws_ok(format($$select public.admin_review_transport_agent(%L, true)$$,
  pg_temp.app('10000000-0000-4000-8000-000000000006', 'TAXI')), 'P0001', 'vehicle_details_missing',
  'a taxi without plate and photo cannot be approved');

select pg_temp.as_user('10000000-0000-4000-8000-000000000006');
select throws_ok($$select public.transport_agent_set_vehicle('TAXI', '11 AB 2233', 'autre/photo.jpg')$$, 'P0001',
  'vehicle_photo_missing', 'the photo must be in the agent''s own folder');
select lives_ok($$select public.transport_agent_set_vehicle('TAXI', '11 AB 2233',
  '10000000-0000-4000-8000-000000000006/vehicle-1.jpg')$$, 'the agent saves the plate and the photo');

delete from public.kyc_submissions where user_id in ('10000000-0000-4000-8000-000000000005', '10000000-0000-4000-8000-000000000006');
select pg_temp.as_user('10000000-0000-4000-8000-000000000009');
select throws_ok(format($$select public.admin_review_transport_agent(%L, true)$$,
  pg_temp.app('10000000-0000-4000-8000-000000000006', 'TAXI')), 'P0001', 'kyc_missing',
  'an agent without ID document cannot be approved');

reset role;
insert into public.kyc_submissions(user_id, full_name, id_type, id_number, city, id_front_path, id_back_path, selfie_path, status)
values ('10000000-0000-4000-8000-000000000006', 'Transport Démo', 'CNIB', 'B1234567', 'Ouagadougou', 'a', 'b', 'c', 'PENDING'),
       ('10000000-0000-4000-8000-000000000005', 'Mécanicien Démo', 'CNIB', 'B7654321', 'Ouagadougou', 'a', 'b', 'c', 'PENDING');

select pg_temp.as_user('10000000-0000-4000-8000-000000000009');
select lives_ok(format($$select public.admin_review_transport_agent(%L, true)$$,
  pg_temp.app('10000000-0000-4000-8000-000000000006', 'TAXI')), 'the team approves the taxi driver');
select ok(
  exists (select 1 from public.service_providers where user_id = '10000000-0000-4000-8000-000000000006'
          and verification_status = 'VERIFIED' and active)
  and exists (select 1 from public.user_roles where user_id = '10000000-0000-4000-8000-000000000006' and role = 'DRIVER')
  and exists (select 1 from public.notifications where user_id = '10000000-0000-4000-8000-000000000006'
              and type = 'transport_agent_approved'),
  'approval opens the provider profile, the driver role, and tells the driver'
);

-- 4. Taxi : prix, alerte, acceptation, étapes, gain, note.
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select ok((public.estimate_ride_fare('{"latitude":12.3714,"longitude":-1.5197}', '{"latitude":12.3900,"longitude":-1.4900}')->>'fare')::numeric >= 1000,
  'the customer sees a taxi price before asking');
create temporary table t_ride on commit drop as
select public.create_ride_request('{"latitude":12.3714,"longitude":-1.5197}'::jsonb,
                                  '{"latitude":12.3900,"longitude":-1.4900,"label":"Ouaga 2000"}'::jsonb) as id;
grant select on t_ride to authenticated;
select ok((select fare_estimate from public.ride_requests where id = (select id from t_ride)) >= 1000,
  'each ride gets its price');
select ok(exists (select 1 from public.notifications where user_id = '10000000-0000-4000-8000-000000000006'
                  and type = 'transport_agent_new_request' and data->>'ride_id' = (select id::text from t_ride)),
  'approved taxi drivers are alerted of a new ride');

select pg_temp.as_user('10000000-0000-4000-8000-000000000006');
select ok(public.agent_open_requests('TAXI') @> jsonb_build_array(jsonb_build_object('id', (select id from t_ride))),
  'the driver sees the open ride');
select lives_ok(format($$select public.agent_accept_ride(%L)$$, (select id from t_ride)), 'the driver accepts the ride');
select throws_ok(format($$select public.agent_accept_ride(%L)$$, (select id from t_ride)), 'P0001', 'ride_taken',
  'a ride cannot be taken twice');
select throws_ok(format($$select public.agent_update_ride(%L, 'COMPLETED')$$, (select id from t_ride)), 'P0001',
  'status_invalid', 'the driver cannot skip the ride');
select lives_ok($$select public.agent_share_location(12.372, -1.518, 10)$$, 'the driver shares the position');

select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select ok(
  (public.my_transport_activity()->'rides'->0->'agent'->>'name') = 'Taxi Démo'
  and (public.my_transport_activity()->'rides'->0->'agent_location') is not null,
  'the customer sees the driver and the position'
);
select throws_ok(format($$select public.rate_transport_agent('TAXI', %L, 5)$$, (select id from t_ride)), 'P0001',
  'not_rateable', 'a ride is rated only once finished');

select pg_temp.as_user('10000000-0000-4000-8000-000000000006');
select public.agent_update_ride((select id from t_ride), 'DRIVER_ARRIVING');
select public.agent_update_ride((select id from t_ride), 'IN_RIDE');
select lives_ok(format($$select public.agent_update_ride(%L, 'COMPLETED')$$, (select id from t_ride)), 'the driver ends the ride');
select is((public.agent_earnings_summary()->>'total')::numeric,
          (select fare_estimate from public.ride_requests where id = (select id from t_ride)),
          'the ride price is added to the driver''s earnings');

select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select lives_ok(format($$select public.rate_transport_agent('TAXI', %L, 5, 'Très bien')$$, (select id from t_ride)),
  'the customer rates the driver');
select pg_temp.as_user('10000000-0000-4000-8000-000000000006');
select is((public.agent_earnings_summary()->'rating'->>'average')::numeric, 5.0, 'the driver sees the rating');

-- 5. Fret : devis, choix du client, livraison.
select pg_temp.as_user('10000000-0000-4000-8000-000000000005');
select public.request_transport_agent('FREIGHT', 'Fret Démo', 'Bobo-Dioulasso', '70000005', 'CAMION');
select public.transport_agent_set_vehicle('FREIGHT', '22 CD 4455', '10000000-0000-4000-8000-000000000005/truck.jpg');
select public.request_transport_agent('PARCEL', 'Colis Démo', 'Ouagadougou', '70000005', 'VELO');
select public.request_transport_agent('RENTAL', 'Location Démo', 'Ouagadougou', '70000005', 'VOITURE');
select public.transport_agent_set_vehicle('RENTAL', '33 EF 6677', '10000000-0000-4000-8000-000000000005/car.jpg');
select public.request_transport_agent('MECHANIC', 'Garage Démo', 'Ouagadougou', '70000005');
select pg_temp.as_user('10000000-0000-4000-8000-000000000009');
select public.admin_review_transport_agent(pg_temp.app('10000000-0000-4000-8000-000000000005', k), true)
from unnest(array['FREIGHT', 'PARCEL', 'RENTAL', 'MECHANIC']) k;
select is((select count(*)::int from public.transport_agent_applications
           where user_id = '10000000-0000-4000-8000-000000000005' and status = 'APPROVED'), 4,
  'a bicycle carrier and a mechanic need no plate');

select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
create temporary table t_freight on commit drop as
select public.create_freight_request('{"label":"Ouagadougou"}'::jsonb, '{"label":"Bobo-Dioulasso"}'::jsonb, 500, null, 'Ciment') as id;
grant select on t_freight to authenticated;
select pg_temp.as_user('10000000-0000-4000-8000-000000000005');
select throws_ok(format($$select public.agent_quote_freight(%L, 0)$$, (select id from t_freight)), 'P0001',
  'amount_invalid', 'a quote needs a price');
create temporary table t_quote on commit drop as
select public.agent_quote_freight((select id from t_freight), 75000) as id;
grant select on t_quote to authenticated;
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select is((public.my_transport_activity()->'freight'->0->'quotes'->0->>'amount')::numeric, 75000::numeric,
  'the customer sees the quote');
select lives_ok(format($$select public.accept_freight_quote(%L)$$, (select id from t_quote)), 'the customer accepts the quote');
select pg_temp.as_user('10000000-0000-4000-8000-000000000005');
select public.agent_update_freight((select id from t_freight), 'IN_TRANSIT');
select public.agent_update_freight((select id from t_freight), 'DELIVERED');
select is((select amount from public.transport_agent_earnings where source_id = (select id from t_freight)), 75000::numeric,
  'the accepted quote becomes the carrier''s earning');

-- 6. Colis : prix, prise en charge, livraison.
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
create temporary table t_parcel on commit drop as
select public.create_parcel_request('Awa', '70112233', '{"label":"Gounghin"}'::jsonb, '{"label":"Tampouy"}'::jsonb, 2) as id;
grant select on t_parcel to authenticated;
select ok((select fee from public.parcels where id = (select id from t_parcel)) >= 1000, 'each parcel gets its price');
select pg_temp.as_user('10000000-0000-4000-8000-000000000005');
select lives_ok(format($$select public.agent_take_parcel(%L)$$, (select id from t_parcel)), 'the carrier takes the parcel');
select throws_ok(format($$select public.agent_update_parcel(%L, 'DELIVERED')$$, (select id from t_parcel)), 'P0001',
  'status_invalid', 'a parcel is picked up before delivery');
select public.agent_update_parcel((select id from t_parcel), 'PICKED_UP');
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select is(public.my_handover_code('PARCEL', (select id from t_parcel)),
  (select code from private.handover_codes where source_type = 'PARCEL' and source_id = (select id from t_parcel)),
  'the sender sees the 4-digit code to give to the recipient');
select pg_temp.as_user('10000000-0000-4000-8000-000000000005');
select is(public.agent_update_parcel((select id from t_parcel), 'DELIVERED', null, null,
  (select lpad(((code::integer + 1) % 10000)::text, 4, '0') from private.handover_codes
    where source_type = 'PARCEL' and source_id = (select id from t_parcel))), false,
  'a parcel is not delivered with a wrong code');
select is((select status from public.parcels where id = (select id from t_parcel)), 'PICKED_UP',
  'the parcel waits for the right code');
select is(public.agent_update_parcel((select id from t_parcel), 'DELIVERED', null, null,
  (select code from private.handover_codes where source_type = 'PARCEL' and source_id = (select id from t_parcel))), true,
  'the recipient code confirms the delivery');
select is((select status from public.parcels where id = (select id from t_parcel)), 'DELIVERED', 'the parcel is delivered');

-- 7. Location : véhicule, demande, confirmation, fin.
create temporary table t_rental on commit drop as
select public.agent_add_rental_vehicle('VOITURE', 'Toyota', 'Corolla', '33 EF 6677', 25000, 50000) as id;
grant select on t_rental to authenticated;
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
create temporary table t_rbook on commit drop as
select public.create_vehicle_rental_booking((select id from t_rental), now() + interval '1 day', now() + interval '3 days') as id;
grant select on t_rbook to authenticated;
select pg_temp.as_user('10000000-0000-4000-8000-000000000005');
select ok(public.agent_open_requests('RENTAL') @> jsonb_build_array(jsonb_build_object('id', (select id from t_rbook))),
  'the owner sees the rental request');
select public.agent_update_rental((select id from t_rbook), 'CONFIRMED');
select public.agent_update_rental((select id from t_rbook), 'ACTIVE');
select lives_ok(format($$select public.agent_update_rental(%L, 'COMPLETED')$$, (select id from t_rbook)), 'the rental ends');

-- 8. Mécanicien : devis, choix du client, intervention.
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
create temporary table t_mreq on commit drop as
select public.create_mechanic_request('CAR', 'Batterie', 'Ne démarre pas', 12.37, -1.52) as id;
grant select on t_mreq to authenticated;
select pg_temp.as_user('10000000-0000-4000-8000-000000000005');
create temporary table t_mquote on commit drop as
select public.agent_quote_mechanic((select id from t_mreq), 15000, 'Batterie à changer') as id;
grant select on t_mquote to authenticated;
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select public.accept_mechanic_quote((select id from t_mquote));
select pg_temp.as_user('10000000-0000-4000-8000-000000000005');
select public.agent_update_mechanic((select id from t_mreq), 'ARRIVED');
select lives_ok(format($$select public.agent_update_mechanic(%L, 'COMPLETED')$$, (select id from t_mreq)),
  'the mechanic finishes the repair');
select is((public.agent_earnings_summary()->>'jobs')::int, 4, 'freight, parcel, rental and repair are all counted');

-- 9. Bus : trajet, départ, réservation, paiement au guichet, billet scanné une fois.
select pg_temp.as_user('10000000-0000-4000-8000-000000000006');
select public.request_transport_agent('BUS', 'Bus Démo Express', 'Ouagadougou', '70000006', 'CAR', 30);
select public.transport_agent_set_vehicle('BUS', '44 GH 8899', '10000000-0000-4000-8000-000000000006/bus.jpg');
select pg_temp.as_user('10000000-0000-4000-8000-000000000009');
select public.admin_review_transport_agent(pg_temp.app('10000000-0000-4000-8000-000000000006', 'BUS'), true);
select pg_temp.as_user('10000000-0000-4000-8000-000000000006');
select is(jsonb_array_length(public.company_overview()->'vehicles'), 1, 'the bus from the sign-up is in the company');
create temporary table t_trip on commit drop as
select public.company_add_trip(public.company_add_route('Ouagadougou', 'Bobo-Dioulasso', 7500, 300),
                               (public.company_overview()->'vehicles'->0->>'id')::uuid,
                               now() + interval '2 days') as id;
grant select on t_trip to authenticated;
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
create temporary table t_booking on commit drop as
select public.create_transport_booking_secure((select id from t_trip), 2, '{"name":"Client Démo"}'::jsonb) as id;
grant select on t_booking to authenticated;
select pg_temp.as_user('10000000-0000-4000-8000-000000000006');
select lives_ok(format($$select public.company_mark_booking_paid(%L)$$, (select id from t_booking)),
  'the company records the payment at the counter');
select is((select count(*)::int from public.transport_tickets where booking_id = (select id from t_booking)), 2,
  'one ticket per seat is created');
select is(public.validate_transport_ticket((select id from public.transport_tickets
           where booking_id = (select id from t_booking) order by id limit 1)), true, 'the company scans a ticket');
select is(public.validate_transport_ticket((select id from public.transport_tickets
           where booking_id = (select id from t_booking) order by id limit 1)), false, 'a ticket works only once');

-- 10. Tarifs : réglés par l'équipe seulement.
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select throws_ok($$select public.owner_set_transport_fares('TAXI', 600, 300, 0, 1000)$$, '42501', 'not_authorized',
  'a customer cannot change the taxi price');
select pg_temp.as_user('10000000-0000-4000-8000-000000000009');
select public.owner_set_transport_fares('TAXI', 600, 300, 0, 1500);
select is((select min_fee from public.transport_fare_settings where kind = 'TAXI'), 1500::numeric, 'the team sets the taxi price');

select * from finish();
rollback;
