-- Agents d'achat au marché.
-- 1. Inscription : un agent de type MARKET, même demande et même validation que les
--    agents de transport (pièce d'identité vérifiée par l'équipe), avec ses jours de marché.
-- 2. Le client choisit le jour et un agent présent ce jour-là, envoie sa liste de
--    condiments et le montant qu'il veut mettre.
-- 3. L'agent reçoit une alerte, voit la liste et le montant, accepte ou refuse avec
--    une raison proposée (montant insuffisant, prix en hausse...) et un montant proposé.
--    Le client peut augmenter le montant et renvoyer, ou annuler.
-- 4. L'agent achète, note la somme dépensée (jamais plus que le montant du client),
--    choisit un livreur validé et l'appelle ; le livreur accepte, récupère, livre.
-- Choix par défaut : le client paie à la livraison (achats + frais de l'agent + livraison) ;
-- l'application note les montants, sans commission. Frais de l'agent : 500 F, réglables
-- par la propriétaire. Les listes terminées sont effacées après 6 mois.

-- ---------------------------------------------------------------------------
-- 1. Inscription de l'agent (type MARKET) et jours de marché
-- ---------------------------------------------------------------------------
alter table public.transport_agent_applications drop constraint if exists transport_agent_applications_kind_check;
alter table public.transport_agent_applications add constraint transport_agent_applications_kind_check
  check (kind in ('TAXI', 'BUS', 'FREIGHT', 'PARCEL', 'RENTAL', 'MECHANIC', 'MARKET'));

-- Jours de la semaine où l'agent est au marché : 1 = lundi … 7 = dimanche.
alter table public.transport_agent_applications
  add column if not exists market_days smallint[] not null default '{}'::smallint[];
alter table public.transport_agent_applications drop constraint if exists transport_agent_applications_market_days_check;
alter table public.transport_agent_applications add constraint transport_agent_applications_market_days_check
  check (market_days <@ array[1, 2, 3, 4, 5, 6, 7]::smallint[] and cardinality(market_days) <= 7);

-- L'agent d'achat n'a pas de véhicule à faire vérifier.
create or replace function private.transport_agent_needs_vehicle(p_kind text, p_vehicle_type text)
returns boolean language sql immutable set search_path = '' as $$
  select upper(coalesce(p_kind, '')) not in ('MECHANIC', 'MARKET')
     and upper(coalesce(p_vehicle_type, '')) not in ('VELO', 'A_PIED');
$$;

create or replace function private.market_days_clean(p_days integer[]) returns smallint[]
language sql immutable set search_path = '' as $$
  select coalesce(array_agg(distinct d::smallint order by d::smallint), '{}'::smallint[])
  from unnest(coalesce(p_days, '{}'::integer[])) d where d between 1 and 7;
$$;

create or replace function public.request_market_agent(p_display_name text, p_market text, p_phone text,
                                                       p_days integer[])
returns uuid language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare
  v_user uuid := (select auth.uid());
  v_phone text := regexp_replace(coalesce(p_phone, ''), '[^0-9+]', '', 'g');
  v_days smallint[] := private.market_days_clean(p_days);
  v_id uuid;
begin
  perform private.require_active_account();
  if v_user is null then raise exception 'not_authenticated'; end if;
  if length(trim(coalesce(p_display_name, ''))) not between 2 and 120 then
    raise exception 'display_name_invalid';
  end if;
  if length(trim(coalesce(p_market, ''))) not between 2 and 120 then raise exception 'zone_required'; end if;
  if length(v_phone) not between 8 and 20 then raise exception 'phone_invalid'; end if;
  if cardinality(v_days) = 0 then raise exception 'market_days_required'; end if;

  insert into public.transport_agent_applications(user_id, kind, display_name, zone, phone, market_days)
  values (v_user, 'MARKET', trim(p_display_name), trim(p_market), v_phone, v_days)
  on conflict (user_id, kind) do update
     set display_name = excluded.display_name, zone = excluded.zone, phone = excluded.phone,
         market_days = excluded.market_days,
         status = case when public.transport_agent_applications.status = 'APPROVED' then 'APPROVED' else 'PENDING' end,
         review_note = case when public.transport_agent_applications.status = 'APPROVED'
                            then public.transport_agent_applications.review_note else null end,
         updated_at = now()
  returning id into v_id;

  insert into public.notifications(user_id, type, title, body, data)
  select au.user_id, 'admin_transport_agent_request', 'Nouvelle demande d’agent d’achat',
         trim(p_display_name) || ' demande à devenir agent d’achat au marché (' || trim(p_market) || ').',
         jsonb_build_object('type', 'admin_transport_agent_request', 'route', '/admin/partenaires',
                            'application_id', v_id::text)
  from public.admin_users au where au.active;
  return v_id;
end $$;

create or replace function public.market_agent_update(p_market text, p_phone text, p_days integer[])
returns void language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare
  v_phone text := regexp_replace(coalesce(p_phone, ''), '[^0-9+]', '', 'g');
  v_days smallint[] := private.market_days_clean(p_days);
begin
  perform private.require_active_account();
  if length(trim(coalesce(p_market, ''))) not between 2 and 120 then raise exception 'zone_required'; end if;
  if length(v_phone) not between 8 and 20 then raise exception 'phone_invalid'; end if;
  if cardinality(v_days) = 0 then raise exception 'market_days_required'; end if;
  update public.transport_agent_applications
     set zone = trim(p_market), phone = v_phone, market_days = v_days, updated_at = now()
   where user_id = (select auth.uid()) and kind = 'MARKET';
  if not found then raise exception 'application_not_found'; end if;
end $$;

create or replace function public.my_market_agent() returns jsonb
language sql stable security definer set search_path = 'pg_catalog', 'public' as $$
  select jsonb_build_object('id', a.id, 'display_name', a.display_name, 'market', a.zone, 'phone', a.phone,
           'days', to_jsonb(a.market_days), 'status', a.status, 'note', a.review_note, 'available', a.available,
           'rating', private.agent_rating(a.user_id))
  from public.transport_agent_applications a
  where a.user_id = (select auth.uid()) and a.kind = 'MARKET';
$$;

-- Validation par l'équipe : identique à 20261222140000, sauf le message de l'agent d'achat.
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

  if a.kind = 'MARKET' then
    perform private.vertical_notify(a.user_id,
      case when p_approve then 'market_agent_approved' else 'transport_agent_rejected' end,
      case when p_approve then 'Compte d’agent d’achat validé' else 'Demande d’agent refusée' end,
      case when p_approve then 'Ouvrez l’espace marché pour voir les listes des clients.'
           else 'Motif : ' || left(trim(p_reason), 200) end,
      case when p_approve then '/agent-marche' else '/partenaire' end,
      jsonb_build_object('kind', a.kind));
  else
    perform private.vertical_notify(a.user_id,
      case when p_approve then 'transport_agent_approved' else 'transport_agent_rejected' end,
      case when p_approve then 'Compte d’agent validé' else 'Demande d’agent refusée' end,
      case when p_approve then 'Ouvrez l’espace transport pour voir les demandes.'
           else 'Motif : ' || left(trim(p_reason), 200) end,
      case when p_approve then '/agent-transport' else '/partenaire' end,
      jsonb_build_object('kind', a.kind));
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 2. Frais de l'agent (réglage de la propriétaire)
-- ---------------------------------------------------------------------------
create or replace function private.market_agent_fee() returns numeric
language sql stable security definer set search_path = '' as $$
  select coalesce((select (ps.value->>'amount')::numeric from public.platform_settings ps
                   where ps.key = 'market_agent_fee'), 500);
$$;

create or replace function public.owner_set_market_agent_fee(p_amount numeric) returns numeric
language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
begin
  perform private.require_active_account();
  if not private.is_owner() then raise exception 'owner_only' using errcode = '42501'; end if;
  if p_amount is null or p_amount < 0 or p_amount > 50000 then raise exception 'amount_invalid'; end if;
  insert into public.platform_settings(key, value, updated_by, updated_at)
  values ('market_agent_fee', jsonb_build_object('amount', round(p_amount)), (select auth.uid()), now())
  on conflict (key) do update set value = excluded.value, updated_by = excluded.updated_by, updated_at = now();
  return round(p_amount);
end $$;

-- ---------------------------------------------------------------------------
-- 3. Listes d'achat
-- ---------------------------------------------------------------------------
create table if not exists public.market_errands (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references auth.users(id) on delete cascade,
  agent_user_id uuid not null references auth.users(id) on delete cascade,
  market text not null,
  market_date date not null,
  items jsonb not null check (jsonb_typeof(items) = 'array' and jsonb_array_length(items) between 1 and 40),
  budget numeric not null check (budget between 500 and 1000000),
  agent_fee numeric not null default 0 check (agent_fee >= 0),
  delivery_address jsonb not null,
  customer_phone text not null check (length(customer_phone) between 8 and 20),
  note text check (note is null or length(note) <= 300),
  status text not null default 'SENT'
    check (status in ('SENT', 'ACCEPTED', 'REFUSED', 'CANCELLED', 'BOUGHT', 'PICKED_UP', 'DELIVERED')),
  refuse_reason text check (refuse_reason is null or refuse_reason in
    ('INSUFFICIENT_AMOUNT', 'PRICES_UP', 'NOT_FOUND', 'NOT_AT_MARKET', 'TOO_FAR', 'OTHER')),
  refuse_note text check (refuse_note is null or length(refuse_note) <= 200),
  proposed_amount numeric check (proposed_amount is null or proposed_amount > 0),
  spent_amount numeric check (spent_amount is null or spent_amount >= 0),
  courier_user_id uuid references auth.users(id) on delete set null,
  courier_status text check (courier_status is null or courier_status in ('REQUESTED', 'ACCEPTED', 'DECLINED')),
  delivery_fee numeric check (delivery_fee is null or delivery_fee between 0 and 100000),
  customer_rating integer check (customer_rating is null or customer_rating between 1 and 5),
  accepted_at timestamptz,
  bought_at timestamptz,
  delivered_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (customer_id <> agent_user_id)
);
create index if not exists market_errands_customer_idx on public.market_errands(customer_id, created_at desc);
create index if not exists market_errands_agent_idx on public.market_errands(agent_user_id, status, market_date);
create index if not exists market_errands_courier_idx on public.market_errands(courier_user_id)
  where courier_user_id is not null;

-- Tout passe par les fonctions ci-dessous : aucune lecture ni écriture directe.
alter table public.market_errands enable row level security;
revoke all on public.market_errands from anon, authenticated;
drop policy if exists active_account_guard on public.market_errands;
create policy active_account_guard on public.market_errands as restrictive for all to authenticated
  using ((select private.is_active_account())) with check ((select private.is_active_account()));

create or replace function private.market_today() returns date
language sql stable set search_path = '' as $$
  select (now() at time zone 'Africa/Ouagadougou')::date;
$$;

create or replace function private.market_reason_label(p_reason text) returns text
language sql immutable set search_path = '' as $$
  select case p_reason
    when 'INSUFFICIENT_AMOUNT' then 'Montant insuffisant'
    when 'PRICES_UP' then 'Les prix des produits ont augmenté'
    when 'NOT_FOUND' then 'Certains produits sont introuvables au marché'
    when 'NOT_AT_MARKET' then 'Je ne serai pas au marché ce jour-là'
    when 'TOO_FAR' then 'L’adresse de livraison est trop loin'
    else 'Autre raison' end;
$$;

-- Liste propre : [{"name": "Tomates", "qty": "2 tas"}], 40 lignes au plus.
create or replace function private.market_clean_items(p_items jsonb) returns jsonb
language plpgsql immutable set search_path = '' as $$
declare v jsonb := '[]'::jsonb; e jsonb; v_name text; v_qty text;
begin
  if p_items is null or jsonb_typeof(p_items) <> 'array' then raise exception 'items_invalid'; end if;
  for e in select * from jsonb_array_elements(p_items) loop
    if jsonb_typeof(e) <> 'object' then raise exception 'items_invalid'; end if;
    v_name := left(trim(coalesce(e->>'name', '')), 80);
    v_qty := left(trim(coalesce(e->>'qty', '')), 40);
    if length(v_name) >= 2 then
      v := v || jsonb_build_array(jsonb_build_object('name', v_name, 'qty', nullif(v_qty, '')));
    end if;
  end loop;
  if jsonb_array_length(v) not between 1 and 40 then raise exception 'items_invalid'; end if;
  return v;
end $$;

create or replace function private.market_notify(p_user uuid, p_type text, p_title text, p_body text,
                                                 p_route text, p_errand uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform private.vertical_notify(p_user, p_type, p_title, p_body, p_route,
                                  jsonb_build_object('market_errand_id', p_errand::text));
exception when others then
  return;
end $$;

create or replace function private.market_items_summary(p_items jsonb) returns text
language sql immutable set search_path = '' as $$
  select jsonb_array_length(p_items) || ' produit(s)';
$$;

-- Vue d'une liste selon qui regarde. Le téléphone et l'adresse exacte du client
-- ne sont montrés à l'agent qu'une fois la liste acceptée, au livreur qu'une fois la course acceptée.
create or replace function private.market_errand_json(e public.market_errands, p_viewer text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_open boolean := e.status in ('ACCEPTED', 'BOUGHT', 'PICKED_UP');
  v_courier_ok boolean := e.courier_status = 'ACCEPTED' and e.status in ('ACCEPTED', 'BOUGHT', 'PICKED_UP');
  v jsonb;
begin
  v := jsonb_build_object(
    'id', e.id, 'market', e.market, 'market_date', e.market_date, 'items', e.items, 'budget', e.budget,
    'agent_fee', e.agent_fee, 'note', e.note, 'status', e.status,
    'refuse_reason', e.refuse_reason, 'refuse_label',
      case when e.refuse_reason is null then null else private.market_reason_label(e.refuse_reason) end,
    'refuse_note', e.refuse_note, 'proposed_amount', e.proposed_amount, 'spent_amount', e.spent_amount,
    'delivery_fee', e.delivery_fee, 'courier_status', e.courier_status,
    'total_to_pay', case when e.spent_amount is null then null
                         else e.spent_amount + e.agent_fee + coalesce(e.delivery_fee, 0) end,
    'address_label', e.delivery_address->>'label', 'created_at', e.created_at, 'updated_at', e.updated_at,
    'rated', e.customer_rating is not null);

  if p_viewer = 'CUSTOMER' then
    v := v || jsonb_build_object(
      'agent_name', (select a.display_name from public.transport_agent_applications a
                     where a.user_id = e.agent_user_id and a.kind = 'MARKET'),
      'agent_phone', case when v_open or e.status = 'DELIVERED' then
                       (select a.phone from public.transport_agent_applications a
                        where a.user_id = e.agent_user_id and a.kind = 'MARKET') end,
      'courier_name', case when v_courier_ok then private.user_label(e.courier_user_id) end,
      'courier_phone', case when v_courier_ok then
                         (select ca.phone from public.courier_applications ca where ca.user_id = e.courier_user_id) end);
  elsif p_viewer = 'AGENT' then
    v := v || jsonb_build_object(
      'customer_name', private.user_label(e.customer_id),
      'customer_phone', case when v_open then e.customer_phone end,
      'delivery_address', case when v_open then e.delivery_address end,
      'courier_name', case when e.courier_user_id is not null then private.user_label(e.courier_user_id) end,
      'courier_phone', case when e.courier_user_id is not null then
                         (select ca.phone from public.courier_applications ca where ca.user_id = e.courier_user_id) end);
  elsif p_viewer = 'COURIER' then
    v := v || jsonb_build_object(
      'agent_name', (select a.display_name from public.transport_agent_applications a
                     where a.user_id = e.agent_user_id and a.kind = 'MARKET'),
      'agent_phone', (select a.phone from public.transport_agent_applications a
                      where a.user_id = e.agent_user_id and a.kind = 'MARKET'),
      'customer_name', case when v_courier_ok then private.user_label(e.customer_id) end,
      'customer_phone', case when v_courier_ok then e.customer_phone end,
      'delivery_address', case when v_courier_ok then e.delivery_address end);
  end if;
  return v;
end $$;

-- Côté client ----------------------------------------------------------------

-- Agents validés et disponibles qui sont au marché ce jour-là.
create or replace function public.market_agents_for_day(p_date date) returns jsonb
language plpgsql stable security definer set search_path = 'pg_catalog', 'public' as $$
declare v_dow smallint := extract(isodow from p_date)::smallint;
begin
  perform private.require_active_account();
  if p_date is null or p_date < private.market_today() or p_date > private.market_today() + 30 then
    raise exception 'market_date_invalid';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('agent_id', a.id, 'name', a.display_name, 'market', a.zone,
                                        'days', to_jsonb(a.market_days), 'rating', private.agent_rating(a.user_id))
                     order by a.zone, a.display_name)
    from public.transport_agent_applications a
    where a.kind = 'MARKET' and a.status = 'APPROVED' and a.available
      and v_dow = any(a.market_days) and a.user_id <> (select auth.uid())), '[]'::jsonb);
