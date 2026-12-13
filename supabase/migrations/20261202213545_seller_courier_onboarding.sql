-- Inscription des vendeurs et des livreurs, validation par l'admin.
-- Avant : aucune fonction ne créait de profil vendeur, aucune ne validait une boutique.
-- Or un produit n'est visible que si sa boutique est ACTIVE et VERIFIED : aucune vente
-- n'était possible. Aucun moyen non plus de devenir livreur.

-- ─── Vendeur ────────────────────────────────────────────────────────────────
create or replace function public.request_seller_account(
  p_business_name text, p_business_phone text)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := (select auth.uid());
  v_id uuid;
  v_name text := trim(coalesce(p_business_name, ''));
  v_phone text := regexp_replace(coalesce(p_business_phone, ''), '[^0-9+]', '', 'g');
begin
  perform private.require_active_account();
  if v_user is null then raise exception 'not_authenticated'; end if;
  if length(v_name) < 2 or length(v_name) > 120 then raise exception 'business_name_invalid'; end if;
  if length(v_phone) < 8 then raise exception 'business_phone_invalid'; end if;

  select id into v_id from public.sellers where user_id = v_user;
  if v_id is not null then
    update public.sellers
       set business_name = v_name, business_phone = v_phone,
           verification_status = case when verification_status = 'REJECTED'
                                      then 'PENDING'::public.verification_status
                                      else verification_status end,
           updated_at = now()
     where id = v_id;
  else
    insert into public.sellers(user_id, business_name, business_phone, verification_status)
    values (v_user, v_name, v_phone, 'PENDING')
    returning id into v_id;
  end if;

  -- Les administrateurs sont prévenus.
  insert into public.notifications(user_id, type, title, body, data)
  select au.user_id, 'admin_seller_request', 'Nouvelle demande vendeur',
         v_name || ' demande à vendre sur la plateforme.',
         jsonb_build_object('seller_id', v_id)
  from public.admin_users au where au.active;
  return v_id;
end;
$$;
revoke all on function public.request_seller_account(text, text) from public, anon;
grant execute on function public.request_seller_account(text, text) to authenticated;

-- Pièce justificative (RCCM, CNIB…) déjà envoyée dans le stockage « documents ».
create or replace function public.submit_seller_document(p_document_type text, p_storage_path text)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_seller uuid := private.owned_seller_id((select auth.uid()));
  v_id uuid;
begin
  perform private.require_active_account();
  if v_seller is null then raise exception 'seller_profile_required'; end if;
  if p_document_type not in ('CNIB','PASSEPORT','RCCM','IFU','AUTRE') then
    raise exception 'document_type_invalid';
  end if;
  -- Le fichier doit être dans le dossier du vendeur : sellers/<seller_id>/… (règle du stockage).
  if p_storage_path is null or split_part(p_storage_path, '/', 1) <> 'sellers'
     or split_part(p_storage_path, '/', 2) <> v_seller::text then
    raise exception 'document_path_invalid';
  end if;
  insert into public.seller_documents(seller_id, document_type, storage_path, verification_status)
  values (v_seller, p_document_type, p_storage_path, 'PENDING')
  returning id into v_id;
  return v_id;
end;
$$;
revoke all on function public.submit_seller_document(text, text) from public, anon;
grant execute on function public.submit_seller_document(text, text) to authenticated;

-- Admin : demandes vendeurs en attente.
create or replace function public.admin_pending_sellers()
returns table (seller_id uuid, user_id uuid, business_name text, business_phone text,
               verification_status text, created_at timestamptz,
               shops jsonb, documents jsonb)
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'not_authorized' using errcode = '42501'; end if;
  return query
    select s.id, s.user_id, s.business_name, s.business_phone, s.verification_status::text, s.created_at,
           coalesce((select jsonb_agg(jsonb_build_object('id', sh.id, 'name', sh.name,
                       'status', sh.status, 'address', sh.address, 'phone', sh.phone))
                     from public.shops sh where sh.seller_id = s.id), '[]'::jsonb),
           coalesce((select jsonb_agg(jsonb_build_object('id', d.id, 'type', d.document_type,
                       'path', d.storage_path, 'status', d.verification_status))
                     from public.seller_documents d where d.seller_id = s.id), '[]'::jsonb)
    from public.sellers s
    where s.verification_status in ('PENDING','UNVERIFIED')
       or exists (select 1 from public.shops sh where sh.seller_id = s.id and sh.status = 'PENDING_REVIEW')
    order by s.created_at
    limit 200;
