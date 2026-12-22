-- Agents de transport : taxi, bus, fret, colis, location de véhicules, mécaniciens.
-- 1. Inscription + validation par l'administration (pièce d'identité, véhicule).
-- 2. Espace agent : demandes ouvertes, acceptation, devis, étapes.
-- 3. Alertes : chaque nouvelle demande prévient les agents concernés.
-- 4. Prix : estimation du taxi et du colis, devis du fret.
-- 5. Bus : trajets, véhicules, départs, réservations payées au guichet, billets.
-- 6. Suivi : position de l'agent pendant la course, gains, notes des clients.
-- Choix par défaut : le client paie l'agent directement (espèces ou Mobile Money) ;
-- l'application note le montant gagné, sans commission.

-- ---------------------------------------------------------------------------
-- 0. Outils
-- ---------------------------------------------------------------------------
create or replace function private.geo_km(p_lat1 double precision, p_lng1 double precision,
                                          p_lat2 double precision, p_lng2 double precision)
returns numeric language sql immutable set search_path = '' as $$
  select case when p_lat1 is null or p_lng1 is null or p_lat2 is null or p_lng2 is null then null
    else round((6371 * 2 * asin(sqrt(
      power(sin(radians(p_lat2 - p_lat1) / 2), 2)
      + cos(radians(p_lat1)) * cos(radians(p_lat2)) * power(sin(radians(p_lng2 - p_lng1) / 2), 2)
    )))::numeric, 2) end;
$$;

create or replace function private.jsonb_lat(p jsonb) returns double precision
language plpgsql immutable set search_path = '' as $$
begin
  return (p->>'latitude')::double precision;
exception when others then return null;
end $$;

create or replace function private.jsonb_lng(p jsonb) returns double precision
language plpgsql immutable set search_path = '' as $$
begin
  return (p->>'longitude')::double precision;
exception when others then return null;
end $$;

create or replace function private.user_label(p_user uuid) returns text
language sql stable security definer set search_path = '' as $$
  select coalesce(nullif(trim(p.display_name), ''), nullif(trim(p.first_name), ''), 'Client')
  from public.profiles p where p.id = p_user;
$$;

create or replace function private.user_phone(p_user uuid) returns text
language sql stable security definer set search_path = '' as $$
  select nullif(trim(p.phone), '') from public.profiles p where p.id = p_user;
$$;

-- ---------------------------------------------------------------------------
-- 1. Inscription des agents
-- ---------------------------------------------------------------------------
create table if not exists public.transport_agent_applications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  kind text not null check (kind in ('TAXI', 'BUS', 'FREIGHT', 'PARCEL', 'RENTAL', 'MECHANIC')),
  display_name text not null check (length(trim(display_name)) between 2 and 120),
  zone text not null check (length(trim(zone)) between 2 and 120),
  phone text not null check (length(phone) between 8 and 20),
  vehicle_type text,
  plate_number text check (plate_number is null or length(plate_number) between 4 and 20),
  vehicle_photo_path text,
  seat_count integer check (seat_count is null or seat_count between 1 and 100),
  status text not null default 'PENDING' check (status in ('PENDING', 'APPROVED', 'REJECTED')),
  available boolean not null default true,
  review_note text,
  reviewed_by uuid,
  reviewed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (user_id, kind)
);
create index if not exists transport_agent_applications_kind_idx
  on public.transport_agent_applications(kind, status, available);

alter table public.transport_agent_applications enable row level security;
drop policy if exists transport_agent_applications_own on public.transport_agent_applications;
create policy transport_agent_applications_own on public.transport_agent_applications
  for select to authenticated using (user_id = (select auth.uid()));
revoke all on public.transport_agent_applications from anon;
revoke insert, update, delete on public.transport_agent_applications from authenticated;
grant select on public.transport_agent_applications to authenticated;

create or replace function private.transport_agent_needs_vehicle(p_kind text, p_vehicle_type text)
returns boolean language sql immutable set search_path = '' as $$
  select upper(coalesce(p_kind, '')) <> 'MECHANIC'
     and upper(coalesce(p_vehicle_type, '')) not in ('VELO', 'A_PIED');
$$;

create or replace function private.transport_agent_ok(p_kind text) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.transport_agent_applications a
                 where a.user_id = auth.uid() and a.kind = p_kind and a.status = 'APPROVED');
$$;

create or replace function private.require_transport_agent(p_kind text) returns void
language plpgsql stable security definer set search_path = '' as $$
begin
  perform private.require_active_account();
  if auth.uid() is null then raise exception 'not_authenticated' using errcode = '42501'; end if;
  if not private.transport_agent_ok(p_kind) then
    raise exception 'agent_not_approved' using errcode = '42501';
  end if;
end $$;

create or replace function private.my_provider_id() returns uuid
language sql stable security definer set search_path = '' as $$
  select sp.id from public.service_providers sp where sp.user_id = auth.uid();
$$;

create or replace function public.request_transport_agent(
  p_kind text, p_display_name text, p_zone text, p_phone text,
  p_vehicle_type text default null, p_seat_count integer default null)
returns uuid language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare
  v_user uuid := (select auth.uid());
  v_kind text := upper(trim(coalesce(p_kind, '')));
  v_phone text := regexp_replace(coalesce(p_phone, ''), '[^0-9+]', '', 'g');
  v_id uuid;
begin
  perform private.require_active_account();
  if v_user is null then raise exception 'not_authenticated'; end if;
  if v_kind not in ('TAXI', 'BUS', 'FREIGHT', 'PARCEL', 'RENTAL', 'MECHANIC') then
    raise exception 'kind_invalid';
  end if;
  if length(trim(coalesce(p_display_name, ''))) not between 2 and 120 then
    raise exception 'display_name_invalid';
  end if;
  if length(trim(coalesce(p_zone, ''))) < 2 then raise exception 'zone_required'; end if;
  if length(v_phone) not between 8 and 20 then raise exception 'phone_invalid'; end if;
  if v_kind = 'BUS' and coalesce(p_seat_count, 0) not between 1 and 100 then
    raise exception 'seat_count_invalid';
  end if;

  insert into public.transport_agent_applications(user_id, kind, display_name, zone, phone, vehicle_type, seat_count)
  values (v_user, v_kind, trim(p_display_name), trim(p_zone), v_phone,
          nullif(upper(trim(coalesce(p_vehicle_type, ''))), ''), p_seat_count)
  on conflict (user_id, kind) do update
     set display_name = excluded.display_name, zone = excluded.zone, phone = excluded.phone,
         vehicle_type = excluded.vehicle_type, seat_count = excluded.seat_count,
         status = case when public.transport_agent_applications.status = 'APPROVED' then 'APPROVED' else 'PENDING' end,
         review_note = case when public.transport_agent_applications.status = 'APPROVED'
                            then public.transport_agent_applications.review_note else null end,
         updated_at = now()
  returning id into v_id;

  insert into public.notifications(user_id, type, title, body, data)
  select au.user_id, 'admin_transport_agent_request', 'Nouvelle demande d’agent de transport',
         trim(p_display_name) || ' demande à devenir ' ||
           case v_kind when 'TAXI' then 'chauffeur de taxi' when 'BUS' then 'compagnie de bus'
                       when 'FREIGHT' then 'transporteur de fret' when 'PARCEL' then 'transporteur de colis'
                       when 'RENTAL' then 'loueur de véhicules' else 'mécanicien' end
           || ' (' || trim(p_zone) || ').',
         jsonb_build_object('type', 'admin_transport_agent_request', 'route', '/admin/partenaires',
                            'application_id', v_id::text)
  from public.admin_users au where au.active;
  return v_id;
end $$;

create or replace function public.transport_agent_set_vehicle(p_kind text, p_plate_number text, p_vehicle_photo_path text)
returns void language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare
  v_user uuid := (select auth.uid());
  v_plate text := upper(regexp_replace(trim(coalesce(p_plate_number, '')), '\s+', ' ', 'g'));
begin
  perform private.require_active_account();
  if v_user is null then raise exception 'not_authenticated'; end if;
  if length(v_plate) not between 4 and 20 then raise exception 'plate_invalid'; end if;
  if p_vehicle_photo_path is null or split_part(p_vehicle_photo_path, '/', 1) <> v_user::text then
    raise exception 'vehicle_photo_missing';
  end if;
  update public.transport_agent_applications
     set plate_number = v_plate, vehicle_photo_path = p_vehicle_photo_path, updated_at = now()
   where user_id = v_user and kind = upper(trim(coalesce(p_kind, '')));
  if not found then raise exception 'application_not_found'; end if;
end $$;

create or replace function public.transport_agent_update_profile(p_kind text, p_zone text, p_phone text)
returns void language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare
  v_phone text := regexp_replace(coalesce(p_phone, ''), '[^0-9+]', '', 'g');
begin
  perform private.require_active_account();
  if length(trim(coalesce(p_zone, ''))) < 2 then raise exception 'zone_required'; end if;
  if length(v_phone) not between 8 and 20 then raise exception 'phone_invalid'; end if;
  update public.transport_agent_applications
     set zone = trim(p_zone), phone = v_phone, updated_at = now()
   where user_id = (select auth.uid()) and kind = upper(trim(coalesce(p_kind, '')));
  if not found then raise exception 'application_not_found'; end if;
end $$;

create or replace function public.transport_agent_set_available(p_kind text, p_available boolean)
returns void language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
begin
  perform private.require_active_account();
  update public.transport_agent_applications
     set available = coalesce(p_available, false), updated_at = now()
   where user_id = (select auth.uid()) and kind = upper(trim(coalesce(p_kind, ''))) and status = 'APPROVED';
  if not found then raise exception 'agent_not_approved'; end if;
end $$;

-- ---------------------------------------------------------------------------
-- 2. Gains et notes
-- ---------------------------------------------------------------------------
create table if not exists public.transport_agent_earnings (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  kind text not null,
  source_type text not null,
  source_id uuid not null,
  amount numeric not null check (amount >= 0),
  created_at timestamptz not null default now(),
  unique (source_type, source_id)
);
create index if not exists transport_agent_earnings_user_idx on public.transport_agent_earnings(user_id, created_at desc);
alter table public.transport_agent_earnings enable row level security;
drop policy if exists transport_agent_earnings_own on public.transport_agent_earnings;
create policy transport_agent_earnings_own on public.transport_agent_earnings
  for select to authenticated using (user_id = (select auth.uid()));
revoke all on public.transport_agent_earnings from anon;
revoke insert, update, delete on public.transport_agent_earnings from authenticated;
grant select on public.transport_agent_earnings to authenticated;