end $$;

create or replace function public.market_send_list(p_agent_id uuid, p_market_date date, p_items jsonb,
                                                   p_budget numeric, p_address jsonb, p_phone text,
                                                   p_note text default null)
returns uuid language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare
  v_user uuid := (select auth.uid());
  v_phone text := regexp_replace(coalesce(p_phone, ''), '[^0-9+]', '', 'g');
  v_items jsonb := private.market_clean_items(p_items);
  a public.transport_agent_applications%rowtype;
  v_label text := left(trim(coalesce(p_address->>'label', '')), 200);
  v_id uuid;
begin
  perform private.require_active_account();
  if v_user is null then raise exception 'not_authenticated'; end if;
  if p_market_date is null or p_market_date < private.market_today() or p_market_date > private.market_today() + 30 then
    raise exception 'market_date_invalid';
  end if;
  if p_budget is null or p_budget < 500 or p_budget > 1000000 then raise exception 'budget_invalid'; end if;
  if length(v_label) < 3 then raise exception 'address_required'; end if;
  if length(v_phone) not between 8 and 20 then raise exception 'phone_invalid'; end if;

  select * into a from public.transport_agent_applications
   where id = p_agent_id and kind = 'MARKET' and status = 'APPROVED' and available;
  if not found or a.user_id = v_user then raise exception 'agent_unavailable'; end if;
  if not (extract(isodow from p_market_date)::smallint = any(a.market_days)) then
    raise exception 'agent_not_at_market';
  end if;
  if (select count(*) from public.market_errands e
      where e.customer_id = v_user and e.status in ('SENT', 'REFUSED')) >= 5 then
    raise exception 'too_many_open_lists';
  end if;

  insert into public.market_errands(customer_id, agent_user_id, market, market_date, items, budget, agent_fee,
                                    delivery_address, customer_phone, note)
  values (v_user, a.user_id, a.zone, p_market_date, v_items, round(p_budget), private.market_agent_fee(),
          jsonb_strip_nulls(jsonb_build_object('label', v_label,
                                               'latitude', private.jsonb_lat(p_address),
                                               'longitude', private.jsonb_lng(p_address))),
          v_phone, nullif(left(trim(coalesce(p_note, '')), 300), ''))
  returning id into v_id;

  perform private.market_notify(a.user_id, 'market_agent_new_list', 'Nouvelle liste du marché',
    private.market_items_summary(v_items) || ', ' || private.format_amount(round(p_budget)) || ' F, pour le '
      || to_char(p_market_date, 'DD/MM') || '. Acceptez ou refusez.',
    '/agent-marche', v_id);
  return v_id;