end;
$$;
revoke all on function public.admin_pending_sellers() from public, anon;
grant execute on function public.admin_pending_sellers() to authenticated;

-- Admin : valider ou refuser un vendeur (et ses boutiques en attente).
create or replace function public.admin_review_seller(
  p_seller_id uuid, p_approve boolean, p_reason text default null)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid;
  v_name text;
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'not_authorized' using errcode = '42501'; end if;
  perform private.require_recent_code();
  if not p_approve and (p_reason is null or length(trim(p_reason)) < 5) then
    raise exception 'reason_required';
  end if;

  select user_id, business_name into v_user, v_name from public.sellers where id = p_seller_id for update;
  if v_user is null then raise exception 'seller_not_found'; end if;

  if p_approve then
    update public.sellers set verification_status = 'VERIFIED', updated_at = now() where id = p_seller_id;
    update public.shops set status = 'ACTIVE', verification_status = 'VERIFIED', updated_at = now()
     where seller_id = p_seller_id and status in ('DRAFT','PENDING_REVIEW');
    update public.seller_documents set verification_status = 'VERIFIED',
           reviewed_by = (select auth.uid()), reviewed_at = now()
     where seller_id = p_seller_id and verification_status = 'PENDING';
    insert into public.user_roles(user_id, role) values (v_user, 'SELLER')
    on conflict (user_id, role) do nothing;
  else
    update public.sellers set verification_status = 'REJECTED', updated_at = now() where id = p_seller_id;
    update public.shops set verification_status = 'REJECTED', updated_at = now()
     where seller_id = p_seller_id and status in ('DRAFT','PENDING_REVIEW');
    update public.seller_documents set verification_status = 'REJECTED',
           reviewed_by = (select auth.uid()), reviewed_at = now()
     where seller_id = p_seller_id and verification_status = 'PENDING';
  end if;

  insert into public.notifications(user_id, type, title, body, data)
  values (v_user,
          case when p_approve then 'seller_approved' else 'seller_rejected' end,
          case when p_approve then 'Compte vendeur validé' else 'Demande vendeur refusée' end,
          case when p_approve
               then 'Votre boutique est ouverte. Vos produits seront visibles après validation.'
               else 'Motif : ' || left(trim(p_reason), 200) || '. Vous pouvez corriger et renvoyer votre demande.' end,
          jsonb_build_object('seller_id', p_seller_id));
end;
$$;
revoke all on function public.admin_review_seller(uuid, boolean, text) from public, anon;
grant execute on function public.admin_review_seller(uuid, boolean, text) to authenticated;