create table if not exists public.transport_agent_reviews (
  id uuid primary key default gen_random_uuid(),
  agent_user_id uuid not null references auth.users(id) on delete cascade,
  customer_id uuid not null references auth.users(id) on delete cascade,
  kind text not null,
  source_id uuid not null,
  rating integer not null check (rating between 1 and 5),
  comment text check (comment is null or length(comment) <= 500),
  created_at timestamptz not null default now(),
  unique (customer_id, source_id)
);
create index if not exists transport_agent_reviews_agent_idx on public.transport_agent_reviews(agent_user_id);
alter table public.transport_agent_reviews enable row level security;
drop policy if exists transport_agent_reviews_own on public.transport_agent_reviews;
create policy transport_agent_reviews_own on public.transport_agent_reviews
  for select to authenticated using (customer_id = (select auth.uid()) or agent_user_id = (select auth.uid()));
revoke all on public.transport_agent_reviews from anon;
revoke insert, update, delete on public.transport_agent_reviews from authenticated;
grant select on public.transport_agent_reviews to authenticated;

create or replace function private.agent_rating(p_user uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('average', round(avg(r.rating)::numeric, 1), 'count', count(*))
  from public.transport_agent_reviews r where r.agent_user_id = p_user;
$$;

create or replace function private.record_agent_earning(p_user uuid, p_kind text, p_source_type text,
                                                       p_source_id uuid, p_amount numeric)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if p_user is null or p_amount is null or p_amount < 0 then return; end if;
  insert into public.transport_agent_earnings(user_id, kind, source_type, source_id, amount)
  values (p_user, p_kind, p_source_type, p_source_id, p_amount)
  on conflict (source_type, source_id) do nothing;
end $$;

-- ---------------------------------------------------------------------------
-- 3. Prix (taxi, colis)
-- ---------------------------------------------------------------------------
create table if not exists public.transport_fare_settings (
  kind text primary key check (kind in ('TAXI', 'PARCEL')),
  base_fee numeric not null check (base_fee >= 0),
  per_km_fee numeric not null check (per_km_fee >= 0),
  per_kg_fee numeric not null default 0 check (per_kg_fee >= 0),
  min_fee numeric not null check (min_fee >= 0),
  updated_at timestamptz not null default now(),
  updated_by uuid
);
insert into public.transport_fare_settings(kind, base_fee, per_km_fee, per_kg_fee, min_fee)
values ('TAXI', 500, 250, 0, 1000), ('PARCEL', 1000, 100, 100, 1000)
on conflict (kind) do nothing;
alter table public.transport_fare_settings enable row level security;
drop policy if exists transport_fare_settings_read on public.transport_fare_settings;
create policy transport_fare_settings_read on public.transport_fare_settings for select using (true);
revoke insert, update, delete on public.transport_fare_settings from anon, authenticated;
grant select on public.transport_fare_settings to anon, authenticated;

create or replace function private.transport_fare(p_kind text, p_km numeric, p_kg numeric)
returns numeric language sql stable security definer set search_path = '' as $$
  select (ceil(greatest(s.min_fee,
            s.base_fee + s.per_km_fee * coalesce(p_km, 0) + s.per_kg_fee * coalesce(p_kg, 0)) / 50) * 50)::numeric
  from public.transport_fare_settings s where s.kind = p_kind;
$$;

create or replace function public.estimate_ride_fare(p_pickup jsonb, p_destination jsonb)
returns jsonb language plpgsql stable security definer set search_path = 'pg_catalog', 'public' as $$
declare
  v_km numeric := private.geo_km(private.jsonb_lat(p_pickup), private.jsonb_lng(p_pickup),
                                 private.jsonb_lat(p_destination), private.jsonb_lng(p_destination));
begin
  if v_km is null then raise exception 'INVALID_LOCATION'; end if;
  -- Distance par la route : environ 1,3 fois la ligne droite.
  v_km := round(v_km * 1.3, 1);
  return jsonb_build_object('distance_km', v_km, 'fare', private.transport_fare('TAXI', v_km, 0));
end $$;

create or replace function public.estimate_parcel_fee(p_pickup jsonb, p_delivery jsonb, p_weight_kg numeric)
returns jsonb language plpgsql stable security definer set search_path = 'pg_catalog', 'public' as $$
declare
  v_km numeric := private.geo_km(private.jsonb_lat(p_pickup), private.jsonb_lng(p_pickup),
                                 private.jsonb_lat(p_delivery), private.jsonb_lng(p_delivery));
begin
  if v_km is not null then v_km := round(v_km * 1.3, 1); end if;
  return jsonb_build_object('distance_km', v_km,
                            'fee', private.transport_fare('PARCEL', v_km, greatest(coalesce(p_weight_kg, 0), 0)));
end $$;

create or replace function public.owner_set_transport_fares(p_kind text, p_base_fee numeric, p_per_km_fee numeric,
                                                            p_per_kg_fee numeric, p_min_fee numeric)
returns void language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'not_authorized' using errcode = '42501'; end if;
  if coalesce(p_base_fee, -1) < 0 or coalesce(p_per_km_fee, -1) < 0 or coalesce(p_per_kg_fee, -1) < 0
     or coalesce(p_min_fee, -1) < 0 or greatest(p_base_fee, p_per_km_fee, p_per_kg_fee, p_min_fee) > 1000000 then
    raise exception 'fare_invalid';
  end if;
  update public.transport_fare_settings
     set base_fee = p_base_fee, per_km_fee = p_per_km_fee, per_kg_fee = p_per_kg_fee, min_fee = p_min_fee,
         updated_at = now(), updated_by = (select auth.uid())
   where kind = upper(trim(coalesce(p_kind, '')));
  if not found then raise exception 'kind_invalid'; end if;
end $$;

-- ---------------------------------------------------------------------------
-- 4. Colonnes de suivi sur les demandes existantes
-- ---------------------------------------------------------------------------
alter table public.ride_requests
  add column if not exists provider_id uuid references public.service_providers(id),
  add column if not exists distance_km numeric,
  add column if not exists accepted_at timestamptz,
  add column if not exists completed_at timestamptz,
  add column if not exists updated_at timestamptz not null default now();
alter table public.freight_requests
  add column if not exists provider_id uuid references public.service_providers(id),
  add column if not exists accepted_quote_id uuid,
  add column if not exists updated_at timestamptz not null default now();
alter table public.parcels
  add column if not exists carrier_provider_id uuid references public.service_providers(id),
  add column if not exists fee numeric check (fee is null or fee >= 0),
  add column if not exists updated_at timestamptz not null default now();

create table if not exists public.transport_agent_locations (
  user_id uuid primary key references auth.users(id) on delete cascade,
  latitude double precision not null check (latitude between -90 and 90),
  longitude double precision not null check (longitude between -180 and 180),
  accuracy_m numeric,
  recorded_at timestamptz not null default now()
);
alter table public.transport_agent_locations enable row level security;
drop policy if exists transport_agent_locations_own on public.transport_agent_locations;
create policy transport_agent_locations_own on public.transport_agent_locations
  for select to authenticated using (user_id = (select auth.uid()));
revoke all on public.transport_agent_locations from anon;
revoke insert, update, delete on public.transport_agent_locations from authenticated;
grant select on public.transport_agent_locations to authenticated;

-- Prix estimé posé sur chaque course et chaque colis à la création.
create or replace function private.set_ride_fare() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v jsonb;
begin
  begin
    v := public.estimate_ride_fare(new.pickup, new.destination);
    new.distance_km := (v->>'distance_km')::numeric;
    if new.fare_estimate is null then new.fare_estimate := (v->>'fare')::numeric; end if;
  exception when others then null;
  end;
  return new;
end $$;
drop trigger if exists ride_requests_set_fare on public.ride_requests;
create trigger ride_requests_set_fare before insert on public.ride_requests
  for each row execute function private.set_ride_fare();

create or replace function private.set_parcel_fee() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.fee is null then
    begin
      new.fee := (public.estimate_parcel_fee(new.pickup_address, new.delivery_address, new.weight_kg)->>'fee')::numeric;
    exception when others then null;
    end;
  end if;
  return new;
end $$;
drop trigger if exists parcels_set_fee on public.parcels;
create trigger parcels_set_fee before insert on public.parcels
  for each row execute function private.set_parcel_fee();

-- ---------------------------------------------------------------------------
-- 5. Alertes : nouvelle demande → agents de ce type, disponibles, zone d'abord
-- ---------------------------------------------------------------------------
create or replace function private.notify_transport_agents(p_kind text, p_zone_hint text, p_title text,
                                                          p_body text, p_data jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare v_count integer;
begin
  -- D'abord les agents dont la zone apparaît dans l'adresse ; sinon tous.
  insert into public.notifications(user_id, type, title, body, data)
  select a.user_id, 'transport_agent_new_request', p_title, p_body,
         coalesce(p_data, '{}'::jsonb) || jsonb_build_object('type', 'transport_agent_new_request',
                                                             'route', '/agent-transport', 'kind', p_kind)
  from public.transport_agent_applications a
  where a.kind = p_kind and a.status = 'APPROVED' and a.available
    and p_zone_hint is not null and length(a.zone) >= 2
    and position(lower(a.zone) in lower(p_zone_hint)) > 0
  limit 200;
  get diagnostics v_count = row_count;
  if v_count = 0 then
    insert into public.notifications(user_id, type, title, body, data)
    select a.user_id, 'transport_agent_new_request', p_title, p_body,
           coalesce(p_data, '{}'::jsonb) || jsonb_build_object('type', 'transport_agent_new_request',
                                                               'route', '/agent-transport', 'kind', p_kind)
    from public.transport_agent_applications a
    where a.kind = p_kind and a.status = 'APPROVED' and a.available
    order by a.updated_at desc
    limit 200;
  end if;
end $$;

create or replace function private.on_transport_request_created() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_table_name = 'ride_requests' then
    perform private.notify_transport_agents('TAXI', new.destination->>'label', 'Nouvelle course de taxi',
      'Course proposée' || coalesce(' : ' || private.format_amount(new.fare_estimate) || ' F', '') || '.',
      jsonb_build_object('ride_id', new.id::text));
  elsif tg_table_name = 'freight_requests' then
    perform private.notify_transport_agents('FREIGHT', coalesce(new.pickup->>'label', '') || ' ' || coalesce(new.delivery->>'label', ''),
      'Nouvelle demande de fret',
      coalesce(new.pickup->>'label', 'Départ') || ' → ' || coalesce(new.delivery->>'label', 'Arrivée') || '. Envoyez votre devis.',
      jsonb_build_object('freight_request_id', new.id::text));
  elsif tg_table_name = 'parcels' then
    perform private.notify_transport_agents('PARCEL', coalesce(new.pickup_address->>'label', '') || ' ' || coalesce(new.delivery_address->>'label', ''),
      'Nouveau colis à transporter',
      coalesce(new.pickup_address->>'label', 'Départ') || ' → ' || coalesce(new.delivery_address->>'label', 'Arrivée')
        || coalesce(' : ' || private.format_amount(new.fee) || ' F', '') || '.',
      jsonb_build_object('parcel_id', new.id::text));
  elsif tg_table_name = 'mechanic_requests' then
    perform private.notify_transport_agents('MECHANIC', null, 'Nouveau dépannage demandé',
      'Un client a besoin d’un mécanicien. Envoyez votre devis.',
      jsonb_build_object('mechanic_request_id', new.id::text));
  end if;
  return new;
exception when others then
  return new;
end $$;

drop trigger if exists ride_requests_notify_agents on public.ride_requests;
create trigger ride_requests_notify_agents after insert on public.ride_requests
  for each row execute function private.on_transport_request_created();
drop trigger if exists freight_requests_notify_agents on public.freight_requests;
create trigger freight_requests_notify_agents after insert on public.freight_requests
  for each row execute function private.on_transport_request_created();
drop trigger if exists parcels_notify_agents on public.parcels;
create trigger parcels_notify_agents after insert on public.parcels
  for each row execute function private.on_transport_request_created();
drop trigger if exists mechanic_requests_notify_agents on public.mechanic_requests;
create trigger mechanic_requests_notify_agents after insert on public.mechanic_requests
  for each row execute function private.on_transport_request_created();

-- Location et bus : le propriétaire du véhicule ou la compagnie est prévenu.
create or replace function private.on_rental_or_bus_booking() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_owner uuid; v_label text;
begin
  if tg_table_name = 'vehicle_rental_bookings' then
    select private.provider_user_id(vr.provider_id), concat_ws(' ', vr.brand, vr.model)
      into v_owner, v_label
    from public.vehicle_rentals vr where vr.id = new.rental_id;
    perform private.vertical_notify(v_owner, 'transport_agent_new_request', 'Nouvelle demande de location',
      'Un client veut louer ' || coalesce(nullif(v_label, ''), 'votre véhicule') || '.',
      '/agent-transport', jsonb_build_object('kind', 'RENTAL', 'rental_booking_id', new.id::text));
  else
    select tc.owner_user_id into v_owner
    from public.transport_trips tt
    join public.transport_routes tr on tr.id = tt.route_id
    join public.transport_companies tc on tc.id = tr.company_id
    where tt.id = new.trip_id;
    perform private.vertical_notify(v_owner, 'transport_agent_new_request', 'Nouvelle réservation de bus',
      new.quantity || ' place(s) réservée(s), ' || private.format_amount(new.total_amount) || ' F à encaisser.',
      '/agent-transport', jsonb_build_object('kind', 'BUS', 'booking_id', new.id::text));
  end if;
  return new;
exception when others then
  return new;
end $$;
drop trigger if exists vehicle_rental_bookings_notify_owner on public.vehicle_rental_bookings;
create trigger vehicle_rental_bookings_notify_owner after insert on public.vehicle_rental_bookings
  for each row execute function private.on_rental_or_bus_booking();
drop trigger if exists transport_bookings_notify_company on public.transport_bookings;
create trigger transport_bookings_notify_company after insert on public.transport_bookings
  for each row execute function private.on_rental_or_bus_booking();

-- ---------------------------------------------------------------------------
-- 6. Validation par l'administration
-- ---------------------------------------------------------------------------
create or replace function public.admin_pending_transport_agents()
returns table(id uuid, user_id uuid, kind text, display_name text, zone text, phone text, vehicle_type text,
              plate_number text, vehicle_photo_path text, seat_count integer, vehicle_needed boolean,
              status text, created_at timestamptz)
language plpgsql stable security definer set search_path = 'pg_catalog', 'public' as $$
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'not_authorized' using errcode = '42501'; end if;
  return query
    select a.id, a.user_id, a.kind, a.display_name, a.zone, a.phone, a.vehicle_type, a.plate_number,
           a.vehicle_photo_path, a.seat_count, private.transport_agent_needs_vehicle(a.kind, a.vehicle_type),
           a.status, a.created_at
    from public.transport_agent_applications a
    where a.status = 'PENDING'
    order by a.created_at
    limit 200;
end $$;

create or replace function public.admin_review_transport_agent(p_application_id uuid, p_approve boolean,
                                                               p_reason text default null)
returns void language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare
  a public.transport_agent_applications%rowtype;
  v_provider uuid;
  v_company uuid;
  v_name text;
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'not_authorized' using errcode = '42501'; end if;
  perform private.require_recent_code();
  if not p_approve and (p_reason is null or length(trim(p_reason)) < 5) then
    raise exception 'reason_required';
  end if;

  select * into a from public.transport_agent_applications where id = p_application_id for update;
  if not found then raise exception 'application_not_found'; end if;

  if p_approve then
    if private.transport_agent_needs_vehicle(a.kind, a.vehicle_type)
       and (a.plate_number is null or a.vehicle_photo_path is null) then
      raise exception 'vehicle_details_missing';
    end if;
    if not exists (select 1 from public.kyc_submissions k
                   where k.user_id = a.user_id and k.status in ('PENDING', 'APPROVED')) then
      raise exception 'kyc_missing';
    end if;
  end if;

  update public.transport_agent_applications
     set status = case when p_approve then 'APPROVED' else 'REJECTED' end,
         review_note = case when p_approve then null else left(trim(p_reason), 200) end,
         reviewed_by = (select auth.uid()), reviewed_at = now(), updated_at = now()
   where id = a.id;

  if p_approve then
    update public.kyc_submissions
       set status = 'APPROVED', reject_reason = null, reviewed_by = (select auth.uid()), reviewed_at = now()
     where user_id = a.user_id and status = 'PENDING';

    -- Fiche prestataire (une par personne) et véhicule.
    insert into public.service_providers(user_id, provider_type, display_name, verification_status, active)
    values (a.user_id, a.kind, a.display_name, 'VERIFIED', true)
    on conflict (user_id) do update set verification_status = 'VERIFIED', active = true
    returning id into v_provider;
    if a.plate_number is not null and not exists (
         select 1 from public.provider_vehicles pv where pv.provider_id = v_provider and pv.registration = a.plate_number) then
      insert into public.provider_vehicles(provider_id, vehicle_type, registration, active)
      values (v_provider, coalesce(a.vehicle_type, a.kind), a.plate_number, true);
    end if;

    insert into public.user_roles(user_id, role)
    values (a.user_id, (case a.kind when 'TAXI' then 'DRIVER' when 'BUS' then 'TRANSPORT_COMPANY'
                                    when 'MECHANIC' then 'MECHANIC' else 'SERVICE_PROVIDER' end)::public.user_role)
    on conflict (user_id, role) do nothing;

    if a.kind = 'BUS' then
      select tc.id into v_company from public.transport_companies tc where tc.owner_user_id = a.user_id
      order by tc.created_at limit 1;
      if v_company is null then
        v_name := a.display_name;
        if exists (select 1 from public.transport_companies tc where tc.name = v_name) then
          v_name := v_name || ' (' || left(a.user_id::text, 4) || ')';
        end if;
        insert into public.transport_companies(owner_user_id, name, phone, verification_status, active)
        values (a.user_id, v_name, a.phone, 'VERIFIED', true) returning id into v_company;
      else
        update public.transport_companies set verification_status = 'VERIFIED', active = true,
               phone = coalesce(phone, a.phone)
         where id = v_company;
      end if;
      if a.plate_number is not null and not exists (
           select 1 from public.transport_vehicles tv where tv.company_id = v_company and tv.registration = a.plate_number) then
        insert into public.transport_vehicles(company_id, registration, seat_count, active)
        values (v_company, a.plate_number, coalesce(a.seat_count, 50), true);
      end if;
    elsif a.kind = 'MECHANIC' then
      insert into public.mechanics(user_id, display_name, phone, verification_status, active)
      values (a.user_id, a.display_name, a.phone, 'VERIFIED', true)
      on conflict (user_id) do update set verification_status = 'VERIFIED', active = true,
             display_name = excluded.display_name, phone = excluded.phone;
    end if;
  end if;

  perform private.vertical_notify(a.user_id,
    case when p_approve then 'transport_agent_approved' else 'transport_agent_rejected' end,
    case when p_approve then 'Compte d’agent validé' else 'Demande d’agent refusée' end,
    case when p_approve then 'Ouvrez l’espace transport pour voir les demandes.'
         else 'Motif : ' || left(trim(p_reason), 200) end,
    case when p_approve then '/agent-transport' else '/partenaire' end,
    jsonb_build_object('kind', a.kind));
end $$;

-- ---------------------------------------------------------------------------
-- 7. Espace agent : mes comptes, demandes ouvertes, mes courses
-- ---------------------------------------------------------------------------
create or replace function public.my_transport_agents() returns jsonb
language sql stable security definer set search_path = 'pg_catalog', 'public' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', a.id, 'kind', a.kind, 'display_name', a.display_name, 'zone', a.zone, 'phone', a.phone,
           'vehicle_type', a.vehicle_type, 'plate_number', a.plate_number,
           'has_vehicle_photo', a.vehicle_photo_path is not null,
           'vehicle_needed', private.transport_agent_needs_vehicle(a.kind, a.vehicle_type),
           'seat_count', a.seat_count, 'status', a.status, 'note', a.review_note, 'available', a.available,
           'rating', private.agent_rating(a.user_id)) order by a.created_at), '[]'::jsonb)
  from public.transport_agent_applications a where a.user_id = (select auth.uid());