end $$;

-- Après un refus : le client change le montant (et la liste) puis renvoie au même agent.
create or replace function public.market_resend_list(p_errand_id uuid, p_budget numeric, p_items jsonb default null)
returns void language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare e public.market_errands%rowtype;
begin
  perform private.require_active_account();
  select * into e from public.market_errands where id = p_errand_id and customer_id = (select auth.uid()) for update;
  if not found then raise exception 'not_found'; end if;
  if e.status <> 'REFUSED' then raise exception 'invalid_status'; end if;
  if e.market_date < private.market_today() then raise exception 'market_date_invalid'; end if;
  if p_budget is null or p_budget < 500 or p_budget > 1000000 then raise exception 'budget_invalid'; end if;
  update public.market_errands
     set budget = round(p_budget),
         items = case when p_items is null then items else private.market_clean_items(p_items) end,
         status = 'SENT', refuse_reason = null, refuse_note = null, proposed_amount = null, updated_at = now()
   where id = e.id;
  perform private.market_notify(e.agent_user_id, 'market_agent_new_list', 'Liste renvoyée',
    'Le client propose maintenant ' || private.format_amount(round(p_budget)) || ' F. Acceptez ou refusez.',
    '/agent-marche', e.id);
end $$;

create or replace function public.market_cancel_list(p_errand_id uuid) returns void
language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare e public.market_errands%rowtype;
begin
  perform private.require_active_account();
  select * into e from public.market_errands where id = p_errand_id and customer_id = (select auth.uid()) for update;
  if not found then raise exception 'not_found'; end if;
  -- Une fois acceptée, l'agent a peut-être déjà acheté : on ne peut plus annuler seul.
  if e.status not in ('SENT', 'REFUSED') then raise exception 'invalid_status'; end if;
  update public.market_errands set status = 'CANCELLED', updated_at = now() where id = e.id;
  if e.status = 'SENT' then
    perform private.market_notify(e.agent_user_id, 'market_agent_list_cancelled', 'Liste annulée',
      'Le client a annulé sa liste du ' || to_char(e.market_date, 'DD/MM') || '.', '/agent-marche', e.id);
  end if;
