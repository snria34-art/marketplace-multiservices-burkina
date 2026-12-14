-- Forfaits mensuels des restaurants (abonnement repas livré ou à emporter).
--
-- Le restaurant crée ses forfaits : prix par mois, créneaux de service, option
-- livraison avec des frais par jour fixés à la main (jamais calculés
-- automatiquement). Le client choisit un forfait, un créneau, le mode (livraison
-- ou à emporter) et une date de début : l'abonnement couvre un mois, chaque jour.
-- Le paiement se fait auprès du restaurant, qui le confirme ; l'abonnement n'est
-- actif qu'après cette confirmation.
--
-- Confidentialité : les abonnements et les livraisons ne sont lus qu'à travers les
-- fonctions ci-dessous. Le restaurant voit le nom du client et l'adresse de
-- livraison, jamais son numéro de téléphone ni son identifiant.

create table if not exists public.restaurant_meal_plans (
  id uuid primary key default gen_random_uuid(),
  restaurant_id uuid not null references public.restaurant_profiles(id) on delete cascade,
  name text not null check (char_length(btrim(name)) between 2 and 60),
  description text check (description is null or char_length(description) <= 500),
  price_per_month integer not null check (price_per_month between 500 and 5000000),
  slots text[] not null check (cardinality(slots) between 1 and 6),
  delivery_offered boolean not null default false,
  delivery_fee integer not null default 0 check (delivery_fee between 0 and 100000),
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (delivery_offered or delivery_fee = 0)
);

create index if not exists restaurant_meal_plans_restaurant_idx
  on public.restaurant_meal_plans (restaurant_id);