-- ─── Livreur ────────────────────────────────────────────────────────────────
create table if not exists public.courier_applications (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  vehicle_type text not null check (vehicle_type in ('MOTO','VELO','TRICYCLE','VOITURE','A_PIED')),
  zone text not null,
  phone text not null,
  status text not null default 'PENDING' check (status in ('PENDING','APPROVED','REJECTED')),
  review_note text,
  reviewed_by uuid references auth.users(id),
  reviewed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists courier_applications_reviewed_by_idx on public.courier_applications(reviewed_by);
alter table public.courier_applications enable row level security;
drop policy if exists courier_applications_own_read on public.courier_applications;
create policy courier_applications_own_read on public.courier_applications
  for select to authenticated
  using (user_id = (select auth.uid()) or (select private.is_admin()));
revoke insert, update, delete on public.courier_applications from anon, authenticated;

create or replace function public.request_courier_account(p_vehicle_type text, p_zone text, p_phone text)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := (select auth.uid());
  v_phone text := regexp_replace(coalesce(p_phone, ''), '[^0-9+]', '', 'g');
begin
  perform private.require_active_account();
  if v_user is null then raise exception 'not_authenticated'; end if;
  if length(trim(coalesce(p_zone, ''))) < 2 then raise exception 'zone_required'; end if;
  if length(v_phone) < 8 then raise exception 'phone_invalid'; end if;

  insert into public.courier_applications(user_id, vehicle_type, zone, phone)
  values (v_user, upper(p_vehicle_type), trim(p_zone), v_phone)
  on conflict (user_id) do update
     set vehicle_type = excluded.vehicle_type, zone = excluded.zone, phone = excluded.phone,
         status = case when public.courier_applications.status = 'APPROVED' then 'APPROVED' else 'PENDING' end,
         updated_at = now();

  insert into public.notifications(user_id, type, title, body, data)
  select au.user_id, 'admin_courier_request', 'Nouvelle demande livreur',
         'Un utilisateur demande à devenir livreur (' || trim(p_zone) || ').',
         jsonb_build_object('user_id', v_user)
  from public.admin_users au where au.active;
end;
$$;
revoke all on function public.request_courier_account(text, text, text) from public, anon;
grant execute on function public.request_courier_account(text, text, text) to authenticated;

create or replace function public.admin_pending_couriers()
returns table (user_id uuid, display_name text, vehicle_type text, zone text, phone text,
               status text, created_at timestamptz)
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'not_authorized' using errcode = '42501'; end if;
  return query
    select ca.user_id, coalesce(pr.display_name, pr.first_name, 'Utilisateur'), ca.vehicle_type,
           ca.zone, ca.phone, ca.status, ca.created_at
    from public.courier_applications ca
    join public.profiles pr on pr.id = ca.user_id
    where ca.status = 'PENDING'
    order by ca.created_at
    limit 200;
end;
$$;
revoke all on function public.admin_pending_couriers() from public, anon;
grant execute on function public.admin_pending_couriers() to authenticated;

create or replace function public.admin_review_courier(p_user_id uuid, p_approve boolean, p_reason text default null)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'not_authorized' using errcode = '42501'; end if;
  perform private.require_recent_code();
  if not p_approve and (p_reason is null or length(trim(p_reason)) < 5) then
    raise exception 'reason_required';
  end if;

  update public.courier_applications
     set status = case when p_approve then 'APPROVED' else 'REJECTED' end,
         review_note = nullif(trim(coalesce(p_reason, '')), ''),
         reviewed_by = (select auth.uid()), reviewed_at = now(), updated_at = now()
   where user_id = p_user_id;
  if not found then raise exception 'application_not_found'; end if;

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
$$;
revoke all on function public.admin_review_courier(uuid, boolean, text) from public, anon;
grant execute on function public.admin_review_courier(uuid, boolean, text) to authenticated;

-- Statut de mes demandes (écran « Devenir vendeur / livreur »).
create or replace function public.my_partner_status()
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select jsonb_build_object(
    'seller', (select jsonb_build_object('id', s.id, 'business_name', s.business_name,
                       'status', s.verification_status,
                       'shops', (select count(*) from public.shops sh where sh.seller_id = s.id))
               from public.sellers s where s.user_id = (select auth.uid())),
    'courier', (select jsonb_build_object('status', ca.status, 'zone', ca.zone,
                        'vehicle_type', ca.vehicle_type, 'note', ca.review_note)
                from public.courier_applications ca where ca.user_id = (select auth.uid())),
    'roles', (select coalesce(jsonb_agg(ur.role), '[]'::jsonb) from public.user_roles ur
              where ur.user_id = (select auth.uid())));
$$;
revoke all on function public.my_partner_status() from public, anon;
grant execute on function public.my_partner_status() to authenticated;