end $$;

create or replace function public.my_market_errands() returns jsonb
language sql stable security definer set search_path = 'pg_catalog', 'public' as $$
  select coalesce(jsonb_agg(private.market_errand_json(e, 'CUSTOMER') order by e.created_at desc), '[]'::jsonb)
  from public.market_errands e
  where e.id in (select x.id from public.market_errands x where x.customer_id = (select auth.uid())
                 order by x.created_at desc limit 50);
$$;

create or replace function public.market_rate_agent(p_errand_id uuid, p_rating integer, p_comment text default null)
returns void language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare e public.market_errands%rowtype;
begin
  perform private.require_active_account();
  if p_rating is null or p_rating not between 1 and 5 then raise exception 'rating_invalid'; end if;
  select * into e from public.market_errands
   where id = p_errand_id and customer_id = (select auth.uid()) and status = 'DELIVERED' for update;
  if not found then raise exception 'not_rateable'; end if;
  insert into public.transport_agent_reviews(agent_user_id, customer_id, kind, source_id, rating, comment)
  values (e.agent_user_id, e.customer_id, 'MARKET', e.id, p_rating,
          nullif(left(trim(coalesce(p_comment, '')), 500), ''))
  on conflict (customer_id, source_id) do update set rating = excluded.rating, comment = excluded.comment;
  update public.market_errands set customer_rating = p_rating, updated_at = now() where id = e.id;