$$;

create or replace function public.agent_share_location(p_latitude double precision, p_longitude double precision,
                                                       p_accuracy_m numeric default null)
returns void language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
begin
  perform private.require_active_account();
  if not exists (select 1 from public.transport_agent_applications a
                 where a.user_id = (select auth.uid()) and a.status = 'APPROVED') then
    raise exception 'agent_not_approved' using errcode = '42501';
  end if;
  if p_latitude not between -90 and 90 or p_longitude not between -180 and 180 then
    raise exception 'INVALID_LOCATION';
  end if;
  insert into public.transport_agent_locations(user_id, latitude, longitude, accuracy_m, recorded_at)
  values ((select auth.uid()), p_latitude, p_longitude, p_accuracy_m, now())
  on conflict (user_id) do update set latitude = excluded.latitude, longitude = excluded.longitude,
         accuracy_m = excluded.accuracy_m, recorded_at = now();
end $$;

create or replace function public.agent_open_requests(p_kind text) returns jsonb
language plpgsql stable security definer set search_path = 'pg_catalog', 'public' as $$
declare
  v_kind text := upper(trim(coalesce(p_kind, '')));
  v_user uuid := (select auth.uid());
  v_provider uuid;
  v_mechanic uuid;
  l public.transport_agent_locations%rowtype;
  v jsonb;
