-- =============================================================================
-- Agents des fournisseurs + fin de journée (« descente ») + actions sensibles
--
-- • Un fournisseur ajoute ses agents (gérant, vendeur, caissier, préparateur,
--   livreur) par numéro de téléphone ; l'agent accepte l'invitation.
-- • Chaque agent a son propre code personnel (même mécanisme que les
--   fournisseurs) et sa journée est pointée.
-- • Le fournisseur décide si l'App de ses agents se ferme automatiquement à
--   l'heure de descente (et s'il s'applique la règle à lui-même).
-- • Code exigé côté serveur : ajout/retrait d'agent, réglage de la descente,
--   validation de remboursement par l'administration, changement de prix.
-- Dépend de 20261202180000_personal_access_codes.sql
-- =============================================================================

-- ---------------------------------------------------------------------------
-- Règle de descente, par fournisseur
-- ---------------------------------------------------------------------------
create table if not exists public.seller_work_policies (
  seller_id          uuid primary key references public.sellers(id) on delete cascade,
  auto_close         boolean not null default false,
  close_time         time not null default '18:00',
  applies_to_owner   boolean not null default false,
  updated_at         timestamptz not null default now(),
  updated_by         uuid
);
alter table public.seller_work_policies enable row level security;
revoke all on public.seller_work_policies from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Agents des fournisseurs
-- ---------------------------------------------------------------------------
create table if not exists public.seller_staff (
  id           uuid primary key default gen_random_uuid(),
  seller_id    uuid not null references public.sellers(id) on delete cascade,
  user_id      uuid not null references auth.users(id) on delete cascade,
  role_code    text not null check (role_code in ('MANAGER','VENDEUR','CAISSIER','PREPARATEUR','LIVREUR')),
  status       text not null default 'INVITED' check (status in ('INVITED','ACTIVE','DECLINED','REVOKED')),
  invited_by   uuid not null,
  created_at   timestamptz not null default now(),
  accepted_at  timestamptz,
  revoked_at   timestamptz
);
-- Un agent n'est rattaché qu'à un seul fournisseur à la fois
create unique index if not exists ux_seller_staff_one_employer
  on public.seller_staff(user_id) where status in ('INVITED','ACTIVE');
create index if not exists idx_seller_staff_seller on public.seller_staff(seller_id, status);
alter table public.seller_staff enable row level security;
revoke all on public.seller_staff from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Journées : fin de journée
-- ---------------------------------------------------------------------------
alter table public.work_sessions add column if not exists seller_id  uuid references public.sellers(id) on delete set null;
alter table public.work_sessions add column if not exists ended_at   timestamptz;
alter table public.work_sessions add column if not exists end_reason text
  check (end_reason in ('MANUAL','AUTO_CLOSE'));

-- ---------------------------------------------------------------------------
-- Aides
-- ---------------------------------------------------------------------------
create or replace function private.owned_seller_id(p_user uuid)
returns uuid language sql stable security definer set search_path = '' as $$
  select s.id from public.sellers s where s.user_id = p_user limit 1
$$;

create or replace function private.employer_seller_id(p_user uuid)
returns uuid language sql stable security definer set search_path = '' as $$
  select st.seller_id from public.seller_staff st
   where st.user_id = p_user and st.status = 'ACTIVE' limit 1
$$;

-- Le fournisseur voit les journées de ses agents
drop policy if exists work_sessions_read on public.work_sessions;
create policy work_sessions_read on public.work_sessions for select to authenticated
  using (
    user_id = (select auth.uid())
    or (select private.is_admin())
    or seller_id = (select private.owned_seller_id((select auth.uid())))
  );

-- Les agents actifs sont des professionnels : ils ont donc un code.
create or replace function private.professional_roles(p_user uuid)
returns text[] language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(distinct r), '{}')
  from (
    select ur.role::text as r from public.user_roles ur
     where ur.user_id = p_user and ur.role::text <> 'CUSTOMER'
    union all
    select 'ADMIN' from public.admin_users au where au.user_id = p_user and au.active = true
    union all
    select 'AGENT_' || st.role_code from public.seller_staff st
     where st.user_id = p_user and st.status = 'ACTIVE'
  ) x
$$;

-- Heure de descente qui s'applique à cette personne aujourd'hui (null = aucune)
create or replace function private.closing_time_for(p_user uuid)
returns timestamptz language plpgsql stable security definer set search_path = '' as $$
declare
  v_seller uuid;
  v_owner  boolean := false;
  v_policy public.seller_work_policies%rowtype;
  v_today  date := (now() at time zone 'Africa/Ouagadougou')::date;
