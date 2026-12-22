-- Espace livreur, suite (22 déc. 2026).
--
-- 1. Argent à remettre : courier_my_cash donne au livreur le total encaissé
--    auprès des clients (paiement à la livraison) qu'il n'a pas encore remis.
-- 2. Missions de sa zone : courier_available_packages classe d'abord les missions
--    de la zone du livreur (secteur, puis ville) ; une nouvelle mission prévient
--    d'abord les livreurs de la zone, et tous les livreurs si personne n'y est.
-- 3. Véhicule : plaque et photo du véhicule (moto, tricycle, voiture). La pièce
--    d'identité était déjà demandée ; la validation exige maintenant aussi le véhicule.

-- ---------------------------------------------------------------------------
-- 1. Argent à remettre
-- ---------------------------------------------------------------------------

create or replace function public.courier_my_cash()
returns jsonb
language plpgsql
stable
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_user uuid := (select auth.uid());
begin
  perform private.require_active_account();
  if v_user is null or not private.has_role('COURIER'::public.user_role) then
    raise exception 'courier_role_required' using errcode = '42501';
  end if;
  return (
    select jsonb_build_object(
      'amount', coalesce(sum(pa.amount), 0),
      'orders', count(*),
      'oldest_at', min(pa.updated_at),
      'overdue', coalesce(min(pa.updated_at) < now() - interval '24 hours', false))
    from public.payments pa
    where pa.provider = 'CASH_ON_DELIVERY' and pa.status = 'SUCCEEDED'
      and pa.metadata->>'remitted_at' is null
      and pa.metadata->>'collected_by' = v_user::text
  );
end;
$function$;

revoke all on function public.courier_my_cash() from public, anon;
grant execute on function public.courier_my_cash() to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 2. Missions de sa zone
-- ---------------------------------------------------------------------------

-- Texte de lieu comparable : minuscules, sans accents, sans espaces ni ponctuation.
create or replace function private.norm_place(p_text text)
returns text
language sql
immutable
set search_path to ''
as $function$
  select regexp_replace(
           translate(lower(coalesce(p_text, '')),
                     'àâäáãéèêëíìîïóòôöõúùûüçñ', 'aaaaaeeeeiiiiooooouuuucn'),
           '[^a-z0-9]', '', 'g');
$function$;

-- 2 = même secteur, 1 = même ville, 0 = ailleurs ou zone inconnue.
create or replace function private.courier_zone_rank(p_zone text, p_address jsonb)
returns integer
language sql
immutable
set search_path to ''
as $function$
  select case
    when length(private.norm_place(p_zone)) < 2 then 0
    when length(private.norm_place(p_address->>'sector')) >= 1
         and (position(private.norm_place(p_address->>'sector') in private.norm_place(p_zone)) > 0
              or position(private.norm_place('secteur ' || (p_address->>'sector')) in private.norm_place(p_zone)) > 0)
      then 2
    when length(private.norm_place(p_address->>'city')) >= 2
         and position(private.norm_place(p_address->>'city') in private.norm_place(p_zone)) > 0
      then 1
    else 0
  end;
$function$;

revoke all on function private.norm_place(text) from public, anon, authenticated;
revoke all on function private.courier_zone_rank(text, jsonb) from public, anon, authenticated;

drop function if exists public.courier_available_packages();
create function public.courier_available_packages()
returns table(package_id uuid, shop_name text, shop_address text, city text, delivery_fee numeric,
              ready_since timestamptz, shop_latitude double precision, shop_longitude double precision,
              delivery_latitude double precision, delivery_longitude double precision,
              delivery_sector text, delivery_province text, delivery_region text, zone_rank integer)
language plpgsql
stable
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_zone text;
begin
  perform private.require_active_account();
  if not private.has_role('COURIER'::public.user_role) then raise exception 'courier_role_required' using errcode = '42501'; end if;
  if not coalesce((select ca.available from public.courier_applications ca where ca.user_id = (select auth.uid())), true) then return; end if;
  select ca.zone into v_zone from public.courier_applications ca where ca.user_id = (select auth.uid());
  return query select op.id, sh.name, sh.address, o.delivery_address->>'city', o.delivery_fee, op.updated_at,
    case when sh.location is null then null else st_y(sh.location::geometry) end,
    case when sh.location is null then null else st_x(sh.location::geometry) end,
    case when (o.delivery_address->>'latitude') ~ '^-?[0-9]+(\.[0-9]+)?$' then (o.delivery_address->>'latitude')::double precision end,
    case when (o.delivery_address->>'longitude') ~ '^-?[0-9]+(\.[0-9]+)?$' then (o.delivery_address->>'longitude')::double precision end,
    o.delivery_address->>'sector', o.delivery_address->>'province', o.delivery_address->>'region',
    private.courier_zone_rank(v_zone, o.delivery_address)
  from public.order_packages op
  join public.order_groups og on og.id = op.order_group_id and og.status = 'READY_FOR_PICKUP'
  join public.orders o on o.id = og.order_id
  join public.shops sh on sh.id = og.shop_id
  where op.status in ('CREATED','READY_FOR_PICKUP')
    and not private.cod_unconfirmed(o.id)
    and not exists (select 1 from public.delivery_assignments da where da.package_id = op.id and da.status not in ('CANCELLED','DELIVERED'))
  order by private.courier_zone_rank(v_zone, o.delivery_address) desc, op.updated_at
  limit 50;
