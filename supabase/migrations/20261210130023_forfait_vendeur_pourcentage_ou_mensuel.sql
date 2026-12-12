-- Forfait du vendeur : il choisit entre la commission en pourcentage et un abonnement mensuel.
-- Le montant mensuel est fixé par le propriétaire ; sans montant, seule la commission en pourcentage existe.
create table if not exists public.seller_commission_plans (
  seller_id uuid primary key references public.sellers(id) on delete cascade,
  plan text not null check (plan in ('PERCENT','MONTHLY')),
  chosen_at timestamptz not null default now()
);
create table if not exists public.seller_plan_payments (
  id uuid primary key default gen_random_uuid(),
  seller_id uuid not null references public.sellers(id) on delete cascade,
  period_start date not null,
  period_end date not null,
  amount numeric not null check (amount >= 0),
  recorded_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  check (period_end > period_start)
);
create index if not exists seller_plan_payments_seller_idx on public.seller_plan_payments(seller_id, period_end);
create index if not exists seller_plan_payments_recorded_by_idx on public.seller_plan_payments(recorded_by) where recorded_by is not null;
alter table public.seller_commission_plans enable row level security;
alter table public.seller_plan_payments enable row level security;
revoke all on public.seller_commission_plans, public.seller_plan_payments from anon, authenticated;

-- Abonnement payé : aucune commission sur les commandes passées pendant la période couverte.
create or replace function private.commission_rate_for(p_seller_id uuid, p_category_id uuid, p_at timestamp with time zone default now())
returns numeric language sql stable security definer set search_path to 'pg_catalog', 'public'
as $$
  select case
    when exists (select 1 from public.seller_commission_plans sp
                   join public.seller_plan_payments pp on pp.seller_id = sp.seller_id
                  where sp.seller_id = p_seller_id and sp.plan = 'MONTHLY'
                    and p_at::date >= pp.period_start and p_at::date < pp.period_end)
    then 0::numeric
    else coalesce((
      select r.rate
      from public.commission_rules r
      left join public.categories c on c.id = p_category_id
      where r.starts_at <= p_at and (r.ends_at is null or r.ends_at > p_at)
        and (   (r.scope = 'SELLER' and r.scope_id = p_seller_id)
             or (r.scope = 'CATEGORY' and r.scope_id = p_category_id)
             or (r.scope = 'CATEGORY_TYPE' and r.scope_id = c.category_type_id)
             or  r.scope = 'GLOBAL')
      order by case r.scope when 'SELLER' then 1 when 'CATEGORY' then 2
                            when 'CATEGORY_TYPE' then 3 else 4 end,
               r.starts_at desc
      limit 1), 0)
  end;
$$;

create or replace function private.monthly_fee()
returns numeric language sql stable security definer set search_path = pg_catalog, public
as $$ select nullif(coalesce((select (s.value ->> 'amount')::numeric from public.platform_settings s where s.key = 'seller_monthly_fee'), 0), 0) $$;

create or replace function private.my_seller_id()
returns uuid language sql stable security definer set search_path = pg_catalog, public
as $$ select s.id from public.sellers s where s.user_id = (select auth.uid()) limit 1 $$;
revoke all on function private.monthly_fee(), private.my_seller_id() from public, anon, authenticated;

create or replace function public.seller_get_plan()
returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public
as $$
declare v_seller uuid := private.my_seller_id(); v_plan text; v_until date;
begin
  perform private.require_active_account();
  if v_seller is null then raise exception 'seller_required'; end if;
  select plan into v_plan from public.seller_commission_plans where seller_id = v_seller;
  select max(period_end) into v_until from public.seller_plan_payments where seller_id = v_seller;
  return jsonb_build_object(
    'plan', coalesce(v_plan, 'PERCENT'),
    'percent_rate', private.commission_rate_for(v_seller, null, now()),
    'monthly_fee', private.monthly_fee(),
    'paid_until', v_until,
    'monthly_active', coalesce(v_plan = 'MONTHLY' and v_until is not null and v_until > current_date, false));