begin
  v_seller := private.employer_seller_id(p_user);
  if v_seller is null then
    v_seller := private.owned_seller_id(p_user);
    v_owner := v_seller is not null;
  end if;
  if v_seller is null then return null; end if;
  select * into v_policy from public.seller_work_policies where seller_id = v_seller;
  if not found or not v_policy.auto_close then return null; end if;
  if v_owner and not v_policy.applies_to_owner then return null; end if;
  return (v_today + v_policy.close_time) at time zone 'Africa/Ouagadougou';
end $$;

-- ---------------------------------------------------------------------------
-- Statut et vérification du code (remplacent la version précédente)
-- ---------------------------------------------------------------------------
create or replace function public.personal_code_status()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_user  uuid := auth.uid();
  v_roles text[];
  v_code  private.personal_codes%rowtype;
  v_close timestamptz;
begin
  if v_user is null then raise exception 'not_authenticated'; end if;
  v_roles := private.professional_roles(v_user);
  select * into v_code from private.personal_codes where user_id = v_user;
  v_close := private.closing_time_for(v_user);
  return jsonb_build_object(
    'required', cardinality(v_roles) > 0,
    'roles', to_jsonb(v_roles),
    'has_code', v_code.user_id is not null,
    'locked_until', case when v_code.locked_until > now() then v_code.locked_until end,
    'closes_at', v_close,
    'day_closed', v_close is not null and now() >= v_close
  );
end $$;

create or replace function public.verify_personal_code(p_code text, p_purpose text default 'UNLOCK')
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_user   uuid := auth.uid();
  v_code   private.personal_codes%rowtype;
  v_today  date := (now() at time zone 'Africa/Ouagadougou')::date;
  v_lock   interval;
  v_sess   public.work_sessions%rowtype;
  v_close  timestamptz;
  v_seller uuid;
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

  -- Heure de descente passée : journée fermée, App refermée jusqu'à demain
  v_close := private.closing_time_for(v_user);
  if v_close is not null and now() >= v_close then
    update public.work_sessions
       set ended_at = v_close, end_reason = 'AUTO_CLOSE'
     where user_id = v_user and work_date = v_today and ended_at is null;
    return jsonb_build_object('ok', false, 'day_closed', true, 'closed_at', v_close);
  end if;

  if p_purpose = 'SENSITIVE' then
    insert into private.code_elevations(user_id, expires_at) values (v_user, now() + interval '5 minutes')
    on conflict (user_id) do update set expires_at = excluded.expires_at;
    return jsonb_build_object('ok', true, 'valid_until', now() + interval '5 minutes');
  end if;

  v_seller := coalesce(private.employer_seller_id(v_user), private.owned_seller_id(v_user));
  insert into public.work_sessions(user_id, roles, work_date, seller_id)
  values (v_user, private.professional_roles(v_user), v_today, v_seller)
  on conflict (user_id, work_date) do update
    set last_seen_at = now(), unlock_count = public.work_sessions.unlock_count + 1,
        roles = excluded.roles, seller_id = excluded.seller_id,
        ended_at = null, end_reason = null
  returning * into v_sess;
  return jsonb_build_object('ok', true, 'day_started_at', v_sess.started_at,
                            'first_unlock_today', v_sess.unlock_count = 1,
                            'closes_at', v_close);
end $$;

-- Fin de journée manuelle (« je descends »)
create or replace function public.end_my_work_day()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_today date := (now() at time zone 'Africa/Ouagadougou')::date;
begin
  if auth.uid() is null then raise exception 'not_authenticated'; end if;
  update public.work_sessions set ended_at = now(), end_reason = 'MANUAL', last_seen_at = now()
   where user_id = auth.uid() and work_date = v_today and ended_at is null;
  delete from private.code_elevations where user_id = auth.uid();
  return jsonb_build_object('ok', true, 'ended_at', now());
end $$;

-- Clôture automatique de toutes les journées dont l'heure de descente est passée
-- (à planifier avec pg_cron, par exemple toutes les 5 minutes)
create or replace function private.auto_close_work_days()
returns int language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  with closing as (
    select ws.id, private.closing_time_for(ws.user_id) as close_at
      from public.work_sessions ws
     where ws.ended_at is null
       and ws.work_date = (now() at time zone 'Africa/Ouagadougou')::date
  )
  update public.work_sessions ws
     set ended_at = c.close_at, end_reason = 'AUTO_CLOSE'
    from closing c
   where ws.id = c.id and c.close_at is not null and now() >= c.close_at;
  get diagnostics n = row_count;
  return n;
end $$;

