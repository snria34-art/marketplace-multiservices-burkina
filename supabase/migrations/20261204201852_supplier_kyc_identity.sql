-- Vérification d'identité des fournisseurs (et livreurs) :
-- pièce d'identité recto + verso et photo du visage prises avec l'appareil
-- photo du téléphone, stockées en privé. L'administration voit les photos et
-- les coordonnées avant de valider. La plateforme valide les FOURNISSEURS ;
-- chaque fournisseur ajoute lui-même ses vendeurs (équipe de boutique).

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('kyc', 'kyc', false, 6291456, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do update set public = false, file_size_limit = 6291456,
  allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp'];

-- Chacun dépose et relit seulement ses propres photos : kyc/<user_id>/…
drop policy if exists kyc_own_insert on storage.objects;
create policy kyc_own_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'kyc' and (storage.foldername(name))[1] = (select auth.uid())::text);
drop policy if exists kyc_own_read on storage.objects;
create policy kyc_own_read on storage.objects for select to authenticated
  using (bucket_id = 'kyc' and (storage.foldername(name))[1] = (select auth.uid())::text);
-- L'administration lit toutes les pièces (pour les vérifier).
drop policy if exists kyc_admin_read on storage.objects;
create policy kyc_admin_read on storage.objects for select to authenticated
  using (bucket_id = 'kyc' and coalesce(private.is_admin(), false));

create table if not exists public.kyc_submissions (
  user_id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null check (length(full_name) between 3 and 120),
  id_type text not null check (id_type in ('CNIB', 'PASSEPORT', 'CARTE_CONSULAIRE', 'PERMIS')),
  id_number text not null check (length(id_number) between 4 and 40),
  city text check (city is null or length(city) <= 80),
  id_front_path text not null,
  id_back_path text not null,
  selfie_path text not null,
  status text not null default 'PENDING' check (status in ('PENDING', 'APPROVED', 'REJECTED')),
  reject_reason text,
  submitted_at timestamptz not null default now(),
  reviewed_at timestamptz,
  reviewed_by uuid references auth.users(id)
);
create index if not exists kyc_submissions_reviewed_by_idx on public.kyc_submissions(reviewed_by);
create index if not exists kyc_submissions_status_idx on public.kyc_submissions(status);
alter table public.kyc_submissions enable row level security;
drop policy if exists kyc_submissions_own_read on public.kyc_submissions;
create policy kyc_submissions_own_read on public.kyc_submissions for select to authenticated
  using (user_id = (select auth.uid()));
revoke insert, update, delete on public.kyc_submissions from anon, authenticated;

create or replace function public.submit_kyc(
  p_full_name text, p_id_type text, p_id_number text, p_city text,
  p_id_front_path text, p_id_back_path text, p_selfie_path text)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := (select auth.uid());
  v_path text;
begin
  perform private.require_active_account();
  if length(trim(coalesce(p_full_name, ''))) < 3 then raise exception 'kyc_name_required'; end if;
  if length(trim(coalesce(p_id_number, ''))) < 4 then raise exception 'kyc_number_required'; end if;
  if p_id_type not in ('CNIB', 'PASSEPORT', 'CARTE_CONSULAIRE', 'PERMIS') then raise exception 'kyc_type_invalid'; end if;
  foreach v_path in array array[p_id_front_path, p_id_back_path, p_selfie_path] loop
    if v_path is null or split_part(v_path, '/', 1) <> v_user::text
       or not exists (select 1 from storage.objects o where o.bucket_id = 'kyc' and o.name = v_path) then
      raise exception 'kyc_photo_missing';
    end if;
  end loop;
  if exists (select 1 from public.kyc_submissions where user_id = v_user and status = 'APPROVED') then
    raise exception 'kyc_already_approved';
  end if;

  insert into public.kyc_submissions(user_id, full_name, id_type, id_number, city,
                                     id_front_path, id_back_path, selfie_path, status, submitted_at)
  values (v_user, trim(p_full_name), p_id_type, upper(trim(p_id_number)), nullif(trim(coalesce(p_city, '')), ''),
          p_id_front_path, p_id_back_path, p_selfie_path, 'PENDING', now())
  on conflict (user_id) do update
    set full_name = excluded.full_name, id_type = excluded.id_type, id_number = excluded.id_number,
        city = excluded.city, id_front_path = excluded.id_front_path, id_back_path = excluded.id_back_path,
        selfie_path = excluded.selfie_path, status = 'PENDING', reject_reason = null,
        submitted_at = now(), reviewed_at = null, reviewed_by = null;

  insert into public.notifications(user_id, type, title, body, data)
  select au.user_id, 'admin_kyc_submitted', 'Pièce d''identité à vérifier',
         trim(p_full_name) || ' a envoyé sa pièce d''identité et sa photo.',
         jsonb_build_object('user_id', v_user)
  from public.admin_users au where au.active;