begin
  perform private.require_transport_agent(v_kind);
  v_provider := private.my_provider_id();
  select * into l from public.transport_agent_locations where user_id = v_user;

  if v_kind = 'TAXI' then
    select coalesce(jsonb_agg(x order by (x->>'created_at') desc), '[]'::jsonb) into v from (
      select jsonb_build_object('id', r.id, 'kind', 'TAXI', 'status', r.status,
        'from', coalesce(r.pickup->>'label', 'Position du client'), 'to', coalesce(r.destination->>'label', 'Destination'),
        'price', r.fare_estimate, 'distance_km', r.distance_km,
        'pickup_km', private.geo_km(l.latitude, l.longitude, private.jsonb_lat(r.pickup), private.jsonb_lng(r.pickup)),
        'pickup', r.pickup, 'destination', r.destination, 'created_at', r.created_at) x
      from public.ride_requests r
      where r.status in ('REQUESTED', 'MATCHING') and r.provider_id is null
        and r.created_at > now() - interval '2 hours' and r.customer_id <> v_user
      limit 50) s;
  elsif v_kind = 'FREIGHT' then
    select coalesce(jsonb_agg(x order by (x->>'created_at') desc), '[]'::jsonb) into v from (
      select jsonb_build_object('id', f.id, 'kind', 'FREIGHT', 'status', f.status,
        'from', coalesce(f.pickup->>'label', 'Départ'), 'to', coalesce(f.delivery->>'label', 'Arrivée'),
        'weight_kg', f.weight_kg, 'volume_m3', f.volume_m3, 'description', f.description,
        'my_quote', (select q.amount from public.freight_quotes q
                     where q.request_id = f.id and q.provider_id = v_provider and q.status = 'PROPOSED' limit 1),
        'quotes', (select count(*) from public.freight_quotes q where q.request_id = f.id and q.status = 'PROPOSED'),
        'created_at', f.created_at) x
      from public.freight_requests f
      where f.status in ('OPEN', 'QUOTED') and f.provider_id is null
        and f.created_at > now() - interval '14 days' and f.customer_id <> v_user
      limit 50) s;
  elsif v_kind = 'PARCEL' then
    select coalesce(jsonb_agg(x order by (x->>'created_at') desc), '[]'::jsonb) into v from (
      select jsonb_build_object('id', p.id, 'kind', 'PARCEL', 'status', p.status,
        'from', coalesce(p.pickup_address->>'label', 'Départ'), 'to', coalesce(p.delivery_address->>'label', 'Arrivée'),
        'price', p.fee, 'weight_kg', p.weight_kg, 'created_at', p.created_at) x
      from public.parcels p
      where p.status = 'CREATED' and p.carrier_provider_id is null
        and p.created_at > now() - interval '14 days' and p.sender_id <> v_user
      limit 50) s;
  elsif v_kind = 'MECHANIC' then
    select m.id into v_mechanic from public.mechanics m where m.user_id = v_user;
    select coalesce(jsonb_agg(x order by (x->>'created_at') desc), '[]'::jsonb) into v from (
      select jsonb_build_object('id', mr.id, 'kind', 'MECHANIC', 'status', mr.status,
        'from', 'Dépannage ' || coalesce(mr.vehicle_type, ''), 'to', coalesce(mr.problem_type, 'Panne'),
        'description', mr.description,
        'pickup_km', private.geo_km(l.latitude, l.longitude, mr.latitude, mr.longitude),
        'my_quote', (select q.amount from public.mechanic_quotes q
                     where q.request_id = mr.id and q.mechanic_id = v_mechanic and q.status = 'PENDING' limit 1),
        'created_at', mr.created_at) x
      from public.mechanic_requests mr
      where mr.status = 'OPEN' and mr.created_at > now() - interval '2 days' and mr.customer_id <> v_user
      limit 50) s;
  elsif v_kind = 'RENTAL' then
    select coalesce(jsonb_agg(x order by (x->>'created_at') desc), '[]'::jsonb) into v from (
      select jsonb_build_object('id', b.id, 'kind', 'RENTAL', 'status', b.status,
        'from', concat_ws(' ', vr.brand, vr.model, vr.registration), 'to',
          to_char(b.starts_at at time zone 'Africa/Ouagadougou', 'DD/MM') || ' → ' ||
          to_char(b.ends_at at time zone 'Africa/Ouagadougou', 'DD/MM'),
        'price', b.total_amount, 'customer_name', private.user_label(b.customer_id),
        'created_at', b.starts_at) x
      from public.vehicle_rental_bookings b
      join public.vehicle_rentals vr on vr.id = b.rental_id
      where vr.provider_id = v_provider and b.status = 'REQUESTED'
      limit 50) s;
  else
    v := '[]'::jsonb;
  end if;
  return v;
end $$;

create or replace function public.agent_my_jobs(p_kind text) returns jsonb
language plpgsql stable security definer set search_path = 'pg_catalog', 'public' as $$
declare
  v_kind text := upper(trim(coalesce(p_kind, '')));
  v_user uuid := (select auth.uid());
  v_provider uuid;
  v jsonb;
begin
  perform private.require_transport_agent(v_kind);
  v_provider := private.my_provider_id();

  if v_kind = 'TAXI' then
    select coalesce(jsonb_agg(x order by (x->>'created_at') desc), '[]'::jsonb) into v from (
      select jsonb_build_object('id', r.id, 'kind', 'TAXI', 'status', r.status,
        'from', coalesce(r.pickup->>'label', 'Position du client'), 'to', coalesce(r.destination->>'label', 'Destination'),
        'price', r.fare_estimate, 'distance_km', r.distance_km, 'pickup', r.pickup, 'destination', r.destination,
        'customer_name', private.user_label(r.customer_id),
        'customer_phone', case when r.status in ('ASSIGNED', 'DRIVER_ARRIVING', 'IN_RIDE') then private.user_phone(r.customer_id) end,
        'created_at', r.created_at) x
      from public.ride_requests r
      where r.provider_id = v_provider and (r.status not in ('COMPLETED', 'CANCELLED') or r.updated_at > now() - interval '7 days')
      limit 50) s;
  elsif v_kind = 'FREIGHT' then
    select coalesce(jsonb_agg(x order by (x->>'created_at') desc), '[]'::jsonb) into v from (
      select jsonb_build_object('id', f.id, 'kind', 'FREIGHT', 'status', f.status,
        'from', coalesce(f.pickup->>'label', 'Départ'), 'to', coalesce(f.delivery->>'label', 'Arrivée'),
        'price', (select q.amount from public.freight_quotes q where q.id = f.accepted_quote_id),
        'weight_kg', f.weight_kg, 'description', f.description,
        'customer_name', private.user_label(f.customer_id),
        'customer_phone', case when f.status in ('ASSIGNED', 'IN_TRANSIT') then private.user_phone(f.customer_id) end,
        'created_at', f.created_at) x
      from public.freight_requests f
      where f.provider_id = v_provider and (f.status not in ('DELIVERED', 'CANCELLED') or f.updated_at > now() - interval '7 days')
      limit 50) s;
  elsif v_kind = 'PARCEL' then
    select coalesce(jsonb_agg(x order by (x->>'created_at') desc), '[]'::jsonb) into v from (
      select jsonb_build_object('id', p.id, 'kind', 'PARCEL', 'status', p.status, 'tracking_code', p.tracking_code,
        'from', coalesce(p.pickup_address->>'label', 'Départ'), 'to', coalesce(p.delivery_address->>'label', 'Arrivée'),
        'price', p.fee, 'weight_kg', p.weight_kg,
        'customer_name', private.user_label(p.sender_id),
        'customer_phone', case when p.status in ('READY', 'PICKED_UP', 'IN_TRANSIT') then private.user_phone(p.sender_id) end,
        'recipient_name', p.recipient_name,
        'recipient_phone', case when p.status in ('READY', 'PICKED_UP', 'IN_TRANSIT') then p.recipient_phone end,
        'created_at', p.created_at) x
      from public.parcels p
      where p.carrier_provider_id = v_provider
        and (p.status not in ('DELIVERED', 'RETURNED', 'CANCELLED', 'LOST', 'DAMAGED') or p.updated_at > now() - interval '7 days')
      limit 50) s;
  elsif v_kind = 'MECHANIC' then
    select coalesce(jsonb_agg(x order by (x->>'created_at') desc), '[]'::jsonb) into v from (
      select jsonb_build_object('id', mr.id, 'kind', 'MECHANIC', 'status', mr.status,
        'from', 'Dépannage ' || coalesce(mr.vehicle_type, ''), 'to', coalesce(mr.problem_type, 'Panne'),
        'description', mr.description, 'price', q.amount,
        'pickup', jsonb_build_object('latitude', mr.latitude, 'longitude', mr.longitude),
        'customer_name', private.user_label(mr.customer_id),
        'customer_phone', case when mr.status not in ('COMPLETED', 'CANCELLED') then private.user_phone(mr.customer_id) end,
        'created_at', mr.created_at) x
      from public.mechanic_requests mr
      join public.mechanic_quotes q on q.request_id = mr.id and q.status = 'ACCEPTED'
      join public.mechanics m on m.id = q.mechanic_id and m.user_id = v_user
      where mr.status not in ('COMPLETED', 'CANCELLED') or mr.created_at > now() - interval '7 days'
      limit 50) s;
  elsif v_kind = 'RENTAL' then
    select jsonb_build_object(
      'jobs', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'kind', 'RENTAL', 'status', b.status,
          'from', concat_ws(' ', vr.brand, vr.model, vr.registration),
          'to', to_char(b.starts_at at time zone 'Africa/Ouagadougou', 'DD/MM') || ' → ' ||
                to_char(b.ends_at at time zone 'Africa/Ouagadougou', 'DD/MM'),
          'price', b.total_amount, 'customer_name', private.user_label(b.customer_id),
          'customer_phone', case when b.status in ('CONFIRMED', 'ACTIVE') then private.user_phone(b.customer_id) end,
          'created_at', b.starts_at) order by b.starts_at desc)
        from public.vehicle_rental_bookings b join public.vehicle_rentals vr on vr.id = b.rental_id
        where vr.provider_id = v_provider and b.status <> 'REQUESTED'
          and (b.status not in ('COMPLETED', 'CANCELLED') or b.ends_at > now() - interval '30 days')), '[]'::jsonb),
      'vehicles', coalesce((select jsonb_agg(jsonb_build_object('id', vr.id, 'vehicle_type', vr.vehicle_type,
          'brand', vr.brand, 'model', vr.model, 'registration', vr.registration, 'daily_price', vr.daily_price,
          'deposit_amount', vr.deposit_amount, 'active', vr.active) order by vr.brand)
        from public.vehicle_rentals vr where vr.provider_id = v_provider), '[]'::jsonb)) into v;
  else
    v := '[]'::jsonb;
  end if;
  return v;
end $$;