-- ---------------------------------------------------------------------------
-- Réglage de la descente par le fournisseur
-- ---------------------------------------------------------------------------
create or replace function public.get_my_work_policy()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_seller uuid := private.owned_seller_id(auth.uid()); v_p public.seller_work_policies%rowtype;
begin
  if v_seller is null then raise exception 'seller_required'; end if;
  select * into v_p from public.seller_work_policies where seller_id = v_seller;
  return jsonb_build_object(
    'auto_close', coalesce(v_p.auto_close, false),
    'close_time', to_char(coalesce(v_p.close_time, '18:00'::time), 'HH24:MI'),
    'applies_to_owner', coalesce(v_p.applies_to_owner, false));
end $$;

create or replace function public.set_my_work_policy(p_auto_close boolean, p_close_time text, p_applies_to_owner boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_seller uuid := private.owned_seller_id(auth.uid());
begin
  if v_seller is null then raise exception 'seller_required'; end if;
  perform private.require_recent_code();
  if p_close_time !~ '^([01]\d|2[0-3]):[0-5]\d$' then raise exception 'invalid_close_time'; end if;
  insert into public.seller_work_policies(seller_id, auto_close, close_time, applies_to_owner, updated_by)
  values (v_seller, coalesce(p_auto_close, false), p_close_time::time, coalesce(p_applies_to_owner, false), auth.uid())
  on conflict (seller_id) do update
    set auto_close = excluded.auto_close, close_time = excluded.close_time,
        applies_to_owner = excluded.applies_to_owner, updated_at = now(), updated_by = auth.uid();
  return public.get_my_work_policy();
end $$;

-- ---------------------------------------------------------------------------
-- Gestion des agents
-- ---------------------------------------------------------------------------
create or replace function public.invite_seller_staff(p_phone text, p_role text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_owner  uuid := auth.uid();
  v_seller uuid := private.owned_seller_id(auth.uid());
  v_digits text := regexp_replace(coalesce(p_phone, ''), '\D', '', 'g');
  v_target uuid;
  v_id     uuid;
begin
  if v_seller is null then raise exception 'seller_required'; end if;
  perform private.require_recent_code();
  if p_role not in ('MANAGER','VENDEUR','CAISSIER','PREPARATEUR','LIVREUR') then raise exception 'invalid_role'; end if;
  if length(v_digits) < 8 then raise exception 'invalid_phone'; end if;

  -- Correspondance sur les 8 derniers chiffres (numéros burkinabè, avec ou sans +226)
  if (select count(*) from public.profiles p
       where right(regexp_replace(coalesce(p.phone, ''), '\D', '', 'g'), 8) = right(v_digits, 8)
         and p.status = 'ACTIVE') > 1 then
    raise exception 'phone_ambiguous' using hint = 'Plusieurs comptes ont ce numéro : contactez le support.';
  end if;
  select p.id into v_target from public.profiles p
   where right(regexp_replace(coalesce(p.phone, ''), '\D', '', 'g'), 8) = right(v_digits, 8)
     and p.status = 'ACTIVE';
  if v_target is null then raise exception 'staff_account_not_found'
    using hint = 'La personne doit d’abord créer son compte avec ce numéro.'; end if;
  if v_target = v_owner then raise exception 'cannot_invite_self'; end if;
  if exists (select 1 from public.seller_staff where user_id = v_target and status in ('INVITED','ACTIVE')) then
    raise exception 'staff_already_attached';
  end if;

  insert into public.seller_staff(seller_id, user_id, role_code, invited_by)
  values (v_seller, v_target, p_role, v_owner) returning id into v_id;
  return v_id;
end $$;

create or replace function public.my_staff_invitation()
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', st.id, 'role', st.role_code,
                            'seller_name', coalesce(s.business_name, 'Fournisseur'))
    from public.seller_staff st join public.sellers s on s.id = st.seller_id
   where st.user_id = auth.uid() and st.status = 'INVITED'
   limit 1
$$;

create or replace function public.answer_staff_invitation(p_id uuid, p_accept boolean)
returns text language plpgsql security definer set search_path = '' as $$
begin
  update public.seller_staff
     set status = case when p_accept then 'ACTIVE' else 'DECLINED' end,
         accepted_at = case when p_accept then now() end
   where id = p_id and user_id = auth.uid() and status = 'INVITED';
  if not found then raise exception 'invitation_not_found'; end if;
  return case when p_accept then 'ACTIVE' else 'DECLINED' end;
end $$;

create or replace function public.revoke_seller_staff(p_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform private.require_recent_code();
  update public.seller_staff set status = 'REVOKED', revoked_at = now()
   where id = p_id and seller_id = private.owned_seller_id(auth.uid()) and status in ('INVITED','ACTIVE');
  if not found then raise exception 'not_found'; end if;
end $$;

-- Liste des agents + leur journée d'aujourd'hui
create or replace function public.my_seller_staff()
returns table (id uuid, display_name text, phone_hint text, role_code text, status text,
               today_started_at timestamptz, today_ended_at timestamptz, today_end_reason text)
language plpgsql stable security definer set search_path = '' as $$
declare v_seller uuid := private.owned_seller_id(auth.uid());
begin
  if v_seller is null then raise exception 'seller_required'; end if;
  return query
    select st.id,
           coalesce(nullif(btrim(coalesce(p.first_name,'') || ' ' || coalesce(p.last_name,'')), ''), p.display_name, 'Agent'),
           '•• ' || right(regexp_replace(coalesce(p.phone,''), '\D', '', 'g'), 2),
           st.role_code, st.status, ws.started_at, ws.ended_at, ws.end_reason
      from public.seller_staff st
      left join public.profiles p on p.id = st.user_id
      left join public.work_sessions ws
        on ws.user_id = st.user_id and ws.work_date = (now() at time zone 'Africa/Ouagadougou')::date
     where st.seller_id = v_seller and st.status in ('INVITED','ACTIVE')
     order by st.status, st.created_at;
end $$;

-- ---------------------------------------------------------------------------
-- Admin : journées avec fin de journée (signature modifiée)
-- ---------------------------------------------------------------------------
drop function if exists public.admin_work_sessions(date, date);
create function public.admin_work_sessions(p_from date, p_to date)
returns table (
  user_id uuid, display_name text, roles text[], work_date date,
  started_at timestamptz, last_seen_at timestamptz, unlock_count int, failed_today int,
  ended_at timestamptz, end_reason text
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
               and (e.created_at at time zone 'Africa/Ouagadougou')::date = s.work_date),
           s.ended_at, s.end_reason
      from public.work_sessions s
      left join public.profiles p on p.id = s.user_id
     where s.work_date between p_from and p_to
     order by s.work_date desc, s.started_at desc
     limit 2000;
end $$;

-- ---------------------------------------------------------------------------
-- Actions sensibles protégées côté serveur
-- ---------------------------------------------------------------------------
-- Validation / finalisation d'un remboursement par l'administration
create or replace function private.tg_refund_decision_requires_code() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is not null and private.is_admin()
     and new.status is distinct from old.status then
    perform private.require_recent_code();
  end if;
  return new;
end $$;
drop trigger if exists refunds_decision_requires_code on public.refunds;
create trigger refunds_decision_requires_code before update on public.refunds
  for each row execute function private.tg_refund_decision_requires_code();

-- Changement de prix d'un produit par un utilisateur
create or replace function private.tg_price_change_requires_code() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is not null and new.price is distinct from old.price then
    perform private.require_recent_code();
  end if;
  return new;
end $$;
drop trigger if exists products_price_requires_code on public.products;
create trigger products_price_requires_code before update of price on public.products
  for each row execute function private.tg_price_change_requires_code();

-- Droits
revoke all on function public.end_my_work_day(), public.get_my_work_policy(),
  public.set_my_work_policy(boolean, text, boolean), public.invite_seller_staff(text, text),
  public.my_staff_invitation(), public.answer_staff_invitation(uuid, boolean),
  public.revoke_seller_staff(uuid), public.my_seller_staff(),
  public.admin_work_sessions(date, date) from public, anon;
revoke all on function private.owned_seller_id(uuid), private.employer_seller_id(uuid),
  private.closing_time_for(uuid), private.auto_close_work_days() from public, anon, authenticated;
-- Utilisée par la politique RLS des journées (ne révèle que son propre identifiant vendeur)
grant execute on function private.owned_seller_id(uuid) to authenticated;
grant execute on function public.end_my_work_day(), public.get_my_work_policy(),
  public.set_my_work_policy(boolean, text, boolean), public.invite_seller_staff(text, text),
  public.my_staff_invitation(), public.answer_staff_invitation(uuid, boolean),
  public.revoke_seller_staff(uuid), public.my_seller_staff(),
  public.admin_work_sessions(date, date) to authenticated;

-- Clôture automatique toutes les 5 minutes (si pg_cron est disponible)
do $$
begin
  if exists (select 1 from pg_namespace where nspname = 'cron') then
    perform cron.schedule('auto-close-work-days', '*/5 * * * *',
                          'select private.auto_close_work_days()');
  end if;
end $$;
