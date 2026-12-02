-- Parrainage : chaque client a un code ; un nouveau client qui saisit le code
-- reçoit un coupon privé, et son parrain en reçoit un quand la première
-- commande du filleul est clôturée (livrée, fenêtre de retour passée).
-- Montants réglés par l'admin (code personnel) ; programme inactif par défaut.
-- Dépend de la migration private_coupons (coupons privés).

alter table public.profiles add column if not exists referral_code text;
create unique index if not exists profiles_referral_code_key on public.profiles(referral_code)
  where referral_code is not null;

create table if not exists public.referral_settings (
  id boolean primary key default true check (id),
  active boolean not null default false,
  referee_amount numeric(14,2) not null default 0 check (referee_amount >= 0),
  referee_min_order numeric(14,2) not null default 0 check (referee_min_order >= 0),
  referrer_amount numeric(14,2) not null default 0 check (referrer_amount >= 0),
  referrer_min_order numeric(14,2) not null default 0 check (referrer_min_order >= 0),
  max_rewards_per_referrer integer not null default 50 check (max_rewards_per_referrer between 1 and 1000),
  updated_at timestamptz not null default now(),
  updated_by uuid
);
insert into public.referral_settings(id) values (true) on conflict do nothing;
alter table public.referral_settings enable row level security;
revoke all on public.referral_settings from anon, authenticated;

create table if not exists public.referrals (
  id uuid primary key default gen_random_uuid(),
  referrer_id uuid not null references auth.users(id) on delete cascade,
  referred_id uuid not null unique references auth.users(id) on delete cascade,
  status text not null default 'PENDING' check (status in ('PENDING','REWARDED','REJECTED')),
  referee_coupon_id uuid references public.coupons(id) on delete set null,
  referrer_coupon_id uuid references public.coupons(id) on delete set null,
  created_at timestamptz not null default now(),
  rewarded_at timestamptz,
  check (referrer_id <> referred_id)
);
create index if not exists referrals_referrer_idx on public.referrals(referrer_id);
alter table public.referrals enable row level security;
drop policy if exists referrals_own on public.referrals;
create policy referrals_own on public.referrals for select to authenticated
  using (referrer_id = (select auth.uid()) or referred_id = (select auth.uid()));
revoke insert, update, delete on public.referrals from anon, authenticated;
grant select on public.referrals to authenticated;

-- Coupon privé à usage unique pour un client.
create or replace function private.grant_personal_coupon(p_user uuid, p_prefix text, p_amount numeric, p_min numeric)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_id uuid;
  v_code text;
begin
  if p_amount is null or p_amount <= 0 then return null; end if;
  loop
    v_code := p_prefix || '-' || upper(substr(md5(gen_random_uuid()::text), 1, 6));
    exit when not exists (select 1 from public.coupons where lower(code::text) = lower(v_code));
  end loop;
  insert into public.coupons(seller_id, code, discount_type, discount_value, min_order_amount,
                             max_uses, used_count, starts_at, ends_at, active, visibility)
  values (null, v_code, 'FIXED', p_amount, coalesce(p_min, 0), 1, 0, now(), now() + interval '30 days',
          true, 'PRIVATE')
  returning id into v_id;
  insert into public.coupon_recipients(coupon_id, user_id) values (v_id, p_user);
  perform private.notify_coupon_recipient(v_id, p_user);
  return v_id;
end;
$$;
revoke all on function private.grant_personal_coupon(uuid, text, numeric, numeric) from public, anon, authenticated;

-- Mon parrainage : code (créé au premier appel), filleuls, récompenses.
create or replace function public.my_referral()
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := (select auth.uid());
  v_code text;
  s public.referral_settings%rowtype;
begin
  perform private.require_active_account();
  select referral_code into v_code from public.profiles where id = v_user;
  if v_code is null then
    loop
      v_code := upper(substr(md5(gen_random_uuid()::text), 1, 6));
      exit when not exists (select 1 from public.profiles where referral_code = v_code);
    end loop;
    update public.profiles set referral_code = v_code where id = v_user;
  end if;
  select * into s from public.referral_settings where id;
  return jsonb_build_object(
    'code', v_code,
    'active', s.active,
    'referee_amount', s.referee_amount, 'referee_min_order', s.referee_min_order,
    'referrer_amount', s.referrer_amount, 'referrer_min_order', s.referrer_min_order,
    'invited', (select count(*) from public.referrals where referrer_id = v_user),
    'rewarded', (select count(*) from public.referrals where referrer_id = v_user and status = 'REWARDED'),
    'referred_by_someone', exists (select 1 from public.referrals where referred_id = v_user),
    'can_enter_code', s.active
      and not exists (select 1 from public.referrals where referred_id = v_user)
      and not exists (select 1 from public.orders where customer_id = v_user
                      and status not in ('PENDING_PAYMENT','CANCELLED')));
end;
$$;
revoke all on function public.my_referral() from public, anon;
grant execute on function public.my_referral() to authenticated;