create or replace function public.agent_earnings_summary() returns jsonb
language sql stable security definer set search_path = 'pg_catalog', 'public' as $$
  select jsonb_build_object(
    'today', coalesce(sum(e.amount) filter (where (e.created_at at time zone 'Africa/Ouagadougou')::date
                                                  = (now() at time zone 'Africa/Ouagadougou')::date), 0),
    'month', coalesce(sum(e.amount) filter (where date_trunc('month', e.created_at at time zone 'Africa/Ouagadougou')
                                                  = date_trunc('month', now() at time zone 'Africa/Ouagadougou')), 0),
    'total', coalesce(sum(e.amount), 0),
    'jobs', count(*),
    'rating', private.agent_rating((select auth.uid())))
  from public.transport_agent_earnings e where e.user_id = (select auth.uid());
$$;

-- ---------------------------------------------------------------------------
-- 8. Taxi
-- ---------------------------------------------------------------------------
create or replace function public.agent_accept_ride(p_ride_id uuid) returns void
language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare r public.ride_requests%rowtype; v_provider uuid;
begin
  perform private.require_transport_agent('TAXI');
  v_provider := private.my_provider_id();
  select * into r from public.ride_requests where id = p_ride_id for update;
  if not found then raise exception 'ride_not_found'; end if;
  if r.customer_id = (select auth.uid()) then raise exception 'not_authorized' using errcode = '42501'; end if;
  if r.status not in ('REQUESTED', 'MATCHING') or r.provider_id is not null then raise exception 'ride_taken'; end if;
  update public.ride_requests set status = 'ASSIGNED', provider_id = v_provider, accepted_at = now(), updated_at = now()
   where id = r.id;
  insert into public.ride_assignments(ride_request_id, provider_id, status) values (r.id, v_provider, 'ACCEPTED');
  perform private.vertical_notify(r.customer_id, 'ride_update', 'Chauffeur trouvé',
    'Un chauffeur a accepté votre course. Suivez-le dans « Mes trajets ».', '/mes-transports',
    jsonb_build_object('ride_id', r.id::text));
end $$;

create or replace function public.agent_update_ride(p_ride_id uuid, p_status text) returns void
language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare r public.ride_requests%rowtype; v_status text := upper(trim(coalesce(p_status, '')));
begin
  perform private.require_transport_agent('TAXI');
  select * into r from public.ride_requests where id = p_ride_id for update;
  if not found or r.provider_id is distinct from private.my_provider_id() then
    raise exception 'not_authorized' using errcode = '42501';
  end if;
  if v_status = 'RELEASE' then
    -- Le chauffeur rend la course avant le départ : elle repart pour les autres chauffeurs.
    if r.status not in ('ASSIGNED', 'DRIVER_ARRIVING') then raise exception 'status_invalid'; end if;
    update public.ride_assignments set status = 'REJECTED' where ride_request_id = r.id and status = 'ACCEPTED';
    update public.ride_requests set status = 'REQUESTED', provider_id = null, accepted_at = null, updated_at = now()
     where id = r.id;
    perform private.notify_transport_agents('TAXI', r.destination->>'label', 'Course de nouveau disponible',
      'Course proposée' || coalesce(' : ' || private.format_amount(r.fare_estimate) || ' F', '') || '.',
      jsonb_build_object('ride_id', r.id::text));
    perform private.vertical_notify(r.customer_id, 'ride_update', 'Nouveau chauffeur recherché',
      'Le chauffeur ne peut plus venir. Nous cherchons un autre chauffeur.', '/mes-transports',
      jsonb_build_object('ride_id', r.id::text));
    return;
  end if;
  if not ((r.status = 'ASSIGNED' and v_status = 'DRIVER_ARRIVING')
       or (r.status in ('ASSIGNED', 'DRIVER_ARRIVING') and v_status = 'IN_RIDE')
       or (r.status = 'IN_RIDE' and v_status = 'COMPLETED')) then
    raise exception 'status_invalid';
  end if;
  update public.ride_requests
     set status = v_status, updated_at = now(),
         completed_at = case when v_status = 'COMPLETED' then now() else completed_at end
   where id = r.id;
  if v_status = 'COMPLETED' then
    update public.ride_assignments set status = 'COMPLETED' where ride_request_id = r.id and status = 'ACCEPTED';
    perform private.record_agent_earning((select auth.uid()), 'TAXI', 'ride', r.id, coalesce(r.fare_estimate, 0));
  end if;
  perform private.vertical_notify(r.customer_id, 'ride_update',
    case v_status when 'DRIVER_ARRIVING' then 'Votre chauffeur arrive' when 'IN_RIDE' then 'Course commencée'
                  else 'Course terminée' end,
    case v_status when 'COMPLETED' then 'Merci ! Vous pouvez noter votre chauffeur.'
                  else 'Suivez votre chauffeur dans « Mes trajets ».' end,
    '/mes-transports', jsonb_build_object('ride_id', r.id::text));
end $$;

create or replace function public.cancel_ride_request(p_ride_id uuid) returns void
language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare r public.ride_requests%rowtype;
begin
  perform private.require_active_account();
  select * into r from public.ride_requests where id = p_ride_id for update;
  if not found or r.customer_id <> (select auth.uid()) then raise exception 'not_authorized' using errcode = '42501'; end if;
  if r.status not in ('REQUESTED', 'MATCHING', 'ASSIGNED', 'DRIVER_ARRIVING') then raise exception 'status_invalid'; end if;
  update public.ride_requests set status = 'CANCELLED', updated_at = now() where id = r.id;
  update public.ride_assignments set status = 'REJECTED' where ride_request_id = r.id and status = 'ACCEPTED';
  if r.provider_id is not null then
    perform private.vertical_notify(private.provider_user_id(r.provider_id), 'ride_update', 'Course annulée',
      'Le client a annulé la course.', '/agent-transport', jsonb_build_object('ride_id', r.id::text, 'kind', 'TAXI'));
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 9. Fret
-- ---------------------------------------------------------------------------
create or replace function public.agent_quote_freight(p_request_id uuid, p_amount numeric) returns uuid
language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare f public.freight_requests%rowtype; v_provider uuid; v_id uuid;
begin
  perform private.require_transport_agent('FREIGHT');
  v_provider := private.my_provider_id();
  if p_amount is null or p_amount <= 0 or p_amount > 100000000 then raise exception 'amount_invalid'; end if;
  select * into f from public.freight_requests where id = p_request_id for update;
  if not found then raise exception 'request_not_found'; end if;
  if f.customer_id = (select auth.uid()) then raise exception 'not_authorized' using errcode = '42501'; end if;
  if f.status not in ('OPEN', 'QUOTED') then raise exception 'request_closed'; end if;
  update public.freight_quotes set status = 'EXPIRED'
   where request_id = f.id and provider_id = v_provider and status = 'PROPOSED';
  insert into public.freight_quotes(request_id, provider_id, amount, status)
  values (f.id, v_provider, round(p_amount), 'PROPOSED') returning id into v_id;
  update public.freight_requests set status = 'QUOTED', updated_at = now() where id = f.id;
  perform private.vertical_notify(f.customer_id, 'freight_update', 'Nouveau devis de fret',
    'Un transporteur propose ' || private.format_amount(round(p_amount)) || ' F. Comparez dans « Mes trajets ».',
    '/mes-transports', jsonb_build_object('freight_request_id', f.id::text));
  return v_id;
end $$;

create or replace function public.accept_freight_quote(p_quote_id uuid) returns void
language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare q public.freight_quotes%rowtype; f public.freight_requests%rowtype;
begin
  perform private.require_active_account();
  select * into q from public.freight_quotes where id = p_quote_id for update;
  if not found or q.status <> 'PROPOSED' then raise exception 'quote_not_available'; end if;
  select * into f from public.freight_requests where id = q.request_id for update;
  if f.customer_id <> (select auth.uid()) then raise exception 'not_authorized' using errcode = '42501'; end if;
  if f.status not in ('OPEN', 'QUOTED') then raise exception 'request_closed'; end if;
  update public.freight_quotes set status = 'ACCEPTED' where id = q.id;
  update public.freight_quotes set status = 'REJECTED' where request_id = f.id and id <> q.id and status = 'PROPOSED';
  update public.freight_requests set status = 'ASSIGNED', provider_id = q.provider_id, accepted_quote_id = q.id,
         updated_at = now() where id = f.id;
  perform private.vertical_notify(private.provider_user_id(q.provider_id), 'freight_update', 'Devis accepté',
    'Votre devis de ' || private.format_amount(q.amount) || ' F est accepté. Appelez le client.',
    '/agent-transport', jsonb_build_object('freight_request_id', f.id::text, 'kind', 'FREIGHT'));
end $$;

create or replace function public.agent_update_freight(p_request_id uuid, p_status text) returns void
language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare f public.freight_requests%rowtype; v_status text := upper(trim(coalesce(p_status, '')));
begin
  perform private.require_transport_agent('FREIGHT');
  select * into f from public.freight_requests where id = p_request_id for update;
  if not found or f.provider_id is distinct from private.my_provider_id() then
    raise exception 'not_authorized' using errcode = '42501';
  end if;
  if not ((f.status = 'ASSIGNED' and v_status = 'IN_TRANSIT') or (f.status = 'IN_TRANSIT' and v_status = 'DELIVERED')) then
    raise exception 'status_invalid';
  end if;
  update public.freight_requests set status = v_status, updated_at = now() where id = f.id;
  if v_status = 'DELIVERED' then
    perform private.record_agent_earning((select auth.uid()), 'FREIGHT', 'freight', f.id,
      coalesce((select amount from public.freight_quotes where id = f.accepted_quote_id), 0));
  end if;
  perform private.vertical_notify(f.customer_id, 'freight_update',
    case v_status when 'IN_TRANSIT' then 'Marchandise en route' else 'Marchandise livrée' end,
    case v_status when 'IN_TRANSIT' then 'Le transporteur a chargé votre marchandise.'
                  else 'Merci ! Vous pouvez noter le transporteur.' end,
    '/mes-transports', jsonb_build_object('freight_request_id', f.id::text));
end $$;