end $$;

-- Côté agent -----------------------------------------------------------------

create or replace function private.market_agent_errand(p_errand_id uuid) returns public.market_errands
language plpgsql security definer set search_path = '' as $$
declare e public.market_errands%rowtype;
begin
  perform private.require_transport_agent('MARKET');
  select * into e from public.market_errands
   where id = p_errand_id and agent_user_id = (select auth.uid()) for update;
  if not found then raise exception 'not_found'; end if;
  return e;
end $$;

create or replace function public.agent_market_errands() returns jsonb
language plpgsql stable security definer set search_path = 'pg_catalog', 'public' as $$
begin
  perform private.require_transport_agent('MARKET');
  return coalesce((
    select jsonb_agg(private.market_errand_json(e, 'AGENT')
                     order by (e.status = 'SENT') desc, e.market_date, e.created_at desc)
    from public.market_errands e
    where e.id in (select x.id from public.market_errands x
                   where x.agent_user_id = (select auth.uid())
                     and (x.status in ('SENT', 'ACCEPTED', 'BOUGHT', 'PICKED_UP') or x.updated_at > now() - interval '14 days')
                   order by x.created_at desc limit 100)), '[]'::jsonb);
end $$;

create or replace function public.market_accept_list(p_errand_id uuid) returns void
language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare e public.market_errands%rowtype := private.market_agent_errand(p_errand_id);
begin
  if e.status <> 'SENT' then raise exception 'invalid_status'; end if;
  update public.market_errands set status = 'ACCEPTED', accepted_at = now(), updated_at = now() where id = e.id;
  perform private.market_notify(e.customer_id, 'market_list_update', 'Liste acceptée',
    'L’agent fera vos achats au marché le ' || to_char(e.market_date, 'DD/MM') || '. Vous paierez à la livraison.',
    '/marche', e.id);