end; $$;

create or replace function public.seller_choose_plan(p_plan text)
returns void language plpgsql security definer set search_path = pg_catalog, public
as $$
declare v_seller uuid := private.my_seller_id(); v_old text; v_at timestamptz;
begin
  perform private.require_active_account();
  if v_seller is null then raise exception 'seller_required'; end if;
  if p_plan not in ('PERCENT','MONTHLY') then raise exception 'plan_invalid'; end if;
  if p_plan = 'MONTHLY' and private.monthly_fee() is null then raise exception 'monthly_not_available'; end if;
  select plan, chosen_at into v_old, v_at from public.seller_commission_plans where seller_id = v_seller;
  if v_old is not null and v_old <> p_plan and v_at > now() - interval '30 days' then raise exception 'plan_change_too_soon'; end if;
  insert into public.seller_commission_plans(seller_id, plan, chosen_at) values (v_seller, p_plan, case when v_old = p_plan then coalesce(v_at, now()) else now() end)
  on conflict (seller_id) do update set plan = excluded.plan, chosen_at = excluded.chosen_at;
end; $$;

create or replace function public.owner_set_monthly_fee(p_amount numeric)
returns void language plpgsql security definer set search_path = pg_catalog, public
as $$
begin
  if not private.is_owner() then raise exception 'owner_only'; end if;
  if p_amount is null or p_amount < 0 then raise exception 'amount_invalid'; end if;
  insert into public.platform_settings(key, value, updated_by, updated_at)
  values ('seller_monthly_fee', jsonb_build_object('amount', p_amount), (select auth.uid()), now())
  on conflict (key) do update set value = excluded.value, updated_by = excluded.updated_by, updated_at = now();
end; $$;

create or replace function public.owner_record_plan_payment(p_seller_id uuid, p_months integer)
returns date language plpgsql security definer set search_path = pg_catalog, public
as $$
declare v_fee numeric := private.monthly_fee(); v_start date; v_end date;
begin
  if not private.is_owner() then raise exception 'owner_only'; end if;
  if p_months is null or p_months < 1 or p_months > 12 then raise exception 'months_invalid'; end if;
  if v_fee is null then raise exception 'monthly_not_available'; end if;
  if not exists (select 1 from public.seller_commission_plans where seller_id = p_seller_id and plan = 'MONTHLY') then
    raise exception 'seller_not_on_monthly_plan';
  end if;
  select greatest(coalesce(max(period_end), current_date), current_date) into v_start from public.seller_plan_payments where seller_id = p_seller_id;
  v_end := (v_start + make_interval(months => p_months))::date;
  insert into public.seller_plan_payments(seller_id, period_start, period_end, amount, recorded_by)
  values (p_seller_id, v_start, v_end, v_fee * p_months, (select auth.uid()));
  return v_end;
end; $$;

create or replace function public.owner_seller_plans()
returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public
as $$
begin
  if not private.is_owner() then raise exception 'owner_only'; end if;
  return jsonb_build_object('monthly_fee', private.monthly_fee(), 'sellers', coalesce((
    select jsonb_agg(jsonb_build_object('seller_id', s.id, 'name', s.business_name, 'plan', coalesce(p.plan, 'PERCENT'),
      'paid_until', (select max(pp.period_end) from public.seller_plan_payments pp where pp.seller_id = s.id))
      order by s.business_name)
    from public.sellers s left join public.seller_commission_plans p on p.seller_id = s.id), '[]'::jsonb));
end; $$;

revoke all on function public.seller_get_plan(), public.seller_choose_plan(text), public.owner_set_monthly_fee(numeric),
  public.owner_record_plan_payment(uuid, integer), public.owner_seller_plans() from public, anon;
grant execute on function public.seller_get_plan(), public.seller_choose_plan(text), public.owner_set_monthly_fee(numeric),
  public.owner_record_plan_payment(uuid, integer), public.owner_seller_plans() to authenticated;