create or replace function public.cancel_freight_request(p_request_id uuid) returns void
language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare f public.freight_requests%rowtype;
begin
  perform private.require_active_account();
  select * into f from public.freight_requests where id = p_request_id for update;
  if not found or f.customer_id <> (select auth.uid()) then raise exception 'not_authorized' using errcode = '42501'; end if;
  if f.status not in ('OPEN', 'QUOTED', 'ASSIGNED') then raise exception 'status_invalid'; end if;
  update public.freight_requests set status = 'CANCELLED', updated_at = now() where id = f.id;
  update public.freight_quotes set status = 'REJECTED' where request_id = f.id and status in ('PROPOSED', 'ACCEPTED');
  if f.provider_id is not null then
    perform private.vertical_notify(private.provider_user_id(f.provider_id), 'freight_update', 'Fret annulé',
      'Le client a annulé sa demande de fret.', '/agent-transport',
      jsonb_build_object('freight_request_id', f.id::text, 'kind', 'FREIGHT'));
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 10. Colis
-- ---------------------------------------------------------------------------
create or replace function public.agent_take_parcel(p_parcel_id uuid) returns void
language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare p public.parcels%rowtype; v_provider uuid;
begin
  perform private.require_transport_agent('PARCEL');
  v_provider := private.my_provider_id();
  select * into p from public.parcels where id = p_parcel_id for update;
  if not found then raise exception 'parcel_not_found'; end if;
  if p.sender_id = (select auth.uid()) then raise exception 'not_authorized' using errcode = '42501'; end if;
  if p.status <> 'CREATED' or p.carrier_provider_id is not null then raise exception 'parcel_taken'; end if;
  update public.parcels set status = 'READY', carrier_provider_id = v_provider, updated_at = now() where id = p.id;
  insert into public.parcel_events(parcel_id, actor_id, status, metadata)
  values (p.id, (select auth.uid()), 'READY', jsonb_build_object('event', 'carrier_assigned'));
  perform private.vertical_notify(p.sender_id, 'parcel_update', 'Transporteur trouvé',
    'Un transporteur va récupérer votre colis ' || p.tracking_code || '.', '/mes-transports',
    jsonb_build_object('parcel_id', p.id::text));
end $$;

create or replace function public.agent_update_parcel(p_parcel_id uuid, p_status text,
                                                      p_latitude double precision default null,
                                                      p_longitude double precision default null)
returns void language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare p public.parcels%rowtype; v_status text := upper(trim(coalesce(p_status, '')));
begin
  perform private.require_transport_agent('PARCEL');
  select * into p from public.parcels where id = p_parcel_id for update;
  if not found or p.carrier_provider_id is distinct from private.my_provider_id() then
    raise exception 'not_authorized' using errcode = '42501';
  end if;
  if v_status = 'RELEASE' then
    if p.status <> 'READY' then raise exception 'status_invalid'; end if;
    update public.parcels set status = 'CREATED', carrier_provider_id = null, updated_at = now() where id = p.id;
    insert into public.parcel_events(parcel_id, actor_id, status, metadata)
    values (p.id, (select auth.uid()), 'CREATED', jsonb_build_object('event', 'carrier_released'));
    perform private.notify_transport_agents('PARCEL', coalesce(p.pickup_address->>'label', ''), 'Colis de nouveau disponible',
      coalesce(p.pickup_address->>'label', 'Départ') || ' → ' || coalesce(p.delivery_address->>'label', 'Arrivée') || '.',
      jsonb_build_object('parcel_id', p.id::text));
    return;
  end if;
  if not ((p.status = 'READY' and v_status = 'PICKED_UP')
       or (p.status = 'PICKED_UP' and v_status = 'IN_TRANSIT')
       or (p.status in ('PICKED_UP', 'IN_TRANSIT') and v_status in ('DELIVERED', 'RETURNED'))) then
    raise exception 'status_invalid';
  end if;
  update public.parcels set status = v_status, updated_at = now() where id = p.id;
  insert into public.parcel_events(parcel_id, actor_id, status, latitude, longitude, metadata)
  values (p.id, (select auth.uid()), v_status, p_latitude, p_longitude, '{}'::jsonb);
  if v_status = 'DELIVERED' then
    perform private.record_agent_earning((select auth.uid()), 'PARCEL', 'parcel', p.id, coalesce(p.fee, 0));
  end if;
  perform private.vertical_notify(p.sender_id, 'parcel_update',
    case v_status when 'PICKED_UP' then 'Colis récupéré' when 'IN_TRANSIT' then 'Colis en route'
                  when 'DELIVERED' then 'Colis livré' else 'Colis rapporté' end,
    'Colis ' || p.tracking_code || ' : ' ||
      case v_status when 'PICKED_UP' then 'le transporteur l’a récupéré.' when 'IN_TRANSIT' then 'en route.'
                    when 'DELIVERED' then 'remis au destinataire.' else 'rapporté au point de départ.' end,
    '/mes-transports', jsonb_build_object('parcel_id', p.id::text));
end $$;

create or replace function public.cancel_parcel(p_parcel_id uuid) returns void
language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare p public.parcels%rowtype;
begin
  perform private.require_active_account();
  select * into p from public.parcels where id = p_parcel_id for update;
  if not found or p.sender_id <> (select auth.uid()) then raise exception 'not_authorized' using errcode = '42501'; end if;
  if p.status not in ('CREATED', 'READY') then raise exception 'status_invalid'; end if;
  update public.parcels set status = 'CANCELLED', updated_at = now() where id = p.id;
  insert into public.parcel_events(parcel_id, actor_id, status, metadata)
  values (p.id, (select auth.uid()), 'CANCELLED', jsonb_build_object('event', 'sender_cancelled'));
  if p.carrier_provider_id is not null then
    perform private.vertical_notify(private.provider_user_id(p.carrier_provider_id), 'parcel_update', 'Colis annulé',
      'L’expéditeur a annulé le colis ' || p.tracking_code || '.', '/agent-transport',
      jsonb_build_object('parcel_id', p.id::text, 'kind', 'PARCEL'));
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 11. Location de véhicules
-- ---------------------------------------------------------------------------
create or replace function public.agent_add_rental_vehicle(p_vehicle_type text, p_brand text, p_model text,
                                                           p_registration text, p_daily_price numeric,
                                                           p_deposit_amount numeric default 0)
returns uuid language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare v_id uuid;
begin
  perform private.require_transport_agent('RENTAL');
  if length(trim(coalesce(p_vehicle_type, ''))) < 2 then raise exception 'vehicle_type_required'; end if;
  if p_daily_price is null or p_daily_price <= 0 or p_daily_price > 10000000 then raise exception 'price_invalid'; end if;
  if coalesce(p_deposit_amount, 0) < 0 or coalesce(p_deposit_amount, 0) > 100000000 then raise exception 'price_invalid'; end if;
  insert into public.vehicle_rentals(provider_id, vehicle_type, brand, model, registration, daily_price,
                                     deposit_amount, active, verification_status)
  values (private.my_provider_id(), upper(trim(p_vehicle_type)), nullif(trim(coalesce(p_brand, '')), ''),
          nullif(trim(coalesce(p_model, '')), ''), nullif(upper(trim(coalesce(p_registration, ''))), ''),
          round(p_daily_price), round(coalesce(p_deposit_amount, 0)), true, 'VERIFIED')
  returning id into v_id;
  return v_id;
end $$;

create or replace function public.agent_set_rental_vehicle_active(p_rental_id uuid, p_active boolean) returns void
language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
begin
  perform private.require_transport_agent('RENTAL');
  update public.vehicle_rentals set active = coalesce(p_active, false)
   where id = p_rental_id and provider_id = private.my_provider_id();
  if not found then raise exception 'not_authorized' using errcode = '42501'; end if;
end $$;

create or replace function public.agent_update_rental(p_booking_id uuid, p_status text) returns void
language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare b public.vehicle_rental_bookings%rowtype; v_status text := upper(trim(coalesce(p_status, '')));
begin
  perform private.require_transport_agent('RENTAL');
  select b0.* into b from public.vehicle_rental_bookings b0
  join public.vehicle_rentals vr on vr.id = b0.rental_id
  where b0.id = p_booking_id and vr.provider_id = private.my_provider_id()
  for update of b0;
  if not found then raise exception 'not_authorized' using errcode = '42501'; end if;
  if not ((b.status = 'REQUESTED' and v_status in ('CONFIRMED', 'CANCELLED'))
       or (b.status = 'CONFIRMED' and v_status in ('ACTIVE', 'CANCELLED'))
       or (b.status = 'ACTIVE' and v_status = 'COMPLETED')) then
    raise exception 'status_invalid';
  end if;
  update public.vehicle_rental_bookings set status = v_status where id = b.id;
  if v_status = 'COMPLETED' then
    perform private.record_agent_earning((select auth.uid()), 'RENTAL', 'rental', b.id, b.total_amount);
  end if;
  perform private.vertical_notify(b.customer_id, 'rental_update',
    case v_status when 'CONFIRMED' then 'Location confirmée' when 'ACTIVE' then 'Location commencée'
                  when 'COMPLETED' then 'Location terminée' else 'Location refusée' end,
    case v_status when 'CONFIRMED' then 'Le loueur confirme votre location de ' || private.format_amount(b.total_amount) || ' F.'
                  when 'COMPLETED' then 'Merci ! Vous pouvez noter le loueur.'
                  when 'ACTIVE' then 'Bonne route.' else 'Le loueur ne peut pas accepter cette location.' end,
    '/mes-transports', jsonb_build_object('rental_booking_id', b.id::text));
end $$;

-- ---------------------------------------------------------------------------
-- 12. Mécaniciens
-- ---------------------------------------------------------------------------
create or replace function public.agent_quote_mechanic(p_request_id uuid, p_amount numeric, p_diagnosis text default null)
returns uuid language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare r public.mechanic_requests%rowtype; v_mechanic uuid; v_id uuid;
begin
  perform private.require_transport_agent('MECHANIC');
  select m.id into v_mechanic from public.mechanics m where m.user_id = (select auth.uid()) and m.active;
  if v_mechanic is null then raise exception 'agent_not_approved' using errcode = '42501'; end if;
  if p_amount is null or p_amount <= 0 or p_amount > 10000000 then raise exception 'amount_invalid'; end if;
  select * into r from public.mechanic_requests where id = p_request_id for update;
  if not found then raise exception 'request_not_found'; end if;
  if r.customer_id = (select auth.uid()) then raise exception 'not_authorized' using errcode = '42501'; end if;
  if r.status <> 'OPEN' then raise exception 'request_closed'; end if;
  update public.mechanic_quotes set status = 'EXPIRED'
   where request_id = r.id and mechanic_id = v_mechanic and status = 'PENDING';
  insert into public.mechanic_quotes(request_id, mechanic_id, amount, currency, diagnosis, status, expires_at)
  values (r.id, v_mechanic, round(p_amount), 'XOF', nullif(left(trim(coalesce(p_diagnosis, '')), 500), ''),
          'PENDING', now() + interval '24 hours')
  returning id into v_id;
  perform private.vertical_notify(r.customer_id, 'mechanic_quote', 'Nouveau devis de mécanicien',
    'Un mécanicien propose ' || private.format_amount(round(p_amount)) || ' F.', '/mechanics',
    jsonb_build_object('mechanic_request_id', r.id::text));
  return v_id;
end $$;