end $function$;

revoke all on function public.courier_available_packages() from public, anon;
grant execute on function public.courier_available_packages() to authenticated, service_role;

create or replace function private.notify_couriers_new_mission()
returns trigger
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  r record;
  v_from text;
  v_to text;
  v_best integer;
begin
  if new.status::text <> 'READY_FOR_PICKUP' or old.status is not distinct from new.status then
    return new;
  end if;

  for r in
    select op.id as package_id, sh.name as shop_name, sh.address as shop_address,
           o.delivery_address as addr
    from public.order_packages op
    join public.orders o on o.id = new.order_id
    join public.shops sh on sh.id = new.shop_id
    where op.order_group_id = new.id
      and op.status in ('CREATED','READY_FOR_PICKUP')
      and not exists (select 1 from public.delivery_assignments da
                      where da.package_id = op.id and da.status not in ('CANCELLED','DELIVERED'))
  loop
    v_from := concat_ws(', ', nullif(trim(r.shop_name), ''), nullif(trim(r.shop_address), ''));
    v_to := concat_ws(', ',
      nullif(trim(r.addr->>'sector'), ''),
      nullif(trim(r.addr->>'city'), ''),
      nullif(trim(r.addr->>'province'), ''));

    -- D'abord les livreurs disponibles de la zone (secteur, sinon ville) ;
    -- si personne n'y est, tous les livreurs disponibles.
    select coalesce(max(private.courier_zone_rank(ca.zone, r.addr)), 0) into v_best
    from public.user_roles ur
    left join public.courier_applications ca on ca.user_id = ur.user_id
    where ur.role = 'COURIER'::public.user_role
      and coalesce(ca.available, true);

    insert into public.notifications(user_id, type, title, body, data)
    select ur.user_id, 'courier_new_mission', 'Nouvelle mission disponible',
           'Retrait : ' || coalesce(nullif(v_from, ''), 'boutique') ||
           ' → Livraison : ' || coalesce(nullif(v_to, ''), 'adresse du client'),
           jsonb_build_object('type', 'courier_new_mission', 'package_id', r.package_id::text)
    from public.user_roles ur
    left join public.courier_applications ca on ca.user_id = ur.user_id
    where ur.role = 'COURIER'::public.user_role
      and coalesce(ca.available, true)
      and (v_best = 0 or private.courier_zone_rank(ca.zone, r.addr) = v_best)
    limit 200;
  end loop;
  return new;
exception when others then
  return new;
end;
$function$;

revoke all on function private.notify_couriers_new_mission() from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3. Véhicule du livreur
-- ---------------------------------------------------------------------------

alter table public.courier_applications
  add column if not exists plate_number text,
  add column if not exists vehicle_photo_path text;

alter table public.courier_applications drop constraint if exists courier_applications_plate_number_check;
alter table public.courier_applications
  add constraint courier_applications_plate_number_check
  check (plate_number is null or length(plate_number) between 4 and 20);

-- Véhicules qui demandent une plaque et une photo.
create or replace function private.courier_vehicle_needs_plate(p_vehicle_type text)
returns boolean
language sql
immutable
set search_path to ''
as $function$
  select upper(coalesce(p_vehicle_type, '')) in ('MOTO', 'TRICYCLE', 'VOITURE');
$function$;

revoke all on function private.courier_vehicle_needs_plate(text) from public, anon, authenticated;

-- Le livreur donne la plaque et la photo de son véhicule (photo privée, dossier kyc/<son id>/).
create or replace function public.courier_set_vehicle(p_plate_number text, p_vehicle_photo_path text)
returns void
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_user uuid := (select auth.uid());
  v_plate text := upper(regexp_replace(trim(coalesce(p_plate_number, '')), '\s+', ' ', 'g'));
  v_status text;
begin
  perform private.require_active_account();
  if v_user is null then raise exception 'not_authenticated' using errcode = '42501'; end if;
  select ca.status into v_status from public.courier_applications ca where ca.user_id = v_user for update;
  if v_status is null then raise exception 'application_not_found'; end if;
  if length(v_plate) < 4 or length(v_plate) > 20 then raise exception 'plate_invalid'; end if;
  if p_vehicle_photo_path is null or split_part(p_vehicle_photo_path, '/', 1) <> v_user::text
     or not exists (select 1 from storage.objects o where o.bucket_id = 'kyc' and o.name = p_vehicle_photo_path) then
    raise exception 'vehicle_photo_missing';
  end if;

  update public.courier_applications
     set plate_number = v_plate, vehicle_photo_path = p_vehicle_photo_path, updated_at = now()
   where user_id = v_user;

  if v_status = 'PENDING' then
    insert into public.notifications(user_id, type, title, body, data)
    select au.user_id, 'admin_courier_request', 'Demande livreur complétée',
           'Un livreur a ajouté la plaque et la photo de son véhicule.',
           jsonb_build_object('user_id', v_user)
    from public.admin_users au where au.active;
  end if;
