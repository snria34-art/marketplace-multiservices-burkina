begin;

-- A seller fixes the discounted price before a campaign opens. A customer can
-- become the first paid buyer; that first payment starts the 48-hour clock
-- (the payment trigger added in the previous migration does this).
create or replace function public.create_group_buy_campaign(
  p_product_id uuid,
  p_group_price numeric
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid := (select auth.uid());
  v_product public.products%rowtype;
  v_seller_id uuid;
  v_group_id uuid;
begin
  perform private.require_active_account();

  if v_user is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  if p_product_id is null or p_group_price is null or p_group_price <= 0 then
    raise exception 'group_buy_price_invalid' using errcode = '22023';
  end if;

  select p.*
    into v_product
  from public.products p
  join public.shops sh on sh.id = p.shop_id
  join public.sellers s on s.id = sh.seller_id
  where p.id = p_product_id
    and s.user_id = v_user
  for update of p;

  if found then
    select sh.seller_id into v_seller_id
    from public.shops sh
    where sh.id = v_product.shop_id;
  end if;

  if not found then
    raise exception 'product_not_owned' using errcode = '42501';
  end if;
  if v_product.status <> 'ACTIVE' then
    raise exception 'product_not_active' using errcode = '22023';
  end if;
  if p_group_price >= v_product.price then
    raise exception 'group_price_must_be_below_regular_price' using errcode = '22023';
  end if;

  select gb.id into v_group_id
  from public.group_buys gb
  where gb.product_id = p_product_id
    and gb.status in ('OPEN','SUCCESS')
    and gb.ends_at > now()
  order by gb.starts_at desc
  limit 1
  for update;

  if v_group_id is not null then
    if exists (
      select 1 from public.group_buy_orders gbo
      where gbo.group_buy_id = v_group_id
        and gbo.status in ('PENDING_PAYMENT','PAID','REFUND_PENDING')
    ) then
      raise exception 'group_buy_campaign_already_has_orders' using errcode = '23505';
    end if;

    update public.group_buys
    set group_price = p_group_price,
        title = v_product.name,
        target_quantity = 4,
        minimum_buyers = 4,
        current_quantity = 0,
        first_paid_at = null,
        group_deadline_at = null,
        starts_at = now(),
        ends_at = now() + interval '30 days',
        status = 'OPEN'
    where id = v_group_id;
    return v_group_id;
  end if;

  insert into public.group_buys(
    product_id,
    seller_id,
    title,
    target_quantity,
    current_quantity,
    group_price,
    starts_at,
    ends_at,
    status,
    minimum_buyers
  )
  values(
    p_product_id,
    v_seller_id,
    v_product.name,
    4,
    0,
    p_group_price,
    now(),
    now() + interval '30 days',
    'OPEN',
    4
  )
  returning id into v_group_id;

  return v_group_id;
end;
$function$;

revoke all on function public.create_group_buy_campaign(uuid,numeric)
  from public, anon;
grant execute on function public.create_group_buy_campaign(uuid,numeric)
  to authenticated;

create or replace function public.get_open_group_buys(
  p_product_id uuid default null
)
returns table(
  group_buy_id uuid,
  product_id uuid,
  product_name text,
  regular_price numeric,
  group_price numeric,
  minimum_buyers integer,
  paid_buyers bigint,
  starts_at timestamptz,
  ends_at timestamptz,
  first_paid_at timestamptz,
  group_deadline_at timestamptz,
  status text,
  activity jsonb
)
language sql
stable
security definer
set search_path = ''
as $function$
  select
    gb.id,
    p.id,
    p.name,
    p.price,
    gb.group_price,
    coalesce(gb.minimum_buyers, 4),
    (
      select count(distinct gbo.customer_id)
      from public.group_buy_orders gbo
      where gbo.group_buy_id = gb.id
        and gbo.status = 'PAID'
    ),
    gb.starts_at,
    gb.ends_at,
    gb.first_paid_at,
    gb.group_deadline_at,
    gb.status,
    coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'label', 'Acheteur confirmé',
          'paid_at', recent.paid_at
        )
        order by recent.paid_at desc
      )
      from (
        select gbo.paid_at
        from public.group_buy_orders gbo
        where gbo.group_buy_id = gb.id
          and gbo.status = 'PAID'
        order by gbo.paid_at desc
        limit 6
      ) recent
    ), '[]'::jsonb)
  from public.group_buys gb
  join public.products p on p.id = gb.product_id
  join public.shops sh on sh.id = p.shop_id
  where gb.status in ('OPEN','SUCCESS')
    and gb.starts_at <= now()
    and gb.ends_at > now()
    and (gb.group_deadline_at is null
         or gb.group_deadline_at > now()
         or gb.status = 'SUCCESS')
    and p.status = 'ACTIVE'
    and sh.status = 'ACTIVE'
    and sh.verification_status = 'VERIFIED'
    and (p_product_id is null or p.id = p_product_id)
  order by gb.status desc, gb.first_paid_at nulls first, gb.ends_at asc
  limit 100;
$function$;

revoke all on function public.get_open_group_buys(uuid) from public;
grant execute on function public.get_open_group_buys(uuid) to anon, authenticated;

do $realtime$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (
       select 1 from pg_publication_tables
       where pubname = 'supabase_realtime'
         and schemaname = 'public'
         and tablename = 'group_buys'
     ) then
    alter publication supabase_realtime add table public.group_buys;
  end if;
end;
$realtime$;

-- Keep only current campaigns visible to Realtime readers; the activity feed
-- itself is returned by the definer RPC with generic labels and no buyer PII.
drop policy if exists group_buys_public_read on public.group_buys;
create policy group_buys_public_read
on public.group_buys
for select to anon, authenticated
using (
  status in ('OPEN','SUCCESS')
  and starts_at <= now()
  and ends_at > now()
  and (
    group_deadline_at is null
    or group_deadline_at > now()
    or status = 'SUCCESS'
  )
);
grant select on table public.group_buys to anon, authenticated;

create or replace function public.get_my_group_buy_order_status(p_order_id uuid)
returns table(
  order_id uuid,
  order_status text,
  group_buy_id uuid,
  group_title text,
  group_price numeric,
  minimum_buyers integer,
  paid_buyers bigint,
  group_status text,
  group_deadline_at timestamptz,
  activity jsonb
)
language sql
stable
security definer
set search_path = ''
as $function$
  select
    o.id,
    o.status::text,
    gb.id,
    gb.title,
    gb.group_price,
    gb.minimum_buyers,
    (
      select count(distinct gbo2.customer_id)
      from public.group_buy_orders gbo2
      where gbo2.group_buy_id = gb.id
        and gbo2.status = 'PAID'
    ),
    gb.status,
    gb.group_deadline_at,
    coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'label', 'Acheteur confirmé',
          'paid_at', recent.paid_at
        )
        order by recent.paid_at desc
      )
      from (
        select gbo3.paid_at
        from public.group_buy_orders gbo3
        where gbo3.group_buy_id = gb.id
          and gbo3.status = 'PAID'
        order by gbo3.paid_at desc
        limit 6
      ) recent
    ), '[]'::jsonb)
  from public.group_buy_orders gbo
  join public.orders o on o.id = gbo.order_id
  join public.group_buys gb on gb.id = gbo.group_buy_id
  where gbo.order_id = p_order_id
    and gbo.customer_id = (select auth.uid())
  limit 1;
$function$;

revoke all on function public.get_my_group_buy_order_status(uuid) from public, anon;
grant execute on function public.get_my_group_buy_order_status(uuid) to authenticated;

commit;