-- Le filleul saisit le code de son parrain (avant sa première commande).
create or replace function public.apply_referral_code(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := (select auth.uid());
  v_referrer uuid;
  s public.referral_settings%rowtype;
  v_ref uuid;
  v_coupon uuid;
begin
  perform private.require_active_account();
  select * into s from public.referral_settings where id;
  if not s.active then raise exception 'referral_inactive'; end if;
  select id into v_referrer from public.profiles where referral_code = upper(trim(coalesce(p_code,'')));
  if v_referrer is null then raise exception 'referral_code_invalid'; end if;
  if v_referrer = v_user then raise exception 'referral_self'; end if;
  if exists (select 1 from public.referrals where referred_id = v_user) then
    raise exception 'referral_already_used';
  end if;
  if exists (select 1 from public.orders where customer_id = v_user
             and status not in ('PENDING_PAYMENT','CANCELLED')) then
    raise exception 'referral_new_customers_only';
  end if;
  -- Pas de parrainage croisé (A parraine B puis B parraine A).
  if exists (select 1 from public.referrals where referrer_id = v_user and referred_id = v_referrer) then
    raise exception 'referral_self';
  end if;

  insert into public.referrals(referrer_id, referred_id) values (v_referrer, v_user) returning id into v_ref;
  v_coupon := private.grant_personal_coupon(v_user, 'FILLEUL', s.referee_amount, s.referee_min_order);
  update public.referrals set referee_coupon_id = v_coupon where id = v_ref;
  insert into public.notifications(user_id, type, title, body, data)
  values (v_referrer, 'referral_joined', 'Un filleul vous a rejoint',
          'Votre coupon de parrainage sera envoyé après sa première commande livrée.',
          jsonb_build_object('referral_id', v_ref));
  return jsonb_build_object('coupon_code', (select code::text from public.coupons where id = v_coupon),
                            'amount', s.referee_amount);
end;
$$;
revoke all on function public.apply_referral_code(text) from public, anon;
grant execute on function public.apply_referral_code(text) to authenticated;

-- Récompense du parrain à la clôture de la première commande du filleul.
create or replace function private.reward_referrer_on_completion()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  r public.referrals%rowtype;
  s public.referral_settings%rowtype;
  v_coupon uuid;
begin
  if new.completed_at is null or old.completed_at is not null then return null; end if;
  select * into r from public.referrals where referred_id = new.customer_id and status = 'PENDING' for update;
  if not found then return null; end if;
  -- Il faut qu'au moins une sous-commande ait été réellement livrée.
  if not exists (select 1 from public.order_groups where order_id = new.id and status = 'DELIVERED') then
    return null;
  end if;
  select * into s from public.referral_settings where id;
  if (select count(*) from public.referrals where referrer_id = r.referrer_id and status = 'REWARDED')
     >= s.max_rewards_per_referrer then
    update public.referrals set status = 'REJECTED' where id = r.id;
    return null;
  end if;
  v_coupon := private.grant_personal_coupon(r.referrer_id, 'PARRAIN', s.referrer_amount, s.referrer_min_order);
  update public.referrals set status = 'REWARDED', rewarded_at = now(), referrer_coupon_id = v_coupon
  where id = r.id;
  return null;
end;
$$;
revoke all on function private.reward_referrer_on_completion() from public, anon, authenticated;
drop trigger if exists trg_reward_referrer on public.orders;
create trigger trg_reward_referrer after update of completed_at on public.orders
  for each row execute function private.reward_referrer_on_completion();

-- Admin : réglage et suivi du programme.
create or replace function public.admin_set_referral_program(
  p_active boolean, p_referee_amount numeric, p_referee_min_order numeric,
  p_referrer_amount numeric, p_referrer_min_order numeric, p_max_rewards integer default 50)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'admin_required'; end if;
  perform private.require_recent_code();
  if p_active and (coalesce(p_referee_amount,0) <= 0 and coalesce(p_referrer_amount,0) <= 0) then
    raise exception 'referral_amounts_required';
  end if;
  if (p_referee_min_order > 0 and p_referee_amount >= p_referee_min_order)
     or (p_referrer_min_order > 0 and p_referrer_amount >= p_referrer_min_order) then
    raise exception 'discount_above_minimum';
  end if;
  update public.referral_settings set
    active = coalesce(p_active, false),
    referee_amount = coalesce(p_referee_amount, 0), referee_min_order = coalesce(p_referee_min_order, 0),
    referrer_amount = coalesce(p_referrer_amount, 0), referrer_min_order = coalesce(p_referrer_min_order, 0),
    max_rewards_per_referrer = coalesce(p_max_rewards, 50),
    updated_at = now(), updated_by = (select auth.uid())
  where id;
end;
$$;
revoke all on function public.admin_set_referral_program(boolean, numeric, numeric, numeric, numeric, integer) from public, anon;
grant execute on function public.admin_set_referral_program(boolean, numeric, numeric, numeric, numeric, integer) to authenticated;

create or replace function public.admin_referral_overview()
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  s public.referral_settings%rowtype;
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'admin_required'; end if;
  select * into s from public.referral_settings where id;
  return jsonb_build_object(
    'settings', to_jsonb(s) - 'id' - 'updated_by',
    'referrals', (select count(*) from public.referrals),
    'rewarded', (select count(*) from public.referrals where status = 'REWARDED'),
    'cost', (select coalesce(sum(og.discount_amount),0)
             from public.coupon_usage u
             join public.coupons c on c.id = u.coupon_id and (c.code like 'FILLEUL-%' or c.code like 'PARRAIN-%')
             join public.order_groups og on og.order_id = u.order_id and og.discount_funded_by = 'PLATFORM'));
end;
$$;
revoke all on function public.admin_referral_overview() from public, anon;
grant execute on function public.admin_referral_overview() to authenticated;