end;
$$;
revoke all on function public.submit_kyc(text, text, text, text, text, text, text) from public, anon;
grant execute on function public.submit_kyc(text, text, text, text, text, text, text) to authenticated;

create or replace function public.my_kyc()
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select jsonb_build_object('status', k.status, 'reason', k.reject_reason, 'full_name', k.full_name,
                            'id_type', k.id_type, 'submitted_at', k.submitted_at)
  from public.kyc_submissions k where k.user_id = (select auth.uid());
$$;
revoke all on function public.my_kyc() from public, anon;
grant execute on function public.my_kyc() to authenticated;

-- Fiche complète pour l'administration : coordonnées + pièces.
create or replace function public.admin_partner_identity(p_user_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  if not coalesce(private.is_admin(), false) then raise exception 'admin_required' using errcode = '42501'; end if;
  return jsonb_build_object(
    'email', (select u.email from auth.users u where u.id = p_user_id),
    'phone', (select coalesce(nullif(u.phone, ''), p.phone) from auth.users u
              left join public.profiles p on p.id = u.id where u.id = p_user_id),
    'display_name', (select p.display_name from public.profiles p where p.id = p_user_id),
    'joined_at', (select u.created_at from auth.users u where u.id = p_user_id),
    'kyc', (select jsonb_build_object('status', k.status, 'full_name', k.full_name, 'id_type', k.id_type,
                                      'id_number', k.id_number, 'city', k.city, 'reason', k.reject_reason,
                                      'front', k.id_front_path, 'back', k.id_back_path, 'selfie', k.selfie_path,
                                      'submitted_at', k.submitted_at)
            from public.kyc_submissions k where k.user_id = p_user_id));
end;
$$;
revoke all on function public.admin_partner_identity(uuid) from public, anon;
grant execute on function public.admin_partner_identity(uuid) to authenticated;

-- Valider un fournisseur ou un livreur exige sa pièce d'identité ; la décision
-- s'applique aussi à la pièce.
do $$
declare v_def text; v_new text;
begin
  v_def := pg_get_functiondef('public.admin_review_seller(uuid,boolean,text)'::regprocedure);
  if position('kyc_missing' in v_def) = 0 then
    v_new := regexp_replace(v_def, E'\n  if p_approve then\n',
      E'\n  if p_approve and not exists (select 1 from public.kyc_submissions k where k.user_id = v_user and k.status in (''PENDING'',''APPROVED'')) then\n    raise exception ''kyc_missing'';\n  end if;\n  update public.kyc_submissions set status = case when p_approve then ''APPROVED'' else ''REJECTED'' end,\n         reject_reason = case when p_approve then null else p_reason end,\n         reviewed_by = (select auth.uid()), reviewed_at = now()\n   where user_id = v_user and status = ''PENDING'';\n\n  if p_approve then\n');
    if v_new = v_def then raise exception 'patch admin_review_seller: motif introuvable'; end if;
    execute v_new;
  end if;
  v_def := pg_get_functiondef('public.admin_review_courier(uuid,boolean,text)'::regprocedure);
  if position('kyc_missing' in v_def) = 0 then
    v_new := regexp_replace(v_def, E'\n  if p_approve then\n',
      E'\n  if p_approve and not exists (select 1 from public.kyc_submissions k where k.user_id = p_user_id and k.status in (''PENDING'',''APPROVED'')) then\n    raise exception ''kyc_missing'';\n  end if;\n  update public.kyc_submissions set status = case when p_approve then ''APPROVED'' else ''REJECTED'' end,\n         reject_reason = case when p_approve then null else p_reason end,\n         reviewed_by = (select auth.uid()), reviewed_at = now()\n   where user_id = p_user_id and status = ''PENDING'';\n\n  if p_approve then\n');
    if v_new = v_def then raise exception 'patch admin_review_courier: motif introuvable'; end if;
    execute v_new;
  end if;
end;
$$;
