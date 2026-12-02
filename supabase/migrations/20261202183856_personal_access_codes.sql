-- =============================================================================
-- Code personnel des professionnels (fournisseurs, livreurs, restaurants…)
--
-- • Chaque compte professionnel a SON code à 6 chiffres (jamais partagé,
--   stocké uniquement haché avec bcrypt).
-- • Code demandé à chaque ouverture de l'App : la première saisie du jour
--   ouvre la journée de travail (pointage horodaté).
-- • Code redemandé pour les actions sensibles (retraits…) : validité 5 min,
--   contrôlée côté serveur.
-- • 5 erreurs = blocage temporaire, de plus en plus long (15 min → 24 h).
-- • Les administrateurs voient qui s'est connecté, quel jour, à quelle heure.
-- =============================================================================

create schema if not exists private;

create table if not exists private.personal_codes (
  user_id          uuid primary key references auth.users(id) on delete cascade,
  code_hash        text not null,
  failed_attempts  int  not null default 0 check (failed_attempts >= 0),
  locked_until     timestamptz,
  updated_at       timestamptz not null default now()
);

create table if not exists private.code_elevations (
  user_id     uuid primary key references auth.users(id) on delete cascade,
  expires_at  timestamptz not null
);

-- Journée de travail : une ligne par professionnel et par jour (heure de Ouagadougou)
create table if not exists public.work_sessions (
  id            uuid primary key default gen_random_uuid(),
  user_id       uuid not null references auth.users(id) on delete cascade,
  roles         text[] not null default '{}',
  work_date     date not null,
  started_at    timestamptz not null default now(),
  last_seen_at  timestamptz not null default now(),
  unlock_count  int not null default 1 check (unlock_count >= 1),
  unique (user_id, work_date)
);
create index if not exists idx_work_sessions_date on public.work_sessions(work_date desc, started_at desc);

-- Journal des saisies de code (append-only)
create table if not exists public.personal_code_events (
  id          bigint generated always as identity primary key,
  user_id     uuid not null references auth.users(id) on delete cascade,
  purpose     text not null check (purpose in ('UNLOCK','SENSITIVE','SET','RESET')),
  success     boolean not null,
  actor_id    uuid,
  reason      text,
  created_at  timestamptz not null default now()
);
create index if not exists idx_personal_code_events_user on public.personal_code_events(user_id, created_at desc);

alter table public.work_sessions        enable row level security;
alter table public.personal_code_events enable row level security;
alter table private.personal_codes      enable row level security;
alter table private.code_elevations     enable row level security;

revoke all on private.personal_codes, private.code_elevations from public, anon, authenticated;
revoke all on public.work_sessions, public.personal_code_events from public, anon, authenticated;
grant select on public.work_sessions, public.personal_code_events to authenticated;

drop policy if exists work_sessions_read on public.work_sessions;
create policy work_sessions_read on public.work_sessions for select to authenticated
  using (user_id = (select auth.uid()) or (select private.is_admin()));

drop policy if exists personal_code_events_read on public.personal_code_events;
create policy personal_code_events_read on public.personal_code_events for select to authenticated
  using (user_id = (select auth.uid()) or (select private.is_admin()));

create or replace function private.tg_code_events_append_only() returns trigger
language plpgsql set search_path = '' as $$
begin
  raise exception 'append_only_table';
end $$;
drop trigger if exists personal_code_events_immutable on public.personal_code_events;
create trigger personal_code_events_immutable before update or delete on public.personal_code_events
  for each row execute function private.tg_code_events_append_only();

-- ---------------------------------------------------------------------------
-- Aides
-- ---------------------------------------------------------------------------
-- Rôles professionnels du compte (tout sauf CUSTOMER), + ADMIN si administrateur actif
create or replace function private.professional_roles(p_user uuid)
returns text[] language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(distinct r), '{}')
  from (
    select ur.role::text as r from public.user_roles ur
     where ur.user_id = p_user and ur.role::text <> 'CUSTOMER'
    union all
    select 'ADMIN' from public.admin_users au where au.user_id = p_user and au.active = true
  ) x
$$;

create or replace function private.is_weak_code(p_code text)
returns boolean language sql immutable set search_path = '' as $$
  select p_code ~ '^(\d)\1{5}$'                         -- 000000, 111111…
      or p_code in ('012345','123456','234567','345678','456789',
                    '987654','876543','765432','654321','543210',
                    '121212','112233','123123','101010','696969')
$$;