end $$;

create or replace function public.market_refuse_list(p_errand_id uuid, p_reason text, p_note text default null,
                                                     p_proposed_amount numeric default null)
returns void language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare
  e public.market_errands%rowtype := private.market_agent_errand(p_errand_id);
  v_reason text := upper(trim(coalesce(p_reason, '')));
  v_note text := nullif(left(trim(coalesce(p_note, '')), 200), '');
begin
  -- Refus d'une nouvelle liste, ou abandon d'une liste acceptée avant l'achat.
  if e.status not in ('SENT', 'ACCEPTED') then raise exception 'invalid_status'; end if;
  if v_reason not in ('INSUFFICIENT_AMOUNT', 'PRICES_UP', 'NOT_FOUND', 'NOT_AT_MARKET', 'TOO_FAR', 'OTHER') then
    raise exception 'reason_invalid';
  end if;
  if v_reason = 'OTHER' and v_note is null then raise exception 'reason_required'; end if;
  if p_proposed_amount is not null and (p_proposed_amount <= e.budget or p_proposed_amount > 1000000) then
    raise exception 'proposed_amount_invalid';
  end if;
  update public.market_errands
     set status = 'REFUSED', refuse_reason = v_reason, refuse_note = v_note,
         proposed_amount = round(p_proposed_amount), courier_user_id = null, courier_status = null,
         delivery_fee = null, updated_at = now()
   where id = e.id;
  perform private.market_notify(e.customer_id, 'market_list_update', 'Liste refusée',
    private.market_reason_label(v_reason)
      || coalesce('. Montant proposé : ' || private.format_amount(round(p_proposed_amount)) || ' F', '')
      || '. Vous pouvez changer le montant et renvoyer.',
    '/marche', e.id);
  if e.courier_user_id is not null and e.courier_status in ('REQUESTED', 'ACCEPTED') then
    perform private.market_notify(e.courier_user_id, 'courier_market_cancelled', 'Course du marché annulée',
      'L’agent a annulé la course.', '/courier', e.id);
  end if;
end $$;

create or replace function public.market_mark_bought(p_errand_id uuid, p_spent_amount numeric) returns void
language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare e public.market_errands%rowtype := private.market_agent_errand(p_errand_id);
begin
  if e.status <> 'ACCEPTED' then raise exception 'invalid_status'; end if;
  -- Jamais plus que le montant accepté par le client.
  if p_spent_amount is null or p_spent_amount <= 0 or p_spent_amount > e.budget then
    raise exception 'spent_amount_invalid';
  end if;
  update public.market_errands set status = 'BOUGHT', spent_amount = round(p_spent_amount), bought_at = now(),
         updated_at = now() where id = e.id;
  perform private.market_notify(e.customer_id, 'market_list_update', 'Achats faits',
    'Achats : ' || private.format_amount(round(p_spent_amount)) || ' F. Un livreur va vous les apporter.',
    '/marche', e.id);
end $$;

-- Livreurs validés et disponibles, ceux de la zone du marché d'abord.
create or replace function public.market_couriers(p_errand_id uuid) returns jsonb
language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare e public.market_errands%rowtype := private.market_agent_errand(p_errand_id);
begin
  if e.status not in ('ACCEPTED', 'BOUGHT') then raise exception 'invalid_status'; end if;
  return coalesce((
    select jsonb_agg(x.j - 'sort' order by (x.j->>'near')::boolean desc, x.j->>'name') from (
      select jsonb_build_object('courier_id', ca.user_id, 'name', private.user_label(ca.user_id),
                                'zone', ca.zone, 'vehicle_type', ca.vehicle_type, 'phone', ca.phone,
                                'near', position(lower(trim(ca.zone)) in lower(e.market || ' ' || coalesce(e.delivery_address->>'label', ''))) > 0
                                        or position(lower(trim(e.market)) in lower(ca.zone)) > 0) j
      from public.courier_applications ca
      where ca.status = 'APPROVED' and ca.available and ca.user_id not in (e.agent_user_id, e.customer_id)
      order by ca.updated_at desc
      limit 30) x), '[]'::jsonb);
end $$;

create or replace function public.market_pick_courier(p_errand_id uuid, p_courier_id uuid,
                                                      p_delivery_fee numeric default null)