create or replace function public.agent_update_mechanic(p_request_id uuid, p_status text) returns void
language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare r public.mechanic_requests%rowtype; v_status text := upper(trim(coalesce(p_status, ''))); v_amount numeric;
begin
  perform private.require_transport_agent('MECHANIC');
  select * into r from public.mechanic_requests where id = p_request_id for update;
  select q.amount into v_amount from public.mechanic_quotes q join public.mechanics m on m.id = q.mechanic_id
   where q.request_id = p_request_id and q.status = 'ACCEPTED' and m.user_id = (select auth.uid());
  if r.id is null or v_amount is null then raise exception 'not_authorized' using errcode = '42501'; end if;
  if not ((r.status = 'ACCEPTED' and v_status = 'ON_ROUTE')
       or (r.status in ('ACCEPTED', 'ON_ROUTE') and v_status = 'ARRIVED')
       or (r.status in ('ARRIVED', 'DIAGNOSING') and v_status = 'REPAIRING')
       or (r.status in ('ARRIVED', 'DIAGNOSING', 'REPAIRING') and v_status = 'COMPLETED')) then
    raise exception 'status_invalid';
  end if;
  update public.mechanic_requests set status = v_status where id = r.id;
  if v_status = 'COMPLETED' then
    perform private.record_agent_earning((select auth.uid()), 'MECHANIC', 'mechanic', r.id, v_amount);
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 13. Compagnies de bus
-- ---------------------------------------------------------------------------
create or replace function private.my_company_id() returns uuid
language sql stable security definer set search_path = '' as $$
  select tc.id from public.transport_companies tc
  where tc.owner_user_id = auth.uid() and tc.active and tc.verification_status = 'VERIFIED'
  order by tc.created_at limit 1;
$$;

create or replace function private.require_company() returns uuid
language plpgsql stable security definer set search_path = '' as $$
declare v uuid;
begin
  perform private.require_transport_agent('BUS');
  v := private.my_company_id();
  if v is null then raise exception 'company_not_found' using errcode = '42501'; end if;
  return v;
end $$;

create or replace function public.company_add_route(p_from text, p_to text, p_price numeric,
                                                    p_duration_minutes integer default null)
returns uuid language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare v_company uuid := private.require_company(); v_from uuid; v_to uuid; v_id uuid;
begin
  if length(trim(coalesce(p_from, ''))) < 2 or length(trim(coalesce(p_to, ''))) < 2
     or lower(trim(p_from)) = lower(trim(p_to)) then
    raise exception 'stations_invalid';
  end if;
  if p_price is null or p_price <= 0 or p_price > 1000000 then raise exception 'price_invalid'; end if;
  if p_duration_minutes is not null and p_duration_minutes not between 5 and 4320 then raise exception 'duration_invalid'; end if;
  select id into v_from from public.transport_stations where company_id = v_company and lower(name) = lower(trim(p_from)) limit 1;
  if v_from is null then
    insert into public.transport_stations(company_id, name) values (v_company, trim(p_from)) returning id into v_from;
  end if;
  select id into v_to from public.transport_stations where company_id = v_company and lower(name) = lower(trim(p_to)) limit 1;
  if v_to is null then
    insert into public.transport_stations(company_id, name) values (v_company, trim(p_to)) returning id into v_to;
  end if;
  insert into public.transport_routes(company_id, departure_station_id, arrival_station_id, duration_minutes, base_price, active)
  values (v_company, v_from, v_to, p_duration_minutes, round(p_price), true) returning id into v_id;
  return v_id;
end $$;

create or replace function public.company_add_vehicle(p_registration text, p_seat_count integer)
returns uuid language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare v_company uuid := private.require_company(); v_id uuid;
begin
  if length(trim(coalesce(p_registration, ''))) not between 4 and 20 then raise exception 'plate_invalid'; end if;
  if coalesce(p_seat_count, 0) not between 1 and 100 then raise exception 'seat_count_invalid'; end if;
  insert into public.transport_vehicles(company_id, registration, seat_count, active)
  values (v_company, upper(trim(p_registration)), p_seat_count, true) returning id into v_id;
  return v_id;
end $$;

create or replace function public.company_add_trip(p_route_id uuid, p_vehicle_id uuid, p_departure_at timestamptz,
                                                   p_price numeric default null)
returns uuid language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare v_company uuid := private.require_company(); rt public.transport_routes%rowtype; v_id uuid;
begin
  select * into rt from public.transport_routes where id = p_route_id and company_id = v_company and active;
  if not found then raise exception 'route_not_found'; end if;
  if not exists (select 1 from public.transport_vehicles where id = p_vehicle_id and company_id = v_company and active) then
    raise exception 'vehicle_not_found';
  end if;
  if p_departure_at is null or p_departure_at < now() or p_departure_at > now() + interval '180 days' then
    raise exception 'departure_invalid';
  end if;
  if p_price is not null and (p_price <= 0 or p_price > 1000000) then raise exception 'price_invalid'; end if;
  insert into public.transport_trips(route_id, vehicle_id, departure_at, arrival_at, price, status)
  values (rt.id, p_vehicle_id, p_departure_at,
          case when rt.duration_minutes is not null then p_departure_at + make_interval(mins => rt.duration_minutes) end,
          round(coalesce(p_price, rt.base_price)), 'SCHEDULED')
  returning id into v_id;
  return v_id;
end $$;

create or replace function public.company_overview() returns jsonb
language plpgsql stable security definer set search_path = 'pg_catalog', 'public' as $$
declare v_company uuid := private.require_company();
begin
  return jsonb_build_object(
    'company', (select jsonb_build_object('id', tc.id, 'name', tc.name, 'phone', tc.phone)
                from public.transport_companies tc where tc.id = v_company),
    'routes', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'from', sf.name, 'to', st.name,
                 'price', r.base_price, 'duration_minutes', r.duration_minutes) order by sf.name, st.name)
               from public.transport_routes r
               join public.transport_stations sf on sf.id = r.departure_station_id
               join public.transport_stations st on st.id = r.arrival_station_id
               where r.company_id = v_company and r.active), '[]'::jsonb),
    'vehicles', coalesce((select jsonb_agg(jsonb_build_object('id', v.id, 'registration', v.registration,
                   'seat_count', v.seat_count) order by v.registration)
                 from public.transport_vehicles v where v.company_id = v_company and v.active), '[]'::jsonb),
    'trips', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'from', sf.name, 'to', st.name,
                'departure_at', t.departure_at, 'price', t.price, 'status', t.status,
                'registration', v.registration, 'seats', v.seat_count,
                'booked', (select coalesce(sum(b.quantity), 0) from public.transport_bookings b
                           where b.trip_id = t.id and b.status in ('RESERVED', 'PAID', 'ISSUED', 'CHECKED_IN', 'BOARDED', 'USED')),
                'to_collect', (select coalesce(sum(b.total_amount), 0) from public.transport_bookings b
                               where b.trip_id = t.id and b.status = 'RESERVED')) order by t.departure_at)
              from public.transport_trips t
              join public.transport_routes r on r.id = t.route_id
              join public.transport_stations sf on sf.id = r.departure_station_id
              join public.transport_stations st on st.id = r.arrival_station_id
              left join public.transport_vehicles v on v.id = t.vehicle_id
              where r.company_id = v_company and t.departure_at > now() - interval '3 days'), '[]'::jsonb));
end $$;

create or replace function public.company_trip_bookings(p_trip_id uuid) returns jsonb
language plpgsql stable security definer set search_path = 'pg_catalog', 'public' as $$
declare v_company uuid := private.require_company();
begin
  if not exists (select 1 from public.transport_trips t join public.transport_routes r on r.id = t.route_id
                 where t.id = p_trip_id and r.company_id = v_company) then
    raise exception 'not_authorized' using errcode = '42501';
  end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'status', b.status, 'quantity', b.quantity,
            'total_amount', b.total_amount, 'customer_name', private.user_label(b.customer_id),
            'customer_phone', private.user_phone(b.customer_id), 'created_at', b.created_at,
            'tickets', (select count(*) from public.transport_tickets tk where tk.booking_id = b.id),
            'checked_in', (select count(*) from public.transport_tickets tk where tk.booking_id = b.id
                           and tk.status in ('CHECKED_IN', 'BOARDED', 'USED'))) order by b.created_at)
          from public.transport_bookings b where b.trip_id = p_trip_id), '[]'::jsonb);
end $$;

-- Paiement au guichet : la compagnie encaisse, puis l'app crée les billets.
create or replace function public.company_mark_booking_paid(p_booking_id uuid) returns void
language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare v_company uuid := private.require_company(); b public.transport_bookings%rowtype; i integer;
begin
  select b0.* into b from public.transport_bookings b0
  join public.transport_trips t on t.id = b0.trip_id
  join public.transport_routes r on r.id = t.route_id
  where b0.id = p_booking_id and r.company_id = v_company
  for update of b0;
  if not found then raise exception 'not_authorized' using errcode = '42501'; end if;
  if b.status <> 'RESERVED' then raise exception 'status_invalid'; end if;
  update public.transport_bookings set status = 'ISSUED' where id = b.id;
  for i in 1..b.quantity loop
    insert into public.transport_tickets(booking_id, passenger_name, seat_number, status)
    values (b.id, private.user_label(b.customer_id), null, 'ISSUED');
  end loop;
  perform private.record_agent_earning((select auth.uid()), 'BUS', 'bus_booking', b.id, b.total_amount);
  perform private.vertical_notify(b.customer_id, 'bus_ticket', 'Billet prêt',
    'Paiement reçu. Montrez le code de votre billet à l’embarquement.', '/transport',
    jsonb_build_object('booking_id', b.id::text));
end $$;

create or replace function public.company_update_trip(p_trip_id uuid, p_status text) returns void
language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare v_company uuid := private.require_company(); t public.transport_trips%rowtype;
        v_status text := upper(trim(coalesce(p_status, '')));
begin
  select t0.* into t from public.transport_trips t0 join public.transport_routes r on r.id = t0.route_id
  where t0.id = p_trip_id and r.company_id = v_company for update of t0;
  if not found then raise exception 'not_authorized' using errcode = '42501'; end if;
  if not ((t.status = 'SCHEDULED' and v_status in ('BOARDING', 'CANCELLED'))
       or (t.status = 'BOARDING' and v_status in ('DEPARTED', 'CANCELLED'))
       or (t.status = 'DEPARTED' and v_status = 'ARRIVED')) then
    raise exception 'status_invalid';
  end if;
  update public.transport_trips set status = v_status where id = t.id;
  if v_status = 'CANCELLED' then
    update public.transport_tickets set status = 'CANCELLED'
     where booking_id in (select id from public.transport_bookings where trip_id = t.id) and status = 'ISSUED';
    insert into public.notifications(user_id, type, title, body, data)
    select distinct b.customer_id, 'bus_ticket', 'Départ annulé',
           'La compagnie a annulé votre départ. Contactez-la pour être remboursé si vous avez payé.',
           jsonb_build_object('type', 'bus_ticket', 'route', '/transport', 'trip_id', t.id::text)
    from public.transport_bookings b where b.trip_id = t.id and b.status in ('RESERVED', 'PAID', 'ISSUED');
    update public.transport_bookings set status = 'CANCELLED' where trip_id = t.id and status = 'RESERVED';
  elsif v_status = 'ARRIVED' then
    update public.transport_tickets set status = 'USED'
     where booking_id in (select id from public.transport_bookings where trip_id = t.id)
       and status in ('CHECKED_IN', 'BOARDED');
  end if;