end;
$function$;

revoke all on function public.courier_set_vehicle(text, text) from public, anon;
grant execute on function public.courier_set_vehicle(text, text) to authenticated, service_role;

create or replace function public.my_partner_status()
returns jsonb
language sql
stable
security definer
set search_path to 'pg_catalog', 'public'
as $function$
  select jsonb_build_object(
    'seller', (select jsonb_build_object('id', s.id, 'business_name', s.business_name,
                       'status', s.verification_status,
                       'shops', (select count(*) from public.shops sh where sh.seller_id = s.id))
               from public.sellers s where s.user_id = (select auth.uid())),
    'courier', (select jsonb_build_object('status', ca.status, 'zone', ca.zone,
                        'vehicle_type', ca.vehicle_type, 'note', ca.review_note,
                        'plate_number', ca.plate_number,
                        'has_vehicle_photo', ca.vehicle_photo_path is not null,
                        'vehicle_needed', private.courier_vehicle_needs_plate(ca.vehicle_type))
                from public.courier_applications ca where ca.user_id = (select auth.uid())),
    'roles', (select coalesce(jsonb_agg(ur.role), '[]'::jsonb) from public.user_roles ur
              where ur.user_id = (select auth.uid())));
$function$;

revoke all on function public.my_partner_status() from public, anon;
grant execute on function public.my_partner_status() to authenticated, service_role;

drop function if exists public.admin_pending_couriers();
create function public.admin_pending_couriers()
returns table(user_id uuid, display_name text, vehicle_type text, zone text, phone text, status text,
              created_at timestamptz, plate_number text, vehicle_photo_path text, vehicle_needed boolean)
language plpgsql
stable
security definer
set search_path to 'pg_catalog', 'public'
as $function$
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'not_authorized' using errcode = '42501'; end if;
  return query
    select ca.user_id, coalesce(pr.display_name, pr.first_name, 'Utilisateur'), ca.vehicle_type,
           ca.zone, ca.phone, ca.status, ca.created_at, ca.plate_number, ca.vehicle_photo_path,
           private.courier_vehicle_needs_plate(ca.vehicle_type)
    from public.courier_applications ca
    join public.profiles pr on pr.id = ca.user_id
    where ca.status = 'PENDING'
    order by ca.created_at
    limit 200;
end;
$function$;

revoke all on function public.admin_pending_couriers() from public, anon;
grant execute on function public.admin_pending_couriers() to authenticated, service_role;

create or replace function public.admin_review_courier(p_user_id uuid, p_approve boolean, p_reason text default null)
returns void
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'not_authorized' using errcode = '42501'; end if;
  perform private.require_recent_code();
  if not p_approve and (p_reason is null or length(trim(p_reason)) < 5) then
    raise exception 'reason_required';
  end if;

  -- Moto, tricycle ou voiture : la plaque et la photo du véhicule sont obligatoires.
  if p_approve and exists (select 1 from public.courier_applications ca
                           where ca.user_id = p_user_id
                             and private.courier_vehicle_needs_plate(ca.vehicle_type)
                             and (ca.plate_number is null or ca.vehicle_photo_path is null)) then
    raise exception 'vehicle_details_missing';
  end if;

  update public.courier_applications
     set status = case when p_approve then 'APPROVED' else 'REJECTED' end,
         review_note = nullif(trim(coalesce(p_reason, '')), ''),
         reviewed_by = (select auth.uid()), reviewed_at = now(), updated_at = now()
   where user_id = p_user_id;
  if not found then raise exception 'application_not_found'; end if;

  if p_approve and not exists (select 1 from public.kyc_submissions k where k.user_id = p_user_id and k.status in ('PENDING','APPROVED')) then
    raise exception 'kyc_missing';
  end if;
  update public.kyc_submissions set status = case when p_approve then 'APPROVED' else 'REJECTED' end,
         reject_reason = case when p_approve then null else p_reason end,
         reviewed_by = (select auth.uid()), reviewed_at = now()
   where user_id = p_user_id and status = 'PENDING';

  if p_approve then
    insert into public.user_roles(user_id, role) values (p_user_id, 'COURIER')
    on conflict (user_id, role) do nothing;
  end if;

  insert into public.notifications(user_id, type, title, body, data)
  values (p_user_id,
          case when p_approve then 'courier_approved' else 'courier_rejected' end,
          case when p_approve then 'Compte livreur validé' else 'Demande livreur refusée' end,
          case when p_approve then 'Ouvrez l’espace livreur pour voir les missions disponibles.'
               else 'Motif : ' || left(trim(p_reason), 200) end,
          '{}'::jsonb);
end;
$function$;

revoke all on function public.admin_review_courier(uuid, boolean, text) from public, anon;
grant execute on function public.admin_review_courier(uuid, boolean, text) to authenticated, service_role;