-- Lève une erreur si aucun code n'a été saisi dans les 5 dernières minutes
create or replace function private.require_recent_code()
returns void language plpgsql stable security definer set search_path = '' as $$
begin
  if not exists (select 1 from private.code_elevations e
                  where e.user_id = auth.uid() and e.expires_at > now()) then
    raise exception 'personal_code_required'
      using hint = 'Saisissez votre code personnel pour confirmer cette action.';
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- RPC du compte
-- ---------------------------------------------------------------------------
create or replace function public.personal_code_status()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_user  uuid := auth.uid();
  v_roles text[];
  v_code  private.personal_codes%rowtype;
begin
  if v_user is null then raise exception 'not_authenticated'; end if;
  v_roles := private.professional_roles(v_user);
  select * into v_code from private.personal_codes where user_id = v_user;
  return jsonb_build_object(
    'required', cardinality(v_roles) > 0,
    'roles', to_jsonb(v_roles),
    'has_code', v_code.user_id is not null,
    'locked_until', case when v_code.locked_until > now() then v_code.locked_until end
  );
end $$;

-- Créer ou changer son code.
-- Changement : l'ancien code est exigé, sauf juste après une reconnexion
-- (jeton de moins de 10 min) — c'est le parcours « code oublié ».
create or replace function public.set_personal_code(p_new_code text, p_current_code text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_user  uuid := auth.uid();
  v_code  private.personal_codes%rowtype;
  v_iat   bigint := nullif(auth.jwt() ->> 'iat', '')::bigint;
  v_fresh boolean;
begin
  if v_user is null then raise exception 'not_authenticated'; end if;
  if cardinality(private.professional_roles(v_user)) = 0 then
    raise exception 'personal_code_not_applicable';
  end if;
  if p_new_code is null or p_new_code !~ '^\d{6}$' then
    raise exception 'personal_code_format' using hint = 'Le code doit contenir exactement 6 chiffres.';
  end if;
  if private.is_weak_code(p_new_code) then
    raise exception 'personal_code_too_simple' using hint = 'Évitez 000000, 123456 ou les suites.';
  end if;

  select * into v_code from private.personal_codes where user_id = v_user for update;
  if found then
    if v_code.locked_until > now() then raise exception 'personal_code_locked'; end if;
    v_fresh := v_iat is not null and v_iat > extract(epoch from now())::bigint - 600;
    if p_current_code is not null then
      if extensions.crypt(p_current_code, v_code.code_hash) <> v_code.code_hash then
        insert into public.personal_code_events(user_id, purpose, success) values (v_user, 'SET', false);
        raise exception 'personal_code_invalid';
      end if;
    elsif not v_fresh then
      raise exception 'personal_code_current_required'
        using hint = 'Saisissez votre code actuel, ou reconnectez-vous pour le réinitialiser.';
    end if;
    if extensions.crypt(p_new_code, v_code.code_hash) = v_code.code_hash then
      raise exception 'personal_code_unchanged';
    end if;
  end if;

  insert into private.personal_codes(user_id, code_hash)
  values (v_user, extensions.crypt(p_new_code, extensions.gen_salt('bf', 10)))
  on conflict (user_id) do update
    set code_hash = excluded.code_hash, failed_attempts = 0, locked_until = null, updated_at = now();
  insert into public.personal_code_events(user_id, purpose, success) values (v_user, 'SET', true);
  return jsonb_build_object('ok', true);
end $$;

-- Vérifier le code. p_purpose = 'UNLOCK' (ouverture de l'App / journée)
-- ou 'SENSITIVE' (confirmation d'une action sensible, valable 5 min).
create or replace function public.verify_personal_code(p_code text, p_purpose text default 'UNLOCK')
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_user   uuid := auth.uid();
  v_code   private.personal_codes%rowtype;
  v_roles  text[];
  v_today  date := (now() at time zone 'Africa/Ouagadougou')::date;
  v_lock   interval;
  v_sess   public.work_sessions%rowtype;
begin
  if v_user is null then raise exception 'not_authenticated'; end if;
  if p_purpose not in ('UNLOCK','SENSITIVE') then raise exception 'invalid_purpose'; end if;

  select * into v_code from private.personal_codes where user_id = v_user for update;
  if not found then raise exception 'personal_code_not_set'; end if;
  if v_code.locked_until > now() then
    return jsonb_build_object('ok', false, 'locked_until', v_code.locked_until, 'remaining_attempts', 0);
  end if;

  if p_code is null or p_code !~ '^\d{6}$'
     or extensions.crypt(p_code, v_code.code_hash) <> v_code.code_hash then
    v_code.failed_attempts := v_code.failed_attempts + 1;
    if v_code.failed_attempts % 5 = 0 then
      -- 15 min, puis 30, 60… plafonné à 24 h
      v_lock := least(interval '24 hours',
                      interval '15 minutes' * power(2, v_code.failed_attempts / 5 - 1));
      v_code.locked_until := now() + v_lock;
    end if;
    update private.personal_codes
       set failed_attempts = v_code.failed_attempts, locked_until = v_code.locked_until
     where user_id = v_user;
    insert into public.personal_code_events(user_id, purpose, success) values (v_user, p_purpose, false);
    return jsonb_build_object(
      'ok', false,
      'locked_until', case when v_code.locked_until > now() then v_code.locked_until end,
      'remaining_attempts', 5 - (v_code.failed_attempts % 5));
  end if;

  update private.personal_codes set failed_attempts = 0, locked_until = null where user_id = v_user;
  insert into public.personal_code_events(user_id, purpose, success) values (v_user, p_purpose, true);

  if p_purpose = 'SENSITIVE' then
    insert into private.code_elevations(user_id, expires_at) values (v_user, now() + interval '5 minutes')
    on conflict (user_id) do update set expires_at = excluded.expires_at;
    return jsonb_build_object('ok', true, 'valid_until', now() + interval '5 minutes');
  end if;

  -- UNLOCK : ouvre (ou prolonge) la journée de travail
  v_roles := private.professional_roles(v_user);
  insert into public.work_sessions(user_id, roles, work_date)
  values (v_user, v_roles, v_today)
  on conflict (user_id, work_date) do update
    set last_seen_at = now(), unlock_count = public.work_sessions.unlock_count + 1,
        roles = excluded.roles
  returning * into v_sess;
  return jsonb_build_object('ok', true, 'day_started_at', v_sess.started_at,
                            'first_unlock_today', v_sess.unlock_count = 1);
end $$;

-- ---------------------------------------------------------------------------
-- Administration
-- ---------------------------------------------------------------------------
create or replace function public.admin_work_sessions(p_from date, p_to date)
returns table (
  user_id uuid, display_name text, roles text[], work_date date,
  started_at timestamptz, last_seen_at timestamptz, unlock_count int, failed_today int
)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_admin() then raise exception 'forbidden'; end if;
  if p_to < p_from or p_to - p_from > 92 then raise exception 'invalid_period'; end if;
  return query
    select s.user_id,
           coalesce(nullif(btrim(coalesce(p.first_name,'') || ' ' || coalesce(p.last_name,'')), ''),
                    p.display_name, 'Compte ' || left(s.user_id::text, 8)),
           s.roles, s.work_date, s.started_at, s.last_seen_at, s.unlock_count,
           (select count(*)::int from public.personal_code_events e
             where e.user_id = s.user_id and not e.success
               and (e.created_at at time zone 'Africa/Ouagadougou')::date = s.work_date)
      from public.work_sessions s
      left join public.profiles p on p.id = s.user_id
     where s.work_date between p_from and p_to
     order by s.work_date desc, s.started_at desc
     limit 2000;
end $$;

-- Réinitialisation par un administrateur (le professionnel créera un nouveau code)
create or replace function public.admin_reset_personal_code(p_user uuid, p_reason text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_admin() then raise exception 'forbidden'; end if;
  if p_reason is null or length(btrim(p_reason)) < 5 then raise exception 'reason_required'; end if;
  delete from private.personal_codes where user_id = p_user;
  delete from private.code_elevations where user_id = p_user;
  insert into public.personal_code_events(user_id, purpose, success, actor_id, reason)
  values (p_user, 'RESET', true, auth.uid(), p_reason);
end $$;

-- ---------------------------------------------------------------------------
-- Actions sensibles protégées côté serveur : demande de retrait vendeur
-- ---------------------------------------------------------------------------
create or replace function private.tg_payout_requires_code() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  -- Demande faite par un utilisateur (pas par un traitement serveur ni un admin)
  if auth.uid() is not null and not private.is_admin() then
    perform private.require_recent_code();
  end if;
  return new;
end $$;

drop trigger if exists seller_payouts_require_code on public.seller_payouts;
create trigger seller_payouts_require_code before insert on public.seller_payouts
  for each row execute function private.tg_payout_requires_code();

-- Droits d'exécution
revoke all on function public.personal_code_status() from public, anon;
revoke all on function public.set_personal_code(text, text) from public, anon;
revoke all on function public.verify_personal_code(text, text) from public, anon;
revoke all on function public.admin_work_sessions(date, date) from public, anon;
revoke all on function public.admin_reset_personal_code(uuid, text) from public, anon;
revoke all on function private.professional_roles(uuid), private.is_weak_code(text),
                       private.require_recent_code() from public, anon, authenticated;
grant execute on function public.personal_code_status(),
                          public.set_personal_code(text, text),
                          public.verify_personal_code(text, text),
                          public.admin_work_sessions(date, date),
                          public.admin_reset_personal_code(uuid, text)
  to authenticated;