create table if not exists public.restaurant_meal_subscriptions (
  id uuid primary key default gen_random_uuid(),
  plan_id uuid not null references public.restaurant_meal_plans(id) on delete restrict,
  restaurant_id uuid not null references public.restaurant_profiles(id) on delete restrict,
  customer_id uuid not null references public.profiles(id) on delete restrict,
  customer_name text not null check (char_length(btrim(customer_name)) > 0),
  slot_time text not null check (slot_time ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'),
  delivery_mode text not null check (delivery_mode in ('DELIVERY', 'PICKUP')),
  delivery_address text check (delivery_address is null or char_length(delivery_address) between 5 and 300),
  start_date date not null,
  end_date date not null,
  price_per_month integer not null check (price_per_month > 0),
  delivery_fee integer not null default 0 check (delivery_fee >= 0),
  status text not null default 'EN_ATTENTE_PAIEMENT'
    check (status in ('EN_ATTENTE_PAIEMENT', 'ACTIF', 'ANNULE')),
  paid_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (end_date > start_date),
  check (delivery_mode = 'PICKUP' or delivery_address is not null),
  check (delivery_mode = 'DELIVERY' or delivery_fee = 0),
  check (status <> 'ACTIF' or paid_at is not null)
);

create index if not exists restaurant_meal_subscriptions_restaurant_idx
  on public.restaurant_meal_subscriptions (restaurant_id, status);

create index if not exists restaurant_meal_subscriptions_customer_idx
  on public.restaurant_meal_subscriptions (customer_id);

create table if not exists public.restaurant_meal_deliveries (
  subscription_id uuid not null references public.restaurant_meal_subscriptions(id) on delete cascade,
  delivery_day date not null,
  status text not null check (status in ('LIVRE', 'ABSENT')),
  marked_at timestamptz not null default now(),
  primary key (subscription_id, delivery_day)
);

-- Sécurité des lignes -----------------------------------------------------------

alter table public.restaurant_meal_plans enable row level security;
alter table public.restaurant_meal_subscriptions enable row level security;
alter table public.restaurant_meal_deliveries enable row level security;

-- Les forfaits sont lisibles par tous (boutique active et vérifiée), et par le
-- restaurant pour tous ses forfaits, y compris inactifs.
create policy restaurant_meal_plans_public_read on public.restaurant_meal_plans
  for select to anon, authenticated
  using (
    active and exists (
      select 1
      from public.restaurant_profiles rp
      join public.shops sh on sh.id = rp.shop_id
      where rp.id = restaurant_meal_plans.restaurant_id
        and sh.status = 'ACTIVE'
        and sh.verification_status = 'VERIFIED'
    )
  );

create policy restaurant_meal_plans_seller_read on public.restaurant_meal_plans
  for select to authenticated
  using (
    exists (
      select 1 from public.restaurant_profiles rp
      where rp.id = restaurant_meal_plans.restaurant_id and private.is_my_shop(rp.shop_id)
    )
  );

create policy restaurant_meal_plans_active_account_guard on public.restaurant_meal_plans
  as restrictive for all to authenticated
  using ((select private.is_active_account()))
  with check ((select private.is_active_account()));

-- Abonnements et livraisons : aucune lecture directe. Tout passe par les fonctions
-- ci-dessous, qui contrôlent les droits et ne renvoient jamais de téléphone.

-- Fonctions ---------------------------------------------------------------------

-- Espace restaurant : création ou modification d'un forfait.
create or replace function public.seller_save_meal_plan(
  p_restaurant_id uuid,
  p_plan_id uuid,
  p_name text,
  p_description text,
  p_price integer,
  p_slots text[],
  p_delivery_offered boolean,
  p_delivery_fee integer,
  p_active boolean
)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_id uuid;
  v_name text := btrim(coalesce(p_name, ''));
  v_offered boolean := coalesce(p_delivery_offered, false);
  v_slots text[];
begin
  perform private.require_active_account();
  if not exists (
    select 1 from public.restaurant_profiles rp
    where rp.id = p_restaurant_id and private.is_my_shop(rp.shop_id)
  ) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if char_length(v_name) not between 2 and 60 then
    raise exception 'plan_name_invalid';
  end if;
  if p_price is null or p_price not between 500 and 5000000 then
    raise exception 'plan_price_invalid';
  end if;
  if p_slots is null or cardinality(p_slots) not between 1 and 6
     or exists (
       select 1 from unnest(p_slots) as s
       where s !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
     ) then
    raise exception 'plan_slots_invalid';
  end if;
  if v_offered and (p_delivery_fee is null or p_delivery_fee not between 0 and 100000) then
    raise exception 'plan_delivery_fee_invalid';
  end if;

  select array_agg(distinct s order by s) into v_slots
  from unnest(p_slots) as s;

  if p_plan_id is null then
    insert into public.restaurant_meal_plans (
      restaurant_id, name, description, price_per_month, slots,
      delivery_offered, delivery_fee, active
    ) values (
      p_restaurant_id, v_name, nullif(btrim(coalesce(p_description, '')), ''), p_price, v_slots,
      v_offered, case when v_offered then p_delivery_fee else 0 end, coalesce(p_active, true)
    )
    returning id into v_id;
  else
    update public.restaurant_meal_plans set
      name = v_name,
      description = nullif(btrim(coalesce(p_description, '')), ''),
      price_per_month = p_price,
      slots = v_slots,
      delivery_offered = v_offered,
      delivery_fee = case when v_offered then p_delivery_fee else 0 end,
      active = coalesce(p_active, active),
      updated_at = now()
    where id = p_plan_id and restaurant_id = p_restaurant_id
    returning id into v_id;
    if v_id is null then
      raise exception 'plan_not_found';
    end if;
  end if;
  return v_id;
end;
$$;

-- Client : souscription à un forfait pour un mois, à partir de [p_start_date].
create or replace function public.customer_subscribe_meal_plan(
  p_plan_id uuid,
  p_slot_time text,
  p_delivery_mode text,
  p_delivery_address text,
  p_start_date date
)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_plan public.restaurant_meal_plans%rowtype;
  v_restaurant public.restaurant_profiles%rowtype;
  v_today date := (now() at time zone 'Africa/Ouagadougou')::date;
  v_address text := nullif(btrim(coalesce(p_delivery_address, '')), '');
  v_end date;
  v_name text;
  v_id uuid;
begin
  perform private.require_active_account();

  select p.* into v_plan
  from public.restaurant_meal_plans p
  where p.id = p_plan_id and p.active;
  if not found then
    raise exception 'plan_unavailable';
  end if;

  select rp.* into v_restaurant
  from public.restaurant_profiles rp
  where rp.id = v_plan.restaurant_id;
  if not found then
    raise exception 'plan_unavailable';
  end if;
  if not exists (
    select 1 from public.shops sh
    where sh.id = v_restaurant.shop_id
      and sh.status = 'ACTIVE'
      and sh.verification_status = 'VERIFIED'
  ) then
    raise exception 'plan_unavailable';
  end if;

  if p_slot_time is null or not (p_slot_time = any (v_plan.slots)) then
    raise exception 'slot_not_available';
  end if;
  if p_delivery_mode is null or p_delivery_mode not in ('DELIVERY', 'PICKUP') then
    raise exception 'delivery_mode_invalid';
  end if;
  if p_delivery_mode = 'DELIVERY' then
    if not v_plan.delivery_offered or not v_restaurant.delivery_available then
      raise exception 'delivery_not_available';
    end if;
    if v_address is null or char_length(v_address) not between 5 and 300 then
      raise exception 'address_required';
    end if;
  end if;

  if p_start_date is null or p_start_date not between v_today + 1 and v_today + 31 then
    raise exception 'start_date_invalid';
  end if;
  v_end := (p_start_date + interval '1 month')::date - 1;

  if exists (
    select 1 from public.restaurant_meal_subscriptions s
    where s.customer_id = (select auth.uid())
      and s.plan_id = v_plan.id
      and s.status <> 'ANNULE'
      and s.start_date <= v_end
      and s.end_date >= p_start_date
  ) then
    raise exception 'subscription_overlap';
  end if;

  select coalesce(
           nullif(btrim(pr.display_name), ''),
           nullif(btrim(coalesce(pr.first_name, '') || ' ' || coalesce(pr.last_name, '')), ''),
           'Client')
  into v_name
  from public.profiles pr
  where pr.id = (select auth.uid());

  insert into public.restaurant_meal_subscriptions (
    plan_id, restaurant_id, customer_id, customer_name, slot_time, delivery_mode,
    delivery_address, start_date, end_date, price_per_month, delivery_fee, status
  ) values (
    v_plan.id, v_restaurant.id, (select auth.uid()), coalesce(v_name, 'Client'), p_slot_time, p_delivery_mode,
    case when p_delivery_mode = 'DELIVERY' then v_address end,
    p_start_date, v_end, v_plan.price_per_month,
    case when p_delivery_mode = 'DELIVERY' then v_plan.delivery_fee else 0 end,
    'EN_ATTENTE_PAIEMENT'
  )
  returning id into v_id;
  return v_id;
end;
$$;

-- Restaurant : confirme la réception du paiement, l'abonnement devient actif.
create or replace function public.seller_confirm_meal_payment(p_subscription_id uuid)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  update public.restaurant_meal_subscriptions s
  set status = 'ACTIF', paid_at = now(), updated_at = now()
  where s.id = p_subscription_id
    and s.status = 'EN_ATTENTE_PAIEMENT'
    and exists (
      select 1 from public.restaurant_profiles rp
      where rp.id = s.restaurant_id and private.is_my_shop(rp.shop_id)
    );
  if not found then
    raise exception 'subscription_not_pending_or_not_allowed';
  end if;
end;
$$;

-- Client (son abonnement) ou restaurant (ses abonnements) : annulation.
create or replace function public.cancel_meal_subscription(p_subscription_id uuid)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  update public.restaurant_meal_subscriptions s
  set status = 'ANNULE', updated_at = now()
  where s.id = p_subscription_id
    and s.status <> 'ANNULE'
    and (
      s.customer_id = (select auth.uid())
      or exists (
        select 1 from public.restaurant_profiles rp
        where rp.id = s.restaurant_id and private.is_my_shop(rp.shop_id)
      )
    );
  if not found then
    raise exception 'subscription_not_found_or_cancelled';
  end if;
end;
$$;

-- Restaurant : marque une livraison du jour (livrée ou client absent).
create or replace function public.seller_mark_meal_delivery(
  p_subscription_id uuid,
  p_day date,
  p_status text
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_restaurant_id uuid;
begin
  perform private.require_active_account();
  if p_status is null or p_status not in ('LIVRE', 'ABSENT') then
    raise exception 'delivery_status_invalid';
  end if;

  select s.restaurant_id into v_restaurant_id
  from public.restaurant_meal_subscriptions s
  where s.id = p_subscription_id
    and s.status = 'ACTIF'
    and p_day between s.start_date and s.end_date
    and p_day <= (now() at time zone 'Africa/Ouagadougou')::date;
  if v_restaurant_id is null then
    raise exception 'delivery_day_not_available';
  end if;
  if not exists (
    select 1 from public.restaurant_profiles rp
    where rp.id = v_restaurant_id and private.is_my_shop(rp.shop_id)
  ) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;

  insert into public.restaurant_meal_deliveries (subscription_id, delivery_day, status, marked_at)
  values (p_subscription_id, p_day, p_status, now())
  on conflict (subscription_id, delivery_day)
  do update set status = excluded.status, marked_at = excluded.marked_at;
end;
$$;

-- Restaurant : liste des livraisons d'un jour (abonnements actifs couvrant ce jour).
create or replace function public.seller_meal_day_list(p_restaurant_id uuid, p_day date)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  if not exists (
    select 1 from public.restaurant_profiles rp
    where rp.id = p_restaurant_id and private.is_my_shop(rp.shop_id)
  ) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;

  return coalesce((
    select jsonb_agg(x.row_json order by x.slot_time, x.customer_name)
    from (
      select
        s.slot_time,
        s.customer_name,
        jsonb_build_object(
          'id', s.id,
          'plan_name', p.name,
          'customer_name', s.customer_name,
          'slot_time', s.slot_time,
          'delivery_mode', s.delivery_mode,
          'delivery_address', case when s.delivery_mode = 'DELIVERY' then s.delivery_address end,
          'mark', d.status
        ) as row_json
      from public.restaurant_meal_subscriptions s
      join public.restaurant_meal_plans p on p.id = s.plan_id
      left join public.restaurant_meal_deliveries d
        on d.subscription_id = s.id and d.delivery_day = p_day
      where s.restaurant_id = p_restaurant_id
        and s.status = 'ACTIF'
        and p_day between s.start_date and s.end_date
    ) x
  ), '[]'::jsonb);
end;
$$;

-- Restaurant : abonnements de son restaurant (sans identifiant ni téléphone client).
create or replace function public.seller_meal_subscriptions(p_restaurant_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  if not exists (
    select 1 from public.restaurant_profiles rp
    where rp.id = p_restaurant_id and private.is_my_shop(rp.shop_id)
  ) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;

  return coalesce((
    select jsonb_agg(x.row_json order by x.created_at desc)
    from (
      select
        s.created_at,
        jsonb_build_object(
          'id', s.id,
          'plan_name', p.name,
          'customer_name', s.customer_name,
          'slot_time', s.slot_time,
          'delivery_mode', s.delivery_mode,
          'delivery_address', case when s.delivery_mode = 'DELIVERY' then s.delivery_address end,
          'start_date', s.start_date,
          'end_date', s.end_date,
          'status', s.status,
          'price_per_month', s.price_per_month,
          'delivery_fee', s.delivery_fee,
          'paid_at', s.paid_at
        ) as row_json
      from public.restaurant_meal_subscriptions s
      join public.restaurant_meal_plans p on p.id = s.plan_id
      where s.restaurant_id = p_restaurant_id
      order by s.created_at desc
      limit 200
    ) x
  ), '[]'::jsonb);
end;
$$;

-- Client : ses abonnements.
create or replace function public.customer_my_meal_subscriptions()
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();

  return coalesce((
    select jsonb_agg(x.row_json order by x.created_at desc)
    from (
      select
        s.created_at,
        jsonb_build_object(
          'id', s.id,
          'restaurant_name', sh.name,
          'plan_name', p.name,
          'slot_time', s.slot_time,
          'delivery_mode', s.delivery_mode,
          'delivery_address', s.delivery_address,
          'start_date', s.start_date,
          'end_date', s.end_date,
          'status', s.status,
          'price_per_month', s.price_per_month,
          'delivery_fee', s.delivery_fee,
          'paid_at', s.paid_at
        ) as row_json
      from public.restaurant_meal_subscriptions s
      join public.restaurant_meal_plans p on p.id = s.plan_id
      join public.restaurant_profiles rp on rp.id = s.restaurant_id
      join public.shops sh on sh.id = rp.shop_id
      where s.customer_id = (select auth.uid())
      order by s.created_at desc
      limit 100
    ) x
  ), '[]'::jsonb);
end;
$$;

-- Droits d'exécution : connectés uniquement (pas d'accès anonyme aux écritures).
revoke execute on function public.seller_save_meal_plan(uuid, uuid, text, text, integer, text[], boolean, integer, boolean) from public, anon;
grant execute on function public.seller_save_meal_plan(uuid, uuid, text, text, integer, text[], boolean, integer, boolean) to authenticated;

revoke execute on function public.customer_subscribe_meal_plan(uuid, text, text, text, date) from public, anon;
grant execute on function public.customer_subscribe_meal_plan(uuid, text, text, text, date) to authenticated;

revoke execute on function public.seller_confirm_meal_payment(uuid) from public, anon;
grant execute on function public.seller_confirm_meal_payment(uuid) to authenticated;

revoke execute on function public.cancel_meal_subscription(uuid) from public, anon;
grant execute on function public.cancel_meal_subscription(uuid) to authenticated;

revoke execute on function public.seller_mark_meal_delivery(uuid, date, text) from public, anon;
grant execute on function public.seller_mark_meal_delivery(uuid, date, text) to authenticated;

revoke execute on function public.seller_meal_day_list(uuid, date) from public, anon;
grant execute on function public.seller_meal_day_list(uuid, date) to authenticated;

revoke execute on function public.seller_meal_subscriptions(uuid) from public, anon;
grant execute on function public.seller_meal_subscriptions(uuid) to authenticated;

revoke execute on function public.customer_my_meal_subscriptions() from public, anon;
grant execute on function public.customer_my_meal_subscriptions() to authenticated;

-- Droits de table : lecture des forfaits seulement ; abonnements et livraisons
-- ne sont accessibles qu'aux fonctions ci-dessus.
revoke all on public.restaurant_meal_plans from anon, authenticated;
grant select on public.restaurant_meal_plans to anon, authenticated;
revoke all on public.restaurant_meal_subscriptions, public.restaurant_meal_deliveries from anon, authenticated;