returns void language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare e public.market_errands%rowtype := private.market_agent_errand(p_errand_id);
begin
  if e.status not in ('ACCEPTED', 'BOUGHT') then raise exception 'invalid_status'; end if;
  if e.courier_status in ('REQUESTED', 'ACCEPTED') then raise exception 'courier_already_chosen'; end if;
  if p_delivery_fee is not null and (p_delivery_fee < 0 or p_delivery_fee > 100000) then
    raise exception 'delivery_fee_invalid';
  end if;
  if p_courier_id in (e.agent_user_id, e.customer_id) or not exists (
       select 1 from public.courier_applications ca
       where ca.user_id = p_courier_id and ca.status = 'APPROVED' and ca.available) then
    raise exception 'courier_unavailable';
  end if;
  update public.market_errands
     set courier_user_id = p_courier_id, courier_status = 'REQUESTED', delivery_fee = round(p_delivery_fee),
         updated_at = now()
   where id = e.id;
  perform private.market_notify(p_courier_id, 'courier_market_request', 'Course du marché',
    'Un agent d’achat vous demande de livrer depuis ' || e.market
      || coalesce(' vers ' || (e.delivery_address->>'label'), '')
      || coalesce(' (' || private.format_amount(round(p_delivery_fee)) || ' F)', '') || '.',
    '/courier', e.id);
end $$;

-- Côté livreur ---------------------------------------------------------------

create or replace function private.require_approved_courier() returns void
language plpgsql stable security definer set search_path = '' as $$
begin
  perform private.require_active_account();
  if not exists (select 1 from public.courier_applications ca
                 where ca.user_id = (select auth.uid()) and ca.status = 'APPROVED') then
    raise exception 'courier_not_approved' using errcode = '42501';
  end if;
end $$;

create or replace function public.courier_market_jobs() returns jsonb
language plpgsql stable security definer set search_path = 'pg_catalog', 'public' as $$
begin
  perform private.require_approved_courier();
  return coalesce((
    select jsonb_agg(private.market_errand_json(e, 'COURIER') order by e.updated_at desc)
    from public.market_errands e
    where e.courier_user_id = (select auth.uid())
      and ((e.courier_status in ('REQUESTED', 'ACCEPTED') and e.status in ('ACCEPTED', 'BOUGHT', 'PICKED_UP'))
           or (e.status = 'DELIVERED' and e.delivered_at > now() - interval '7 days'))), '[]'::jsonb);
end $$;

create or replace function public.courier_market_answer(p_errand_id uuid, p_accept boolean) returns void
language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare e public.market_errands%rowtype;
begin
  perform private.require_approved_courier();
  select * into e from public.market_errands
   where id = p_errand_id and courier_user_id = (select auth.uid()) for update;
  if not found then raise exception 'not_found'; end if;
  if e.courier_status <> 'REQUESTED' or e.status not in ('ACCEPTED', 'BOUGHT') then
    raise exception 'invalid_status';
  end if;
  if coalesce(p_accept, false) then
    update public.market_errands set courier_status = 'ACCEPTED', updated_at = now() where id = e.id;
    perform private.market_notify(e.agent_user_id, 'market_agent_courier', 'Livreur trouvé',
      private.user_label(e.courier_user_id) || ' a accepté la course.', '/agent-marche', e.id);
  else
    update public.market_errands set courier_status = 'DECLINED', courier_user_id = null, delivery_fee = null,
           updated_at = now() where id = e.id;
    perform private.market_notify(e.agent_user_id, 'market_agent_courier', 'Livreur indisponible',
      'Le livreur a refusé la course. Choisissez-en un autre.', '/agent-marche', e.id);
  end if;
end $$;

create or replace function public.courier_market_update(p_errand_id uuid, p_status text) returns void
language plpgsql security definer set search_path = 'pg_catalog', 'public' as $$
declare e public.market_errands%rowtype; v_status text := upper(trim(coalesce(p_status, '')));
begin
  perform private.require_approved_courier();
  select * into e from public.market_errands
   where id = p_errand_id and courier_user_id = (select auth.uid()) and courier_status = 'ACCEPTED' for update;
  if not found then raise exception 'not_found'; end if;
  if v_status = 'PICKED_UP' and e.status = 'BOUGHT' then
    update public.market_errands set status = 'PICKED_UP', updated_at = now() where id = e.id;
    perform private.market_notify(e.customer_id, 'market_list_update', 'Vos achats sont en route',
      'Le livreur a récupéré vos achats au marché.', '/marche', e.id);
  elsif v_status = 'DELIVERED' and e.status = 'PICKED_UP' then
    update public.market_errands set status = 'DELIVERED', delivered_at = now(), updated_at = now() where id = e.id;
    perform private.record_agent_earning(e.agent_user_id, 'MARKET', 'MARKET_ERRAND', e.id, e.agent_fee);
    perform private.market_notify(e.customer_id, 'market_list_update', 'Achats livrés',
      'Total payé : ' || private.format_amount(e.spent_amount + e.agent_fee + coalesce(e.delivery_fee, 0))
        || ' F. Notez votre agent.', '/marche', e.id);
    perform private.market_notify(e.agent_user_id, 'market_agent_delivered', 'Liste livrée',
      'Le client a reçu ses achats.', '/agent-marche', e.id);
  else
    raise exception 'invalid_status';
  end if;