end $$;

-- Le client peut annuler une réservation pas encore payée.
create or replace function public.cancel_transport_booking(p_booking_id uuid) returns void
language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
begin
  perform private.require_active_account();
  update public.transport_bookings set status = 'CANCELLED'
   where id = p_booking_id and customer_id = (select auth.uid()) and status = 'RESERVED';
  if not found then raise exception 'status_invalid'; end if;
end $$;

-- ---------------------------------------------------------------------------
-- 14. Côté client : mes trajets, envois et locations ; notes
-- ---------------------------------------------------------------------------
create or replace function private.agent_public(p_provider uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('name', coalesce(a.display_name, sp.display_name), 'phone', a.phone,
                            'plate_number', a.plate_number, 'vehicle_type', a.vehicle_type,
                            'rating', private.agent_rating(sp.user_id))
  from public.service_providers sp
  left join lateral (select x.* from public.transport_agent_applications x
                     where x.user_id = sp.user_id and x.status = 'APPROVED'
                     order by x.updated_at desc limit 1) a on true
  where sp.id = p_provider;
$$;

create or replace function public.my_transport_activity() returns jsonb
language plpgsql stable security definer set search_path = 'pg_catalog', 'public' as $$
declare v_user uuid := (select auth.uid());
begin
  perform private.require_active_account();
  if v_user is null then raise exception 'not_authenticated'; end if;
  return jsonb_build_object(
    'rides', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'status', r.status,
        'to', coalesce(r.destination->>'label', 'Destination'), 'price', r.fare_estimate, 'distance_km', r.distance_km,
        'created_at', r.created_at,
        'agent', case when r.provider_id is not null then private.agent_public(r.provider_id) end,
        'agent_location', case when r.status in ('ASSIGNED', 'DRIVER_ARRIVING', 'IN_RIDE') then
            (select jsonb_build_object('latitude', l.latitude, 'longitude', l.longitude, 'recorded_at', l.recorded_at)
             from public.transport_agent_locations l
             where l.user_id = private.provider_user_id(r.provider_id) and l.recorded_at > now() - interval '30 minutes') end,
        'rated', exists (select 1 from public.transport_agent_reviews rv where rv.customer_id = v_user and rv.source_id = r.id))
        order by r.created_at desc)
      from (select * from public.ride_requests where customer_id = v_user order by created_at desc limit 30) r), '[]'::jsonb),
    'freight', coalesce((select jsonb_agg(jsonb_build_object('id', f.id, 'status', f.status,
        'from', coalesce(f.pickup->>'label', 'Départ'), 'to', coalesce(f.delivery->>'label', 'Arrivée'),
        'created_at', f.created_at,
        'agent', case when f.provider_id is not null then private.agent_public(f.provider_id) end,
        'price', (select q.amount from public.freight_quotes q where q.id = f.accepted_quote_id),
        'quotes', coalesce((select jsonb_agg(jsonb_build_object('id', q.id, 'amount', q.amount,
                    'agent', private.agent_public(q.provider_id)) order by q.amount)
                  from public.freight_quotes q where q.request_id = f.id and q.status = 'PROPOSED'), '[]'::jsonb),
        'rated', exists (select 1 from public.transport_agent_reviews rv where rv.customer_id = v_user and rv.source_id = f.id))
        order by f.created_at desc)
      from (select * from public.freight_requests where customer_id = v_user order by created_at desc limit 30) f), '[]'::jsonb),
    'parcels', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'status', p.status, 'tracking_code', p.tracking_code,
        'from', coalesce(p.pickup_address->>'label', 'Départ'), 'to', coalesce(p.delivery_address->>'label', 'Arrivée'),
        'price', p.fee, 'created_at', p.created_at,
        'agent', case when p.carrier_provider_id is not null then private.agent_public(p.carrier_provider_id) end,
        'rated', exists (select 1 from public.transport_agent_reviews rv where rv.customer_id = v_user and rv.source_id = p.id))
        order by p.created_at desc)
      from (select * from public.parcels where sender_id = v_user order by created_at desc limit 30) p), '[]'::jsonb),
    'rentals', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'status', b.status,
        'to', concat_ws(' ', vr.brand, vr.model), 'price', b.total_amount,
        'starts_at', b.starts_at, 'ends_at', b.ends_at, 'created_at', b.starts_at,
        'agent', private.agent_public(vr.provider_id),
        'rated', exists (select 1 from public.transport_agent_reviews rv where rv.customer_id = v_user and rv.source_id = b.id))
        order by b.starts_at desc)
      from public.vehicle_rental_bookings b join public.vehicle_rentals vr on vr.id = b.rental_id
      where b.customer_id = v_user), '[]'::jsonb));
end $$;

create or replace function public.rate_transport_agent(p_kind text, p_source_id uuid, p_rating integer,
                                                       p_comment text default null)
returns void language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare v_user uuid := (select auth.uid()); v_kind text := upper(trim(coalesce(p_kind, ''))); v_agent uuid;
begin
  perform private.require_active_account();
  if p_rating is null or p_rating not between 1 and 5 then raise exception 'rating_invalid'; end if;
  if v_kind = 'TAXI' then
    select private.provider_user_id(provider_id) into v_agent from public.ride_requests
     where id = p_source_id and customer_id = v_user and status = 'COMPLETED';
  elsif v_kind = 'FREIGHT' then
    select private.provider_user_id(provider_id) into v_agent from public.freight_requests
     where id = p_source_id and customer_id = v_user and status = 'DELIVERED';
  elsif v_kind = 'PARCEL' then
    select private.provider_user_id(carrier_provider_id) into v_agent from public.parcels
     where id = p_source_id and sender_id = v_user and status = 'DELIVERED';
  elsif v_kind = 'RENTAL' then
    select private.provider_user_id(vr.provider_id) into v_agent from public.vehicle_rental_bookings b
      join public.vehicle_rentals vr on vr.id = b.rental_id
     where b.id = p_source_id and b.customer_id = v_user and b.status = 'COMPLETED';
  end if;
  if v_agent is null then raise exception 'not_rateable'; end if;
  insert into public.transport_agent_reviews(agent_user_id, customer_id, kind, source_id, rating, comment)
  values (v_agent, v_user, v_kind, p_source_id, p_rating, nullif(left(trim(coalesce(p_comment, '')), 500), ''))
  on conflict (customer_id, source_id) do update set rating = excluded.rating, comment = excluded.comment;
end $$;


-- Comptes suspendus : même garde que les autres tables.
do $$
declare t text;
begin
  foreach t in array array['transport_agent_applications', 'transport_agent_earnings', 'transport_agent_reviews',
                           'transport_agent_locations'] loop
    execute format('drop policy if exists active_account_guard on public.%I', t);
    execute format('create policy active_account_guard on public.%I as restrictive for all to authenticated '
                   'using ((select private.is_active_account())) with check ((select private.is_active_account()))', t);
  end loop;
end $$;

-- ---------------------------------------------------------------------------
-- 15. Droits
-- ---------------------------------------------------------------------------
do $$
declare f text;
begin
  foreach f in array array[
    'private.geo_km(double precision,double precision,double precision,double precision)',
    'private.jsonb_lat(jsonb)', 'private.jsonb_lng(jsonb)', 'private.user_label(uuid)', 'private.user_phone(uuid)',
    'private.transport_agent_needs_vehicle(text,text)', 'private.transport_agent_ok(text)',
    'private.require_transport_agent(text)', 'private.my_provider_id()', 'private.agent_rating(uuid)',
    'private.record_agent_earning(uuid,text,text,uuid,numeric)', 'private.transport_fare(text,numeric,numeric)',
    'private.set_ride_fare()', 'private.set_parcel_fee()',
    'private.notify_transport_agents(text,text,text,text,jsonb)', 'private.on_transport_request_created()',
    'private.on_rental_or_bus_booking()', 'private.my_company_id()', 'private.require_company()',
    'private.agent_public(uuid)'
  ] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
  end loop;

  foreach f in array array[
    'public.request_transport_agent(text,text,text,text,text,integer)',
    'public.transport_agent_set_vehicle(text,text,text)',
    'public.transport_agent_update_profile(text,text,text)',
    'public.transport_agent_set_available(text,boolean)',
    'public.estimate_ride_fare(jsonb,jsonb)', 'public.estimate_parcel_fee(jsonb,jsonb,numeric)',
    'public.owner_set_transport_fares(text,numeric,numeric,numeric,numeric)',
    'public.admin_pending_transport_agents()', 'public.admin_review_transport_agent(uuid,boolean,text)',
    'public.my_transport_agents()', 'public.agent_share_location(double precision,double precision,numeric)',
    'public.agent_open_requests(text)', 'public.agent_my_jobs(text)', 'public.agent_earnings_summary()',
    'public.agent_accept_ride(uuid)', 'public.agent_update_ride(uuid,text)', 'public.cancel_ride_request(uuid)',
    'public.agent_quote_freight(uuid,numeric)', 'public.accept_freight_quote(uuid)',
    'public.agent_update_freight(uuid,text)', 'public.cancel_freight_request(uuid)',
    'public.agent_take_parcel(uuid)', 'public.agent_update_parcel(uuid,text,double precision,double precision)',
    'public.cancel_parcel(uuid)',
    'public.agent_add_rental_vehicle(text,text,text,text,numeric,numeric)',
    'public.agent_set_rental_vehicle_active(uuid,boolean)', 'public.agent_update_rental(uuid,text)',
    'public.agent_quote_mechanic(uuid,numeric,text)', 'public.agent_update_mechanic(uuid,text)',
    'public.company_add_route(text,text,numeric,integer)', 'public.company_add_vehicle(text,integer)',
    'public.company_add_trip(uuid,uuid,timestamp with time zone,numeric)', 'public.company_overview()',
    'public.company_trip_bookings(uuid)', 'public.company_mark_booking_paid(uuid)',
    'public.company_update_trip(uuid,text)', 'public.cancel_transport_booking(uuid)',
    'public.my_transport_activity()', 'public.rate_transport_agent(text,uuid,integer,text)'
  ] loop
    execute format('revoke all on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end $$;
