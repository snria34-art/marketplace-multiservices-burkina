-- Prestataires : candidature, validation et publication des annonces
--
-- Les rayons de services (location, immobilier, hébergement, événements,
-- emploi, professionnels, formation, beauté, maison, numérique, créatif,
-- transport, mécanique, courses) n'avaient aucun moyen côté prestataire
-- pour publier une offre. Cette migration ajoute :
--   1. la candidature prestataire (les fonctions appelées par l'app
--      n'existaient pas en production) ;
--   2. la validation par l'administration, qui exige une identité vérifiée ;
--   3. la publication, la modification et la mise en pause des annonces ;
--   4. la validation des annonces sensibles (immobilier, hébergement,
--      location de véhicules) ;
--   5. le côté chauffeur des courses.
-- Toutes les écritures passent par des fonctions SECURITY DEFINER : les
-- tables restent en lecture seule pour les comptes connectés.

begin;

-- ---------------------------------------------------------------------------
-- Aides de lecture des champs envoyés par l'app (jsonb)
-- ---------------------------------------------------------------------------

create or replace function private.pp_text(
  p jsonb, k text, maxlen integer, required boolean default false
)
returns text
language plpgsql
immutable
set search_path = ''
as $function$
declare
  v text := nullif(btrim(coalesce(p ->> k, '')), '');
begin
  if v is null then
    if required then
      raise exception '%_required', k using errcode = '22023';
    end if;
    return null;
  end if;
  if char_length(v) > maxlen then
    raise exception '%_too_long', k using errcode = '22023';
  end if;
  return v;
end;
$function$;

create or replace function private.pp_num(
  p jsonb, k text, required boolean default false,
  minv numeric default 0, maxv numeric default 1000000000000
)
returns numeric
language plpgsql
immutable
set search_path = ''
as $function$
declare
  raw text := nullif(btrim(coalesce(p ->> k, '')), '');
  v numeric;
begin
  if raw is null then
    if required then
      raise exception '%_required', k using errcode = '22023';
    end if;
    return null;
  end if;
  begin
    v := raw::numeric;
  exception when others then
    raise exception '%_invalid', k using errcode = '22023';
  end;
  if v < minv or v > maxv then
    raise exception '%_invalid', k using errcode = '22023';
  end if;
  return v;
end;
$function$;

create or replace function private.pp_int(
  p jsonb, k text, required boolean default false,
  minv integer default 0, maxv integer default 1000000
)
returns integer
language plpgsql
immutable
set search_path = ''
as $function$
declare
  v numeric := private.pp_num(p, k, required, minv, maxv);
begin
  if v is null then
    return null;
  end if;
  if v <> trunc(v) then
    raise exception '%_invalid', k using errcode = '22023';
  end if;
  return v::integer;
end;
$function$;

create or replace function private.pp_ts(
  p jsonb, k text, required boolean default false
)
returns timestamptz
language plpgsql
stable
set search_path = ''
as $function$
declare
  raw text := nullif(btrim(coalesce(p ->> k, '')), '');
  v timestamptz;
begin
  if raw is null then
    if required then
      raise exception '%_required', k using errcode = '22023';
    end if;
    return null;
  end if;
  begin
    v := raw::timestamptz;
  exception when others then
    raise exception '%_invalid', k using errcode = '22023';
  end;
  return v;
end;
$function$;

create or replace function private.pp_uuid(
  p jsonb, k text, required boolean default false
)
returns uuid
language plpgsql
immutable
set search_path = ''
as $function$
declare
  raw text := nullif(btrim(coalesce(p ->> k, '')), '');
  v uuid;
begin
  if raw is null then
    if required then
      raise exception '%_required', k using errcode = '22023';
    end if;
    return null;
  end if;
  begin
    v := raw::uuid;
  exception when others then
    raise exception '%_invalid', k using errcode = '22023';
  end;
  return v;
end;
$function$;

revoke all on function private.pp_text(jsonb,text,integer,boolean) from public, anon, authenticated;
revoke all on function private.pp_num(jsonb,text,boolean,numeric,numeric) from public, anon, authenticated;
revoke all on function private.pp_int(jsonb,text,boolean,integer,integer) from public, anon, authenticated;
revoke all on function private.pp_ts(jsonb,text,boolean) from public, anon, authenticated;
revoke all on function private.pp_uuid(jsonb,text,boolean) from public, anon, authenticated;

-- Compte connecté, actif, sinon erreur.
create or replace function private.require_active_user()
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'authentication_required' using errcode = '42501';
  end if;
  if not coalesce(private.is_active_account(), false) then
    raise exception 'account_not_active' using errcode = '42501';
  end if;
  return v_uid;
end;
$function$;

revoke all on function private.require_active_user() from public, anon, authenticated;

-- Prestataire vérifié et actif du compte connecté.
create or replace function private.verified_provider_id()
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_uid uuid := private.require_active_user();
  v_id uuid;
begin
  select sp.id into v_id
  from public.service_providers sp
  where sp.user_id = v_uid
    and sp.verification_status = 'VERIFIED'::public.verification_status
    and sp.active;
  if v_id is null then
    raise exception 'verified_provider_required' using errcode = '42501';
  end if;
  return v_id;
end;
$function$;

revoke all on function private.verified_provider_id() from public, anon, authenticated;

create or replace function private.verified_transport_company_id()
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_uid uuid := private.require_active_user();
  v_id uuid;
begin
  select tc.id into v_id
  from public.transport_companies tc
  where tc.owner_user_id = v_uid
    and tc.verification_status = 'VERIFIED'::public.verification_status
    and tc.active
  order by tc.created_at
  limit 1;
  if v_id is null then
    raise exception 'verified_transport_company_required' using errcode = '42501';
  end if;
  return v_id;
end;
$function$;

revoke all on function private.verified_transport_company_id() from public, anon, authenticated;

create or replace function private.verified_mechanic_id()
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_uid uuid := private.require_active_user();
  v_id uuid;
begin
  select m.id into v_id
  from public.mechanics m
  where m.user_id = v_uid
    and m.verification_status = 'VERIFIED'::public.verification_status
    and m.active;
  if v_id is null then
    raise exception 'verified_mechanic_required' using errcode = '42501';
  end if;
  return v_id;
end;
$function$;

revoke all on function private.verified_mechanic_id() from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 1. Candidature prestataire
-- ---------------------------------------------------------------------------

create or replace function public.submit_service_provider_application(
  p_provider_type text,
  p_display_name text,
  p_description text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_uid uuid := private.require_active_user();
  v_type text := upper(btrim(coalesce(p_provider_type, '')));
  v_name text := nullif(btrim(coalesce(p_display_name, '')), '');
  v_description text := nullif(btrim(coalesce(p_description, '')), '');
  v_existing public.service_providers%rowtype;
  v_id uuid;
begin
  if v_type not in (
    'TAXI', 'MOTO_TAXI', 'VTC', 'VEHICLE_RENTAL', 'TRANSPORT_COMPANY',
    'FREIGHT', 'COURIER', 'MECHANIC', 'ACCOMMODATION', 'REAL_ESTATE',
    'EVENTS', 'EMPLOYER', 'PROFESSIONAL', 'TRAINING', 'BEAUTY',
    'HOME_SERVICES', 'DIGITAL', 'CREATIVE'
  ) then
    raise exception 'unsupported_provider_type' using errcode = '22023';
  end if;
  if v_name is null or char_length(v_name) < 2 or char_length(v_name) > 100 then
    raise exception 'invalid_provider_name' using errcode = '22023';
  end if;
  if v_description is not null and char_length(v_description) > 1000 then
    raise exception 'invalid_provider_description' using errcode = '22023';
  end if;

  select * into v_existing
  from public.service_providers sp
  where sp.user_id = v_uid
  for update;

  if found then
    -- Seul un dossier refusé peut être renvoyé ; il repasse en attente.
    if v_existing.verification_status <> 'REJECTED'::public.verification_status then
      raise exception 'provider_application_already_exists' using errcode = '23505';
    end if;
    update public.service_providers
    set provider_type = v_type,
        display_name = v_name,
        description = v_description,
        verification_status = 'PENDING'::public.verification_status,
        active = false
    where id = v_existing.id;
    v_id := v_existing.id;
  else
    insert into public.service_providers(
      user_id, provider_type, display_name, description,
      verification_status, active
    )
    values (
      v_uid, v_type, v_name, v_description,
      'PENDING'::public.verification_status, false
    )
    returning id into v_id;
  end if;

  insert into public.audit_logs(actor_id, action, entity_type, entity_id, metadata)
  values (v_uid, 'PROVIDER_APPLICATION_SUBMITTED', 'service_provider', v_id,
          jsonb_build_object('provider_type', v_type));

  return v_id;
end;
$function$;

-- Dossier du compte connecté, avec l'état de la vérification d'identité.
create or replace function public.get_my_service_provider()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_uid uuid := private.require_active_user();
  v_result jsonb;
begin
  select jsonb_build_object(
    'provider', (
      select to_jsonb(sp) from public.service_providers sp where sp.user_id = v_uid
    ),
    'kyc_status', (
      select k.status from public.kyc_submissions k where k.user_id = v_uid
      order by k.submitted_at desc limit 1
    ),
    'transport_company', (
      select jsonb_build_object('id', tc.id, 'name', tc.name,
                                'verification_status', tc.verification_status,
                                'active', tc.active)
      from public.transport_companies tc where tc.owner_user_id = v_uid
      order by tc.created_at limit 1
    ),
    'mechanic', (
      select jsonb_build_object('id', m.id, 'display_name', m.display_name,
                                'verification_status', m.verification_status,
                                'active', m.active)
      from public.mechanics m where m.user_id = v_uid
    )
  ) into v_result;
  return v_result;
end;
$function$;

-- ---------------------------------------------------------------------------
-- 2. Validation par l'administration
-- ---------------------------------------------------------------------------

drop function if exists public.admin_list_pending_provider_applications();

create function public.admin_list_pending_provider_applications()
returns table (
  provider_id uuid,
  user_id uuid,
  provider_type text,
  display_name text,
  description text,
  created_at timestamptz,
  kyc_status text
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  perform private.require_active_user();
  if not coalesce(private.is_admin(), false) then
    raise exception 'admin_access_required' using errcode = '42501';
  end if;

  return query
  select sp.id, sp.user_id, sp.provider_type, sp.display_name,
         sp.description, sp.created_at, k.status
  from public.service_providers sp
  left join public.kyc_submissions k on k.user_id = sp.user_id
  where sp.verification_status = 'PENDING'::public.verification_status
  order by sp.created_at asc
  limit 200;
end;
$function$;

create or replace function public.admin_review_provider_application(
  p_provider_id uuid,
  p_decision text,
  p_note text default null
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_uid uuid := private.require_active_user();
  v_decision text := upper(btrim(coalesce(p_decision, '')));
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_provider public.service_providers%rowtype;
begin
  if not coalesce(private.is_admin(), false) then
    raise exception 'admin_access_required' using errcode = '42501';
  end if;
  -- Même confirmation par code personnel que les autres décisions d'administration.
  perform private.require_recent_code();
  if p_provider_id is null or v_decision not in ('APPROVE', 'REJECT') then
    raise exception 'invalid_provider_review' using errcode = '22023';
  end if;
  if v_decision = 'REJECT'
     and (v_note is null or char_length(v_note) < 5 or char_length(v_note) > 1000) then
    raise exception 'rejection_reason_required' using errcode = '22023';
  end if;
  if v_note is not null and char_length(v_note) > 1000 then
    raise exception 'review_note_too_long' using errcode = '22023';
  end if;

  select * into v_provider
  from public.service_providers
  where id = p_provider_id
  for update;

  if not found then
    raise exception 'provider_application_not_found' using errcode = 'P0002';
  end if;
  if v_provider.verification_status <> 'PENDING'::public.verification_status then
    raise exception 'provider_application_already_reviewed' using errcode = '23505';
  end if;

  if v_decision = 'APPROVE' then
    -- Une déclaration seule ne suffit pas : la pièce d'identité doit avoir
    -- été envoyée. L'administrateur la regarde et la valide en même temps
    -- que la demande, comme pour les vendeurs.
    if not exists (
      select 1 from public.kyc_submissions k
      where k.user_id = v_provider.user_id and k.status in ('PENDING', 'APPROVED')
    ) then
      raise exception 'provider_kyc_documents_required' using errcode = '42501';
    end if;
    update public.kyc_submissions
    set status = 'APPROVED', reject_reason = null,
        reviewed_by = v_uid, reviewed_at = now()
    where user_id = v_provider.user_id and status = 'PENDING';

    update public.service_providers
    set verification_status = 'VERIFIED'::public.verification_status,
        active = true
    where id = p_provider_id;

    insert into public.user_roles(user_id, role)
    values (v_provider.user_id, 'SERVICE_PROVIDER'::public.user_role)
    on conflict do nothing;

    if v_provider.provider_type = 'TRANSPORT_COMPANY' then
      if exists (
        select 1 from public.transport_companies tc
        where lower(tc.name) = lower(v_provider.display_name)
          and tc.owner_user_id <> v_provider.user_id
      ) then
        raise exception 'transport_company_name_taken' using errcode = '23505';
      end if;
      if exists (
        select 1 from public.transport_companies tc
        where tc.owner_user_id = v_provider.user_id
      ) then
        update public.transport_companies
        set verification_status = 'VERIFIED'::public.verification_status,
            active = true
        where owner_user_id = v_provider.user_id;
      else
        insert into public.transport_companies(
          owner_user_id, name, verification_status, active
        )
        values (
          v_provider.user_id, v_provider.display_name,
          'VERIFIED'::public.verification_status, true
        );
      end if;
      insert into public.user_roles(user_id, role)
      values (v_provider.user_id, 'TRANSPORT_COMPANY'::public.user_role)
      on conflict do nothing;
    elsif v_provider.provider_type = 'MECHANIC' then
      insert into public.mechanics(user_id, display_name, verification_status, active)
      values (v_provider.user_id, v_provider.display_name,
              'VERIFIED'::public.verification_status, true)
      on conflict (user_id) do update
      set verification_status = 'VERIFIED'::public.verification_status,
          active = true;
      insert into public.user_roles(user_id, role)
      values (v_provider.user_id, 'MECHANIC'::public.user_role)
      on conflict do nothing;
    elsif v_provider.provider_type in ('TAXI', 'MOTO_TAXI', 'VTC') then
      insert into public.user_roles(user_id, role)
      values (v_provider.user_id, 'DRIVER'::public.user_role)
      on conflict do nothing;
    end if;
  else
    update public.service_providers
    set verification_status = 'REJECTED'::public.verification_status,
        active = false
    where id = p_provider_id;
  end if;

  insert into public.notifications(user_id, type, title, body, data)
  values (
    v_provider.user_id,
    'PROVIDER_APPLICATION',
    case when v_decision = 'APPROVE'
      then 'Votre profil prestataire est validé'
      else 'Votre demande prestataire est refusée' end,
    case when v_decision = 'APPROVE'
      then 'Vous pouvez publier vos offres depuis Mon espace prestataire.'
      else 'Motif : ' || v_note end,
    jsonb_build_object('route', '/provider', 'provider_id', p_provider_id)
  );

  insert into public.audit_logs(actor_id, action, entity_type, entity_id, metadata)
  values (
    v_uid,
    case when v_decision = 'APPROVE'
      then 'ADMIN_PROVIDER_APPLICATION_APPROVED'
      else 'ADMIN_PROVIDER_APPLICATION_REJECTED' end,
    'service_provider',
    p_provider_id,
    jsonb_build_object('provider_type', v_provider.provider_type,
                       'decision', v_decision, 'note', v_note)
  );

  return true;
end;
$function$;

-- ---------------------------------------------------------------------------
-- 3. Publication des annonces
-- ---------------------------------------------------------------------------

-- Crée (p_listing_id nul) ou modifie une annonce du prestataire connecté.
-- p_module : RENTAL, REAL_ESTATE, ACCOMMODATION, ACCOMMODATION_UNIT, EVENT,
-- JOB, PROFESSIONAL, TRAINING, BEAUTY, HOME_SERVICE, DIGITAL, CREATIVE,
-- RIDE_VEHICLE, TRANSPORT_STATION, TRANSPORT_ROUTE, TRANSPORT_VEHICLE,
-- TRANSPORT_TRIP, TRANSPORT_DRIVER, MECHANIC_SERVICE.
create or replace function public.provider_save_listing(
  p_module text,
  p_data jsonb,
  p_listing_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_module text := upper(btrim(coalesce(p_module, '')));
  d jsonb := coalesce(p_data, '{}'::jsonb);
  v_owner uuid;
  v_id uuid := p_listing_id;
  v_type text;
  v_desc text;
  v_ref uuid;
  v_ref2 uuid;
  v_starts timestamptz;
  v_ends timestamptz;
begin
  if jsonb_typeof(d) <> 'object' then
    raise exception 'listing_data_invalid' using errcode = '22023';
  end if;
  v_desc := private.pp_text(d, 'description', 2000);

  if v_module in ('RENTAL', 'REAL_ESTATE', 'ACCOMMODATION', 'ACCOMMODATION_UNIT',
                  'EVENT', 'JOB', 'PROFESSIONAL', 'TRAINING', 'BEAUTY',
                  'HOME_SERVICE', 'DIGITAL', 'CREATIVE', 'RIDE_VEHICLE') then
    v_owner := private.verified_provider_id();
  elsif v_module like 'TRANSPORT\_%' then
    v_owner := private.verified_transport_company_id();
  elsif v_module = 'MECHANIC_SERVICE' then
    v_owner := private.verified_mechanic_id();
  else
    raise exception 'unsupported_listing_module' using errcode = '22023';
  end if;

  case v_module
  when 'RENTAL' then
    if v_id is null then
      insert into public.vehicle_rentals(
        provider_id, vehicle_type, brand, model, registration,
        daily_price, deposit_amount, active, verification_status)
      values (
        v_owner,
        private.pp_text(d, 'vehicle_type', 40, true),
        private.pp_text(d, 'brand', 60),
        private.pp_text(d, 'model', 60),
        private.pp_text(d, 'registration', 30),
        private.pp_num(d, 'daily_price', true),
        coalesce(private.pp_num(d, 'deposit_amount'), 0),
        true, 'PENDING'::public.verification_status)
      returning id into v_id;
    else
      -- Toute modification repasse par la validation.
      update public.vehicle_rentals set
        vehicle_type = private.pp_text(d, 'vehicle_type', 40, true),
        brand = private.pp_text(d, 'brand', 60),
        model = private.pp_text(d, 'model', 60),
        registration = private.pp_text(d, 'registration', 30),
        daily_price = private.pp_num(d, 'daily_price', true),
        deposit_amount = coalesce(private.pp_num(d, 'deposit_amount'), 0),
        verification_status = 'PENDING'::public.verification_status
      where id = v_id and provider_id = v_owner;
      if not found then raise exception 'listing_not_found' using errcode = 'P0002'; end if;
    end if;

  when 'REAL_ESTATE' then
    v_type := upper(private.pp_text(d, 'listing_type', 20, true));
    if v_type not in ('SALE', 'RENT', 'LAND', 'COMMERCIAL') then
      raise exception 'listing_type_invalid' using errcode = '22023';
    end if;
    if v_id is null then
      insert into public.real_estate_listings(
        provider_id, listing_type, title, description, price, city, address,
        bedrooms, bathrooms, area_m2, active, verification_status)
      values (
        v_owner, v_type,
        private.pp_text(d, 'title', 160, true), v_desc,
        private.pp_num(d, 'price', true),
        private.pp_text(d, 'city', 80),
        private.pp_text(d, 'address', 240),
        private.pp_int(d, 'bedrooms', false, 0, 100),
        private.pp_int(d, 'bathrooms', false, 0, 100),
        private.pp_num(d, 'area_m2', false, 0, 100000000),
        true, 'PENDING'::public.verification_status)
      returning id into v_id;
    else
      update public.real_estate_listings set
        listing_type = v_type,
        title = private.pp_text(d, 'title', 160, true),
        description = v_desc,
        price = private.pp_num(d, 'price', true),
        city = private.pp_text(d, 'city', 80),
        address = private.pp_text(d, 'address', 240),
        bedrooms = private.pp_int(d, 'bedrooms', false, 0, 100),
        bathrooms = private.pp_int(d, 'bathrooms', false, 0, 100),
        area_m2 = private.pp_num(d, 'area_m2', false, 0, 100000000),
        verification_status = 'PENDING'::public.verification_status
      where id = v_id and provider_id = v_owner;
      if not found then raise exception 'listing_not_found' using errcode = 'P0002'; end if;
    end if;

  when 'ACCOMMODATION' then
    v_type := upper(private.pp_text(d, 'accommodation_type', 20, true));
    if v_type not in ('HOTEL', 'HOSTEL', 'APARTMENT', 'GUESTHOUSE', 'ROOM') then
      raise exception 'accommodation_type_invalid' using errcode = '22023';
    end if;
    if v_id is null then
      insert into public.accommodations(
        provider_id, name, accommodation_type, description, address,
        active, verification_status)
      values (
        v_owner, private.pp_text(d, 'name', 160, true), v_type, v_desc,
        private.pp_text(d, 'address', 240),
        true, 'PENDING'::public.verification_status)
      returning id into v_id;
    else
      update public.accommodations set
        name = private.pp_text(d, 'name', 160, true),
        accommodation_type = v_type,
        description = v_desc,
        address = private.pp_text(d, 'address', 240),
        verification_status = 'PENDING'::public.verification_status
      where id = v_id and provider_id = v_owner;
      if not found then raise exception 'listing_not_found' using errcode = 'P0002'; end if;
    end if;

  when 'ACCOMMODATION_UNIT' then
    if v_id is null then
      v_ref := private.pp_uuid(d, 'accommodation_id', true);
      if not exists (
        select 1 from public.accommodations a
        where a.id = v_ref and a.provider_id = v_owner
      ) then
        raise exception 'accommodation_not_found' using errcode = 'P0002';
      end if;
      insert into public.accommodation_units(
        accommodation_id, name, capacity, price_per_night, quantity, active)
      values (
        v_ref, private.pp_text(d, 'name', 120, true),
        private.pp_int(d, 'capacity', true, 1, 100),
        private.pp_num(d, 'price_per_night', true),
        coalesce(private.pp_int(d, 'quantity', false, 1, 1000), 1),
        true)
      returning id into v_id;
    else
      update public.accommodation_units u set
        name = private.pp_text(d, 'name', 120, true),
        capacity = private.pp_int(d, 'capacity', true, 1, 100),
        price_per_night = private.pp_num(d, 'price_per_night', true),
        quantity = coalesce(private.pp_int(d, 'quantity', false, 1, 1000), 1)
      where u.id = v_id
        and exists (select 1 from public.accommodations a
                    where a.id = u.accommodation_id and a.provider_id = v_owner);
      if not found then raise exception 'listing_not_found' using errcode = 'P0002'; end if;
    end if;

  when 'EVENT' then
    v_starts := private.pp_ts(d, 'starts_at', true);
    v_ends := private.pp_ts(d, 'ends_at');
    if v_starts < now() then
      raise exception 'starts_at_in_past' using errcode = '22023';
    end if;
    if v_ends is not null and v_ends <= v_starts then
      raise exception 'ends_at_invalid' using errcode = '22023';
    end if;
    if v_id is null then
      insert into public.events(
        organizer_id, title, description, venue, starts_at, ends_at,
        capacity, ticket_price, active)
      values (
        v_owner, private.pp_text(d, 'title', 160, true), v_desc,
        private.pp_text(d, 'venue', 240), v_starts, v_ends,
        private.pp_int(d, 'capacity', false, 1, 1000000),
        coalesce(private.pp_num(d, 'ticket_price'), 0), true)
      returning id into v_id;
    else
      update public.events set
        title = private.pp_text(d, 'title', 160, true),
        description = v_desc,
        venue = private.pp_text(d, 'venue', 240),
        starts_at = v_starts,
        ends_at = v_ends,
        capacity = private.pp_int(d, 'capacity', false, 1, 1000000),
        ticket_price = coalesce(private.pp_num(d, 'ticket_price'), 0)
      where id = v_id and organizer_id = v_owner;
      if not found then raise exception 'listing_not_found' using errcode = 'P0002'; end if;
    end if;

  when 'JOB' then
    if v_id is null then
      insert into public.jobs(provider_id, title, description, location, active)
      values (v_owner, private.pp_text(d, 'title', 160, true), v_desc,
              private.pp_text(d, 'location', 160), true)
      returning id into v_id;
    else
      update public.jobs set
        title = private.pp_text(d, 'title', 160, true),
        description = v_desc,
        location = private.pp_text(d, 'location', 160)
      where id = v_id and provider_id = v_owner;
      if not found then raise exception 'listing_not_found' using errcode = 'P0002'; end if;
    end if;

  when 'PROFESSIONAL' then
    -- Un seul profil professionnel par prestataire.
    insert into public.professional_profiles(
      provider_id, profession, experience_years, service_area, bio,
      hourly_rate, active)
    values (
      v_owner, private.pp_text(d, 'profession', 120, true),
      private.pp_int(d, 'experience_years', false, 0, 80),
      private.pp_text(d, 'service_area', 160),
      private.pp_text(d, 'bio', 2000),
      private.pp_num(d, 'hourly_rate'), true)
    on conflict (provider_id) do update set
      profession = excluded.profession,
      experience_years = excluded.experience_years,
      service_area = excluded.service_area,
      bio = excluded.bio,
      hourly_rate = excluded.hourly_rate
    returning id into v_id;

  when 'TRAINING' then
    if v_id is null then
      insert into public.training_courses(provider_id, title, description, price, active)
      values (v_owner, private.pp_text(d, 'title', 160, true), v_desc,
              coalesce(private.pp_num(d, 'price'), 0), true)
      returning id into v_id;
    else
      update public.training_courses set
        title = private.pp_text(d, 'title', 160, true),
        description = v_desc,
        price = coalesce(private.pp_num(d, 'price'), 0)
      where id = v_id and provider_id = v_owner;
      if not found then raise exception 'listing_not_found' using errcode = 'P0002'; end if;
    end if;

  when 'BEAUTY' then
    if v_id is null then
      insert into public.beauty_services(
        provider_id, name, description, duration_minutes, price, active)
      values (v_owner, private.pp_text(d, 'name', 160, true), v_desc,
              private.pp_int(d, 'duration_minutes', false, 1, 1440),
              private.pp_num(d, 'price'), true)
      returning id into v_id;
    else
      update public.beauty_services set
        name = private.pp_text(d, 'name', 160, true),
        description = v_desc,
        duration_minutes = private.pp_int(d, 'duration_minutes', false, 1, 1440),
        price = private.pp_num(d, 'price')
      where id = v_id and provider_id = v_owner;
      if not found then raise exception 'listing_not_found' using errcode = 'P0002'; end if;
    end if;

  when 'HOME_SERVICE' then
    if v_id is null then
      insert into public.home_services(
        provider_id, service_type, name, description, starting_price, active)
      values (v_owner, private.pp_text(d, 'service_type', 60, true),
              private.pp_text(d, 'name', 160, true), v_desc,
              private.pp_num(d, 'starting_price'), true)
      returning id into v_id;
    else
      update public.home_services set
        service_type = private.pp_text(d, 'service_type', 60, true),
        name = private.pp_text(d, 'name', 160, true),
        description = v_desc,
        starting_price = private.pp_num(d, 'starting_price')
      where id = v_id and provider_id = v_owner;
      if not found then raise exception 'listing_not_found' using errcode = 'P0002'; end if;
    end if;

  when 'DIGITAL' then
    if v_id is null then
      insert into public.digital_services(
        provider_id, category, name, description, price, active)
      values (v_owner, private.pp_text(d, 'category', 60, true),
              private.pp_text(d, 'name', 160, true), v_desc,
              private.pp_num(d, 'price'), true)
      returning id into v_id;
    else
      update public.digital_services set
        category = private.pp_text(d, 'category', 60, true),
        name = private.pp_text(d, 'name', 160, true),
        description = v_desc,
        price = private.pp_num(d, 'price')
      where id = v_id and provider_id = v_owner;
      if not found then raise exception 'listing_not_found' using errcode = 'P0002'; end if;
    end if;

  when 'CREATIVE' then
    if v_id is null then
      insert into public.creative_services(
        provider_id, category, name, description, starting_price, active)
      values (v_owner, private.pp_text(d, 'category', 60, true),
              private.pp_text(d, 'name', 160, true), v_desc,
              private.pp_num(d, 'starting_price'), true)
      returning id into v_id;
    else
      update public.creative_services set
        category = private.pp_text(d, 'category', 60, true),
        name = private.pp_text(d, 'name', 160, true),
        description = v_desc,
        starting_price = private.pp_num(d, 'starting_price')
      where id = v_id and provider_id = v_owner;
      if not found then raise exception 'listing_not_found' using errcode = 'P0002'; end if;
    end if;

  when 'RIDE_VEHICLE' then
    if v_id is null then
      insert into public.provider_vehicles(
        provider_id, vehicle_type, registration, brand, model, active)
      values (v_owner, private.pp_text(d, 'vehicle_type', 40, true),
              private.pp_text(d, 'registration', 30, true),
              private.pp_text(d, 'brand', 60), private.pp_text(d, 'model', 60), true)
      returning id into v_id;
    else
      update public.provider_vehicles set
        vehicle_type = private.pp_text(d, 'vehicle_type', 40, true),
        registration = private.pp_text(d, 'registration', 30, true),
        brand = private.pp_text(d, 'brand', 60),
        model = private.pp_text(d, 'model', 60)
      where id = v_id and provider_id = v_owner;
      if not found then raise exception 'listing_not_found' using errcode = 'P0002'; end if;
    end if;

  when 'TRANSPORT_STATION' then
    if v_id is null then
      insert into public.transport_stations(company_id, name, address)
      values (v_owner, private.pp_text(d, 'name', 120, true),
              private.pp_text(d, 'address', 240))
      returning id into v_id;
    else
      update public.transport_stations set
        name = private.pp_text(d, 'name', 120, true),
        address = private.pp_text(d, 'address', 240)
      where id = v_id and company_id = v_owner;
      if not found then raise exception 'listing_not_found' using errcode = 'P0002'; end if;
    end if;

  when 'TRANSPORT_ROUTE' then
    v_ref := private.pp_uuid(d, 'departure_station_id', true);
    v_ref2 := private.pp_uuid(d, 'arrival_station_id', true);
    if v_ref = v_ref2 then
      raise exception 'route_stations_identical' using errcode = '22023';
    end if;
    if (select count(*) from public.transport_stations s
        where s.company_id = v_owner and s.id in (v_ref, v_ref2)) <> 2 then
      raise exception 'station_not_found' using errcode = 'P0002';
    end if;
    if v_id is null then
      insert into public.transport_routes(
        company_id, departure_station_id, arrival_station_id,
        duration_minutes, base_price, active)
      values (v_owner, v_ref, v_ref2,
              private.pp_int(d, 'duration_minutes', false, 1, 10080),
              private.pp_num(d, 'base_price', true), true)
      returning id into v_id;
    else
      update public.transport_routes set
        departure_station_id = v_ref,
        arrival_station_id = v_ref2,
        duration_minutes = private.pp_int(d, 'duration_minutes', false, 1, 10080),
        base_price = private.pp_num(d, 'base_price', true)
      where id = v_id and company_id = v_owner;
      if not found then raise exception 'listing_not_found' using errcode = 'P0002'; end if;
    end if;

  when 'TRANSPORT_VEHICLE' then
    if v_id is null then
      insert into public.transport_vehicles(company_id, registration, seat_count, active)
      values (v_owner, upper(private.pp_text(d, 'registration', 30, true)),
              private.pp_int(d, 'seat_count', true, 1, 120), true)
      returning id into v_id;
    else
      -- Le nombre de places n'est pas modifiable : les billets en dépendent.
      update public.transport_vehicles set
        registration = upper(private.pp_text(d, 'registration', 30, true))
      where id = v_id and company_id = v_owner;
      if not found then raise exception 'listing_not_found' using errcode = 'P0002'; end if;
    end if;

  when 'TRANSPORT_TRIP' then
    v_ref := private.pp_uuid(d, 'route_id', true);
    v_ref2 := private.pp_uuid(d, 'vehicle_id', true);
    v_starts := private.pp_ts(d, 'departure_at', true);
    v_ends := private.pp_ts(d, 'arrival_at');
    if not exists (select 1 from public.transport_routes r
                   where r.id = v_ref and r.company_id = v_owner and r.active) then
      raise exception 'route_not_found' using errcode = 'P0002';
    end if;
    if not exists (select 1 from public.transport_vehicles v
                   where v.id = v_ref2 and v.company_id = v_owner and v.active) then
      raise exception 'vehicle_not_found' using errcode = 'P0002';
    end if;
    if v_starts < now() then
      raise exception 'departure_at_in_past' using errcode = '22023';
    end if;
    if v_ends is not null and v_ends <= v_starts then
      raise exception 'arrival_at_invalid' using errcode = '22023';
    end if;
    if v_id is null then
      insert into public.transport_trips(
        route_id, vehicle_id, departure_at, arrival_at, price, status)
      values (v_ref, v_ref2, v_starts, v_ends,
              private.pp_num(d, 'price', true), 'SCHEDULED')
      returning id into v_id;
    else
      -- Un voyage avec des réservations ne change plus de car ni de prix.
      if exists (select 1 from public.transport_bookings b where b.trip_id = v_id) then
        raise exception 'trip_has_bookings' using errcode = '55000';
      end if;
      update public.transport_trips t set
        route_id = v_ref,
        vehicle_id = v_ref2,
        departure_at = v_starts,
        arrival_at = v_ends,
        price = private.pp_num(d, 'price', true)
      where t.id = v_id and t.status = 'SCHEDULED'
        and exists (select 1 from public.transport_routes r
                    where r.id = t.route_id and r.company_id = v_owner);
      if not found then raise exception 'listing_not_found' using errcode = 'P0002'; end if;
    end if;

  when 'TRANSPORT_DRIVER' then
    if v_id is null then
      insert into public.transport_drivers(
        company_id, first_name, last_name, phone, license_number, active)
      values (v_owner, private.pp_text(d, 'first_name', 80, true),
              private.pp_text(d, 'last_name', 80),
              private.pp_text(d, 'phone', 30),
              private.pp_text(d, 'license_number', 40), true)
      returning id into v_id;
    else
      update public.transport_drivers set
        first_name = private.pp_text(d, 'first_name', 80, true),
        last_name = private.pp_text(d, 'last_name', 80),
        phone = private.pp_text(d, 'phone', 30),
        license_number = private.pp_text(d, 'license_number', 40)
      where id = v_id and company_id = v_owner;
      if not found then raise exception 'listing_not_found' using errcode = 'P0002'; end if;
    end if;

  when 'MECHANIC_SERVICE' then
    v_type := upper(private.pp_text(d, 'vehicle_type', 20, true));
    if v_type not in ('CAR', 'MOTORCYCLE', 'BICYCLE') then
      raise exception 'vehicle_type_invalid' using errcode = '22023';
    end if;
    if v_id is null then
      insert into public.mechanic_services(
        mechanic_id, service_type, vehicle_type, base_price, active)
      values (v_owner, private.pp_text(d, 'service_type', 80, true), v_type,
              private.pp_num(d, 'base_price'), true)
      returning id into v_id;
    else
      update public.mechanic_services set
        service_type = private.pp_text(d, 'service_type', 80, true),
        vehicle_type = v_type,
        base_price = private.pp_num(d, 'base_price')
      where id = v_id and mechanic_id = v_owner;
      if not found then raise exception 'listing_not_found' using errcode = 'P0002'; end if;
    end if;
  else
    raise exception 'unsupported_listing_module' using errcode = '22023';
  end case;

  return v_id;
end;
$function$;

-- Table, colonne propriétaire et lien de propriété de chaque module.
create or replace function private.provider_listing_owner_ok(
  p_module text, p_id uuid
)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_owner uuid;
begin
  if p_module like 'TRANSPORT\_%' then
    v_owner := private.verified_transport_company_id();
  elsif p_module = 'MECHANIC_SERVICE' then
    v_owner := private.verified_mechanic_id();
  else
    v_owner := private.verified_provider_id();
  end if;

  return case p_module
    when 'RENTAL' then exists (select 1 from public.vehicle_rentals x where x.id = p_id and x.provider_id = v_owner)
    when 'REAL_ESTATE' then exists (select 1 from public.real_estate_listings x where x.id = p_id and x.provider_id = v_owner)
    when 'ACCOMMODATION' then exists (select 1 from public.accommodations x where x.id = p_id and x.provider_id = v_owner)
    when 'ACCOMMODATION_UNIT' then exists (
      select 1 from public.accommodation_units u join public.accommodations a on a.id = u.accommodation_id
      where u.id = p_id and a.provider_id = v_owner)
    when 'EVENT' then exists (select 1 from public.events x where x.id = p_id and x.organizer_id = v_owner)
    when 'JOB' then exists (select 1 from public.jobs x where x.id = p_id and x.provider_id = v_owner)
    when 'PROFESSIONAL' then exists (select 1 from public.professional_profiles x where x.id = p_id and x.provider_id = v_owner)
    when 'TRAINING' then exists (select 1 from public.training_courses x where x.id = p_id and x.provider_id = v_owner)
    when 'BEAUTY' then exists (select 1 from public.beauty_services x where x.id = p_id and x.provider_id = v_owner)
    when 'HOME_SERVICE' then exists (select 1 from public.home_services x where x.id = p_id and x.provider_id = v_owner)
    when 'DIGITAL' then exists (select 1 from public.digital_services x where x.id = p_id and x.provider_id = v_owner)
    when 'CREATIVE' then exists (select 1 from public.creative_services x where x.id = p_id and x.provider_id = v_owner)
    when 'RIDE_VEHICLE' then exists (select 1 from public.provider_vehicles x where x.id = p_id and x.provider_id = v_owner)
    when 'TRANSPORT_ROUTE' then exists (select 1 from public.transport_routes x where x.id = p_id and x.company_id = v_owner)
    when 'TRANSPORT_VEHICLE' then exists (select 1 from public.transport_vehicles x where x.id = p_id and x.company_id = v_owner)
    when 'TRANSPORT_DRIVER' then exists (select 1 from public.transport_drivers x where x.id = p_id and x.company_id = v_owner)
    when 'MECHANIC_SERVICE' then exists (select 1 from public.mechanic_services x where x.id = p_id and x.mechanic_id = v_owner)
    else false
  end;
end;
$function$;

revoke all on function private.provider_listing_owner_ok(text, uuid) from public, anon, authenticated;

-- Met une annonce en pause ou la remet en ligne.
create or replace function public.provider_set_listing_active(
  p_module text,
  p_listing_id uuid,
  p_active boolean
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_module text := upper(btrim(coalesce(p_module, '')));
begin
  if p_listing_id is null or p_active is null then
    raise exception 'invalid_listing_toggle' using errcode = '22023';
  end if;
  if not private.provider_listing_owner_ok(v_module, p_listing_id) then
    raise exception 'listing_not_found' using errcode = 'P0002';
  end if;

  case v_module
    when 'RENTAL' then update public.vehicle_rentals set active = p_active where id = p_listing_id;
    when 'REAL_ESTATE' then update public.real_estate_listings set active = p_active where id = p_listing_id;
    when 'ACCOMMODATION' then update public.accommodations set active = p_active where id = p_listing_id;
    when 'ACCOMMODATION_UNIT' then update public.accommodation_units set active = p_active where id = p_listing_id;
    when 'EVENT' then update public.events set active = p_active where id = p_listing_id;
    when 'JOB' then update public.jobs set active = p_active where id = p_listing_id;
    when 'PROFESSIONAL' then update public.professional_profiles set active = p_active where id = p_listing_id;
    when 'TRAINING' then update public.training_courses set active = p_active where id = p_listing_id;
    when 'BEAUTY' then update public.beauty_services set active = p_active where id = p_listing_id;
    when 'HOME_SERVICE' then update public.home_services set active = p_active where id = p_listing_id;
    when 'DIGITAL' then update public.digital_services set active = p_active where id = p_listing_id;
    when 'CREATIVE' then update public.creative_services set active = p_active where id = p_listing_id;
    when 'RIDE_VEHICLE' then update public.provider_vehicles set active = p_active where id = p_listing_id;
    when 'TRANSPORT_ROUTE' then update public.transport_routes set active = p_active where id = p_listing_id;
    when 'TRANSPORT_VEHICLE' then update public.transport_vehicles set active = p_active where id = p_listing_id;
    when 'TRANSPORT_DRIVER' then update public.transport_drivers set active = p_active where id = p_listing_id;
    when 'MECHANIC_SERVICE' then update public.mechanic_services set active = p_active where id = p_listing_id;
    else raise exception 'unsupported_listing_module' using errcode = '22023';
  end case;
  return true;
end;
$function$;

-- Annule un voyage programmé sans réservation active.
create or replace function public.transport_cancel_trip(p_trip_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_company uuid := private.verified_transport_company_id();
begin
  if exists (
    select 1 from public.transport_bookings b
    where b.trip_id = p_trip_id and b.status not in ('CANCELLED', 'REFUNDED', 'EXPIRED')
  ) then
    raise exception 'trip_has_bookings' using errcode = '55000';
  end if;
  update public.transport_trips t
  set status = 'CANCELLED'
  where t.id = p_trip_id and t.status in ('SCHEDULED', 'BOARDING')
    and exists (select 1 from public.transport_routes r
                where r.id = t.route_id and r.company_id = v_company);
  if not found then
    raise exception 'listing_not_found' using errcode = 'P0002';
  end if;
  return true;
end;
$function$;

-- Annonces du prestataire connecté pour un module.
create or replace function public.provider_my_listings(p_module text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_module text := upper(btrim(coalesce(p_module, '')));
  v_owner uuid;
  v_rows jsonb;
begin
  if v_module like 'TRANSPORT\_%' then
    v_owner := private.verified_transport_company_id();
  elsif v_module = 'MECHANIC_SERVICE' then
    v_owner := private.verified_mechanic_id();
  else
    v_owner := private.verified_provider_id();
  end if;

  case v_module
    when 'RENTAL' then select jsonb_agg(to_jsonb(x) order by x.id desc) into v_rows from public.vehicle_rentals x where x.provider_id = v_owner;
    when 'REAL_ESTATE' then select jsonb_agg(to_jsonb(x) order by x.created_at desc) into v_rows from public.real_estate_listings x where x.provider_id = v_owner;
    when 'ACCOMMODATION' then
      select jsonb_agg(to_jsonb(x) || jsonb_build_object('units', coalesce((
               select jsonb_agg(to_jsonb(u) order by u.name)
               from public.accommodation_units u where u.accommodation_id = x.id), '[]'::jsonb))
             order by x.created_at desc)
      into v_rows from public.accommodations x where x.provider_id = v_owner;
    when 'ACCOMMODATION_UNIT' then
      select jsonb_agg(to_jsonb(u) || jsonb_build_object('accommodation_name', a.name)
             order by a.name, u.name)
      into v_rows
      from public.accommodation_units u
      join public.accommodations a on a.id = u.accommodation_id
      where a.provider_id = v_owner;
    when 'EVENT' then select jsonb_agg(to_jsonb(x) order by x.starts_at desc) into v_rows from public.events x where x.organizer_id = v_owner;
    when 'JOB' then select jsonb_agg(to_jsonb(x) order by x.created_at desc) into v_rows from public.jobs x where x.provider_id = v_owner;
    when 'PROFESSIONAL' then select jsonb_agg(to_jsonb(x)) into v_rows from public.professional_profiles x where x.provider_id = v_owner;
    when 'TRAINING' then select jsonb_agg(to_jsonb(x) order by x.title) into v_rows from public.training_courses x where x.provider_id = v_owner;
    when 'BEAUTY' then select jsonb_agg(to_jsonb(x) order by x.name) into v_rows from public.beauty_services x where x.provider_id = v_owner;
    when 'HOME_SERVICE' then select jsonb_agg(to_jsonb(x) order by x.name) into v_rows from public.home_services x where x.provider_id = v_owner;
    when 'DIGITAL' then select jsonb_agg(to_jsonb(x) order by x.name) into v_rows from public.digital_services x where x.provider_id = v_owner;
    when 'CREATIVE' then select jsonb_agg(to_jsonb(x) order by x.name) into v_rows from public.creative_services x where x.provider_id = v_owner;
    when 'RIDE_VEHICLE' then select jsonb_agg(to_jsonb(x)) into v_rows from public.provider_vehicles x where x.provider_id = v_owner;
    when 'TRANSPORT_STATION' then select jsonb_agg(to_jsonb(x) order by x.name) into v_rows from public.transport_stations x where x.company_id = v_owner;
    when 'TRANSPORT_ROUTE' then
      select jsonb_agg(to_jsonb(x) || jsonb_build_object(
               'departure_name', ds.name, 'arrival_name', ars.name) order by ds.name)
      into v_rows
      from public.transport_routes x
      join public.transport_stations ds on ds.id = x.departure_station_id
      join public.transport_stations ars on ars.id = x.arrival_station_id
      where x.company_id = v_owner;
    when 'TRANSPORT_VEHICLE' then select jsonb_agg(to_jsonb(x) order by x.registration) into v_rows from public.transport_vehicles x where x.company_id = v_owner;
    when 'TRANSPORT_DRIVER' then select jsonb_agg(to_jsonb(x) order by x.first_name) into v_rows from public.transport_drivers x where x.company_id = v_owner;
    when 'TRANSPORT_TRIP' then
      select jsonb_agg(to_jsonb(t) || jsonb_build_object(
               'departure_name', ds.name, 'arrival_name', ars.name,
               'registration', v.registration, 'seat_count', v.seat_count,
               'booked_seats', (select coalesce(sum(b.quantity), 0)
                                from public.transport_bookings b
                                where b.trip_id = t.id
                                  and b.status not in ('CANCELLED', 'REFUNDED', 'EXPIRED')))
             order by t.departure_at desc)
      into v_rows
      from public.transport_trips t
      join public.transport_routes r on r.id = t.route_id
      join public.transport_stations ds on ds.id = r.departure_station_id
      join public.transport_stations ars on ars.id = r.arrival_station_id
      left join public.transport_vehicles v on v.id = t.vehicle_id
      where r.company_id = v_owner
        and t.departure_at > now() - interval '30 days';
    when 'MECHANIC_SERVICE' then select jsonb_agg(to_jsonb(x) order by x.service_type) into v_rows from public.mechanic_services x where x.mechanic_id = v_owner;
    else raise exception 'unsupported_listing_module' using errcode = '22023';
  end case;
  return coalesce(v_rows, '[]'::jsonb);
end;
$function$;

-- ---------------------------------------------------------------------------
-- 4. Validation des annonces sensibles
-- ---------------------------------------------------------------------------

create or replace function public.admin_list_pending_listings()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_rows jsonb;
begin
  perform private.require_active_user();
  if not coalesce(private.is_admin(), false) then
    raise exception 'admin_access_required' using errcode = '42501';
  end if;

  select coalesce(jsonb_agg(item order by item ->> 'created_at'), '[]'::jsonb)
  into v_rows
  from (
    select jsonb_build_object(
      'module', 'REAL_ESTATE', 'id', x.id, 'title', x.title,
      'details', concat_ws(' · ', x.listing_type, x.city, x.price::text || ' FCFA'),
      'description', x.description, 'provider_name', sp.display_name,
      'created_at', x.created_at) item
    from public.real_estate_listings x
    join public.service_providers sp on sp.id = x.provider_id
    where x.verification_status = 'PENDING'::public.verification_status
    union all
    select jsonb_build_object(
      'module', 'ACCOMMODATION', 'id', x.id, 'title', x.name,
      'details', concat_ws(' · ', x.accommodation_type, x.address),
      'description', x.description, 'provider_name', sp.display_name,
      'created_at', x.created_at)
    from public.accommodations x
    join public.service_providers sp on sp.id = x.provider_id
    where x.verification_status = 'PENDING'::public.verification_status
    union all
    select jsonb_build_object(
      'module', 'RENTAL', 'id', x.id,
      'title', concat_ws(' ', x.vehicle_type, x.brand, x.model),
      'details', concat_ws(' · ', x.registration, x.daily_price::text || ' FCFA / jour'),
      'description', null, 'provider_name', sp.display_name,
      'created_at', null)
    from public.vehicle_rentals x
    join public.service_providers sp on sp.id = x.provider_id
    where x.verification_status = 'PENDING'::public.verification_status
  ) q;
  return v_rows;
end;
$function$;

create or replace function public.admin_review_listing(
  p_module text,
  p_listing_id uuid,
  p_decision text,
  p_note text default null
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_uid uuid := private.require_active_user();
  v_module text := upper(btrim(coalesce(p_module, '')));
  v_decision text := upper(btrim(coalesce(p_decision, '')));
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_status public.verification_status;
  v_provider uuid;
  v_user uuid;
begin
  if not coalesce(private.is_admin(), false) then
    raise exception 'admin_access_required' using errcode = '42501';
  end if;
  -- Même confirmation par code personnel que les autres décisions d'administration.
  perform private.require_recent_code();
  if v_decision not in ('APPROVE', 'REJECT') then
    raise exception 'invalid_listing_review' using errcode = '22023';
  end if;
  if v_decision = 'REJECT' and (v_note is null or char_length(v_note) < 5) then
    raise exception 'rejection_reason_required' using errcode = '22023';
  end if;
  if v_note is not null and char_length(v_note) > 1000 then
    raise exception 'review_note_too_long' using errcode = '22023';
  end if;
  v_status := case when v_decision = 'APPROVE'
    then 'VERIFIED'::public.verification_status
    else 'REJECTED'::public.verification_status end;

  case v_module
    when 'REAL_ESTATE' then
      update public.real_estate_listings set verification_status = v_status
      where id = p_listing_id and verification_status = 'PENDING'::public.verification_status
      returning provider_id into v_provider;
    when 'ACCOMMODATION' then
      update public.accommodations set verification_status = v_status
      where id = p_listing_id and verification_status = 'PENDING'::public.verification_status
      returning provider_id into v_provider;
    when 'RENTAL' then
      update public.vehicle_rentals set verification_status = v_status
      where id = p_listing_id and verification_status = 'PENDING'::public.verification_status
      returning provider_id into v_provider;
    else
      raise exception 'unsupported_listing_module' using errcode = '22023';
  end case;

  if v_provider is null then
    raise exception 'listing_not_pending' using errcode = 'P0002';
  end if;

  select sp.user_id into v_user from public.service_providers sp where sp.id = v_provider;

  insert into public.notifications(user_id, type, title, body, data)
  values (
    v_user, 'PROVIDER_LISTING',
    case when v_decision = 'APPROVE' then 'Votre annonce est en ligne'
         else 'Votre annonce est refusée' end,
    case when v_decision = 'APPROVE' then 'Les clients peuvent maintenant la voir.'
         else 'Motif : ' || v_note end,
    jsonb_build_object('route', '/provider', 'module', v_module, 'listing_id', p_listing_id)
  );

  insert into public.audit_logs(actor_id, action, entity_type, entity_id, metadata)
  values (v_uid, 'ADMIN_LISTING_' || v_decision || 'D', lower(v_module), p_listing_id,
          jsonb_build_object('note', v_note));
  return true;
end;
$function$;

-- ---------------------------------------------------------------------------
-- 5. Côté chauffeur des courses
-- ---------------------------------------------------------------------------

create or replace function private.verified_driver_id()
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_id uuid := private.verified_provider_id();
begin
  if not exists (
    select 1 from public.service_providers sp
    where sp.id = v_id and sp.provider_type in ('TAXI', 'MOTO_TAXI', 'VTC')
  ) then
    raise exception 'driver_profile_required' using errcode = '42501';
  end if;
  if not exists (
    select 1 from public.provider_vehicles v where v.provider_id = v_id and v.active
  ) then
    raise exception 'active_vehicle_required' using errcode = '42501';
  end if;
  return v_id;
end;
$function$;

revoke all on function private.verified_driver_id() from public, anon, authenticated;

-- Demandes de course en attente d'un chauffeur (dernières 2 heures).
create or replace function public.driver_open_ride_requests()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_rows jsonb;
begin
  perform private.verified_driver_id();
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', r.id, 'pickup', r.pickup, 'destination', r.destination,
           'fare_estimate', r.fare_estimate, 'created_at', r.created_at)
         order by r.created_at), '[]'::jsonb)
  into v_rows
  from public.ride_requests r
  where r.status in ('REQUESTED', 'MATCHING')
    and r.created_at > now() - interval '2 hours';
  return v_rows;
end;
$function$;

-- Courses prises par le chauffeur connecté.
create or replace function public.driver_my_rides()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_provider uuid := private.verified_provider_id();
  v_rows jsonb;
begin
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', r.id, 'pickup', r.pickup, 'destination', r.destination,
           'fare_estimate', r.fare_estimate, 'status', r.status,
           'created_at', r.created_at,
           'customer_name', coalesce(p.display_name, p.first_name))
         order by r.created_at desc), '[]'::jsonb)
  into v_rows
  from public.ride_assignments a
  join public.ride_requests r on r.id = a.ride_request_id
  left join public.profiles p on p.id = r.customer_id
  where a.provider_id = v_provider
    and a.status in ('ACCEPTED', 'COMPLETED')
    and r.created_at > now() - interval '30 days';
  return v_rows;
end;
$function$;

create or replace function public.driver_accept_ride(p_ride_request_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_provider uuid := private.verified_driver_id();
  v_status text;
  v_customer uuid;
begin
  select r.status, r.customer_id into v_status, v_customer
  from public.ride_requests r
  where r.id = p_ride_request_id
  for update;

  if not found then
    raise exception 'ride_not_found' using errcode = 'P0002';
  end if;
  if v_status not in ('REQUESTED', 'MATCHING') then
    raise exception 'ride_already_taken' using errcode = '55000';
  end if;
  if exists (
    select 1 from public.ride_assignments a
    join public.ride_requests r on r.id = a.ride_request_id
    where a.provider_id = v_provider and a.status = 'ACCEPTED'
      and r.status in ('ASSIGNED', 'DRIVER_ARRIVING', 'IN_RIDE')
  ) then
    raise exception 'driver_already_on_ride' using errcode = '55000';
  end if;

  update public.ride_requests set status = 'ASSIGNED' where id = p_ride_request_id;
  insert into public.ride_assignments(ride_request_id, provider_id, status)
  values (p_ride_request_id, v_provider, 'ACCEPTED');

  insert into public.notifications(user_id, type, title, body, data)
  values (v_customer, 'RIDE_STATUS', 'Un chauffeur a accepté votre course',
          'Il arrive vers votre point de départ.',
          jsonb_build_object('route', '/rides', 'ride_request_id', p_ride_request_id));
  return true;
end;
$function$;

-- Étapes de la course : DRIVER_ARRIVING, IN_RIDE, COMPLETED, ou RELEASE
-- (le chauffeur rend la course avant la prise en charge).
create or replace function public.driver_update_ride(
  p_ride_request_id uuid,
  p_step text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_provider uuid := private.verified_provider_id();
  v_step text := upper(btrim(coalesce(p_step, '')));
  v_status text;
  v_customer uuid;
  v_next text;
begin
  select r.status, r.customer_id into v_status, v_customer
  from public.ride_requests r
  join public.ride_assignments a on a.ride_request_id = r.id
  where r.id = p_ride_request_id
    and a.provider_id = v_provider and a.status = 'ACCEPTED'
  for update of r, a;

  if not found then
    raise exception 'ride_not_found' using errcode = 'P0002';
  end if;

  v_next := case
    when v_step = 'DRIVER_ARRIVING' and v_status = 'ASSIGNED' then 'DRIVER_ARRIVING'
    when v_step = 'IN_RIDE' and v_status in ('ASSIGNED', 'DRIVER_ARRIVING') then 'IN_RIDE'
    when v_step = 'COMPLETED' and v_status = 'IN_RIDE' then 'COMPLETED'
    when v_step = 'RELEASE' and v_status in ('ASSIGNED', 'DRIVER_ARRIVING') then 'REQUESTED'
  end;
  if v_next is null then
    raise exception 'ride_step_invalid' using errcode = '22023';
  end if;

  update public.ride_requests set status = v_next where id = p_ride_request_id;

  if v_step = 'COMPLETED' then
    update public.ride_assignments set status = 'COMPLETED'
    where ride_request_id = p_ride_request_id and provider_id = v_provider;
  elsif v_step = 'RELEASE' then
    update public.ride_assignments set status = 'REJECTED'
    where ride_request_id = p_ride_request_id and provider_id = v_provider;
  end if;

  insert into public.notifications(user_id, type, title, body, data)
  values (v_customer, 'RIDE_STATUS',
          case v_step
            when 'DRIVER_ARRIVING' then 'Votre chauffeur est en route'
            when 'IN_RIDE' then 'Course démarrée'
            when 'COMPLETED' then 'Course terminée'
            else 'Votre chauffeur s''est désisté' end,
          case v_step
            when 'RELEASE' then 'Nous cherchons un autre chauffeur.'
            else null end,
          jsonb_build_object('route', '/rides', 'ride_request_id', p_ride_request_id));
  return true;
end;
$function$;

-- ---------------------------------------------------------------------------
-- Droits d'exécution
-- ---------------------------------------------------------------------------

revoke all on function public.submit_service_provider_application(text, text, text) from public, anon;
revoke all on function public.get_my_service_provider() from public, anon;
revoke all on function public.admin_list_pending_provider_applications() from public, anon;
revoke all on function public.admin_review_provider_application(uuid, text, text) from public, anon;
revoke all on function public.provider_save_listing(text, jsonb, uuid) from public, anon;
revoke all on function public.provider_set_listing_active(text, uuid, boolean) from public, anon;
revoke all on function public.provider_my_listings(text) from public, anon;
revoke all on function public.transport_cancel_trip(uuid) from public, anon;
revoke all on function public.admin_list_pending_listings() from public, anon;
revoke all on function public.admin_review_listing(text, uuid, text, text) from public, anon;
revoke all on function public.driver_open_ride_requests() from public, anon;
revoke all on function public.driver_my_rides() from public, anon;
revoke all on function public.driver_accept_ride(uuid) from public, anon;
revoke all on function public.driver_update_ride(uuid, text) from public, anon;

grant execute on function public.submit_service_provider_application(text, text, text) to authenticated;
grant execute on function public.get_my_service_provider() to authenticated;
grant execute on function public.admin_list_pending_provider_applications() to authenticated;
grant execute on function public.admin_review_provider_application(uuid, text, text) to authenticated;
grant execute on function public.provider_save_listing(text, jsonb, uuid) to authenticated;
grant execute on function public.provider_set_listing_active(text, uuid, boolean) to authenticated;
grant execute on function public.provider_my_listings(text) to authenticated;
grant execute on function public.transport_cancel_trip(uuid) to authenticated;
grant execute on function public.admin_list_pending_listings() to authenticated;
grant execute on function public.admin_review_listing(text, uuid, text, text) to authenticated;
grant execute on function public.driver_open_ride_requests() to authenticated;
grant execute on function public.driver_my_rides() to authenticated;
grant execute on function public.driver_accept_ride(uuid) to authenticated;
grant execute on function public.driver_update_ride(uuid, text) to authenticated;

commit;