end $$;

-- Côté équipe ----------------------------------------------------------------

create or replace function public.admin_market_overview() returns jsonb
language plpgsql stable security definer set search_path = 'pg_catalog', 'public' as $$
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'not_authorized' using errcode = '42501'; end if;
  return jsonb_build_object(
    'agent_fee', private.market_agent_fee(),
    'agents', (select count(*) from public.transport_agent_applications a where a.kind = 'MARKET' and a.status = 'APPROVED'),
    'agents_pending', (select count(*) from public.transport_agent_applications a where a.kind = 'MARKET' and a.status = 'PENDING'),
    'by_status', coalesce((select jsonb_object_agg(s.status, s.n) from (
        select e.status, count(*) n from public.market_errands e
        where e.created_at > now() - interval '30 days' group by e.status) s), '{}'::jsonb),
    'refusals', coalesce((select jsonb_object_agg(r.refuse_reason, r.n) from (
        select e.refuse_reason, count(*) n from public.market_errands e
        where e.refuse_reason is not null and e.created_at > now() - interval '30 days' group by e.refuse_reason) r), '{}'::jsonb),
    -- Les dernières listes, sans téléphone ni adresse.
    'recent', coalesce((select jsonb_agg(jsonb_build_object(
        'id', e.id, 'market', e.market, 'market_date', e.market_date, 'status', e.status,
        'items_count', jsonb_array_length(e.items), 'budget', e.budget, 'spent_amount', e.spent_amount,
        'refuse_reason', e.refuse_reason, 'courier_status', e.courier_status,
        'agent_name', (select a.display_name from public.transport_agent_applications a
                       where a.user_id = e.agent_user_id and a.kind = 'MARKET'),
        'created_at', e.created_at) order by e.created_at desc)
      from public.market_errands e
      where e.id in (select x.id from public.market_errands x order by x.created_at desc limit 50)), '[]'::jsonb));
end $$;

-- ---------------------------------------------------------------------------
-- 4. Effacement : les listes terminées depuis plus de 6 mois sont supprimées.
-- ---------------------------------------------------------------------------
create or replace function private.purge_old_market_errands(p_months integer default 6) returns integer
language plpgsql security definer set search_path = pg_catalog, public as $$
declare v_count integer;
begin
  delete from public.market_errands
   where status in ('DELIVERED', 'CANCELLED', 'REFUSED')
     and updated_at < now() - make_interval(months => p_months);
  get diagnostics v_count = row_count;
  return v_count;
end $$;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    if exists (select 1 from cron.job where jobname = 'purge-market-errands-6-months') then
      perform cron.unschedule('purge-market-errands-6-months');
    end if;
    perform cron.schedule('purge-market-errands-6-months', '25 3 * * *',
      'select private.purge_old_market_errands(6);');
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 5. Droits
-- ---------------------------------------------------------------------------
do $$
declare f text;
begin
  foreach f in array array[
    'private.transport_agent_needs_vehicle(text,text)', 'private.market_days_clean(integer[])',
    'private.market_agent_fee()', 'private.market_today()', 'private.market_reason_label(text)',
    'private.market_clean_items(jsonb)', 'private.market_notify(uuid,text,text,text,text,uuid)',
    'private.market_items_summary(jsonb)', 'private.market_errand_json(public.market_errands,text)',
    'private.market_agent_errand(uuid)', 'private.require_approved_courier()',
    'private.purge_old_market_errands(integer)'
  ] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
  end loop;

  foreach f in array array[
    'public.request_market_agent(text,text,text,integer[])',
    'public.market_agent_update(text,text,integer[])', 'public.my_market_agent()',
    'public.admin_review_transport_agent(uuid,boolean,text)',
    'public.owner_set_market_agent_fee(numeric)',
    'public.market_agents_for_day(date)',
    'public.market_send_list(uuid,date,jsonb,numeric,jsonb,text,text)',
    'public.market_resend_list(uuid,numeric,jsonb)', 'public.market_cancel_list(uuid)',
    'public.my_market_errands()', 'public.market_rate_agent(uuid,integer,text)',
    'public.agent_market_errands()', 'public.market_accept_list(uuid)',
    'public.market_refuse_list(uuid,text,text,numeric)', 'public.market_mark_bought(uuid,numeric)',
    'public.market_couriers(uuid)', 'public.market_pick_courier(uuid,uuid,numeric)',
    'public.courier_market_jobs()', 'public.courier_market_answer(uuid,boolean)',
    'public.courier_market_update(uuid,text)', 'public.admin_market_overview()'
  ] loop
    execute format('revoke all on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end $$;

-- ---------------------------------------------------------------------------
-- 6. Raccourci « Courses au marché » parmi les modules
-- ---------------------------------------------------------------------------
insert into public.marketplace_modules(key, label, route, icon_name, enabled, sort_order, config)
values ('market_errands', 'Courses au marché', '/marche', 'shopping_basket', true, 65, '{}'::jsonb)
on conflict (key) do nothing;
