begin;

alter table public.group_buys
  add column if not exists minimum_buyers integer not null default 4,
  add column if not exists first_paid_at timestamptz,
  add column if not exists group_deadline_at timestamptz;

alter table public.group_buys
  drop constraint if exists group_buys_minimum_buyers_check;
alter table public.group_buys
  add constraint group_buys_minimum_buyers_check
  check (minimum_buyers >= 4);

create table if not exists public.group_buy_orders (
  id uuid primary key default gen_random_uuid(),
  group_buy_id uuid not null references public.group_buys(id) on delete restrict,
  order_id uuid not null unique references public.orders(id) on delete restrict,
  customer_id uuid not null references auth.users(id) on delete restrict,
  quantity integer not null check (quantity > 0),
  status text not null default 'PENDING_PAYMENT'
    check (status in ('PENDING_PAYMENT','PAID','CANCELLED','REFUND_PENDING','REFUNDED')),
  created_at timestamptz not null default now(),
  paid_at timestamptz
);

create index if not exists group_buy_orders_group_status_idx
  on public.group_buy_orders(group_buy_id, status, paid_at);

-- A buyer can retry after a pre-payment cancellation or after a confirmed
-- refund, but cannot hold two live paid/pending entries in the same campaign.
create unique index if not exists group_buy_orders_active_customer_unique
  on public.group_buy_orders(group_buy_id, customer_id)
  where status in ('PENDING_PAYMENT','PAID','REFUND_PENDING');

alter table public.group_buy_orders enable row level security;
revoke all on table public.group_buy_orders from public, anon, authenticated;
grant select on table public.group_buy_orders to authenticated;

drop policy if exists group_buy_orders_customer_read on public.group_buy_orders;
create policy group_buy_orders_customer_read
on public.group_buy_orders
for select to authenticated
using (customer_id = (select auth.uid()));

create or replace function public.prepare_group_buy_order(
  p_order_id uuid,
  p_group_buy_id uuid
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid := (select auth.uid());
  v_order public.orders%rowtype;
  v_group public.group_buys%rowtype;
  v_product_count integer;
  v_quantity integer;
  v_order_group_id uuid;
  v_link_id uuid;
  v_existing_link_id uuid;
  v_new_subtotal numeric;
begin
  perform private.require_active_account();

  if v_user is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  if p_order_id is null or p_group_buy_id is null then
    raise exception 'group_buy_order_required' using errcode = '22023';
  end if;

  select * into v_order
  from public.orders
  where id = p_order_id and customer_id = v_user
  for update;

  if not found then
    raise exception 'order_not_owned' using errcode = '42501';
  end if;
  if v_order.status::text <> 'PENDING_PAYMENT' then
    raise exception 'order_not_payable' using errcode = '22023';
  end if;

  -- A retry of the same checkout/order must reuse its existing group link,
  -- even if a payment intent was already created by the previous attempt.
  select gbo.id into v_existing_link_id
  from public.group_buy_orders gbo
  where gbo.order_id = p_order_id
    and gbo.group_buy_id = p_group_buy_id
    and gbo.customer_id = v_user
    and gbo.status = 'PENDING_PAYMENT'
  for update;

  if v_existing_link_id is not null then
    return v_existing_link_id;
  end if;

  if coalesce(v_order.discount_total, 0) <> 0 then
    raise exception 'group_buy_coupon_not_supported' using errcode = '22023';
  end if;
  if exists (select 1 from public.payments p where p.order_id = p_order_id) then
    raise exception 'payment_already_started' using errcode = '22023';
  end if;

  select * into v_group
  from public.group_buys
  where id = p_group_buy_id
  for update;

  if not found
     or v_group.status not in ('OPEN','SUCCESS')
     or v_group.starts_at > now()
     or v_group.ends_at <= now()
     or (v_group.group_deadline_at is not null
         and v_group.group_deadline_at <= now()
         and v_group.status <> 'SUCCESS') then
    raise exception 'group_buy_unavailable' using errcode = '22023';
  end if;

  select count(distinct oi.product_id), coalesce(sum(oi.quantity), 0)::integer
    into v_product_count, v_quantity
  from public.order_items oi
  join public.order_groups og on og.id = oi.order_group_id
  where og.order_id = p_order_id;

  if v_product_count <> 1 or v_quantity <= 0
     or not exists (
       select 1
       from public.order_items oi
       join public.order_groups og on og.id = oi.order_group_id
       where og.order_id = p_order_id
         and oi.product_id = v_group.product_id
     )
     or exists (
       select 1
       from public.order_items oi
       join public.order_groups og on og.id = oi.order_group_id
       where og.order_id = p_order_id
         and oi.product_id <> v_group.product_id
     ) then
    raise exception 'group_buy_order_product_mismatch' using errcode = '22023';
  end if;

  if exists (
    select 1 from public.group_buy_orders
    where group_buy_id = p_group_buy_id
      and customer_id = v_user
      and status in ('PENDING_PAYMENT','PAID','REFUND_PENDING')
  ) then
    raise exception 'customer_already_has_group_buy_order' using errcode = '23505';
  end if;

  update public.order_items oi
  set unit_price = v_group.group_price,
      total_price = v_group.group_price * oi.quantity
  from public.order_groups og
  where og.id = oi.order_group_id
    and og.order_id = p_order_id
    and oi.product_id = v_group.product_id;

  update public.order_groups og
  set subtotal = coalesce((
    select sum(oi.total_price)
    from public.order_items oi
    where oi.order_group_id = og.id
  ), 0)
  where og.order_id = p_order_id;

  select coalesce(sum(subtotal), 0)
    into v_new_subtotal
  from public.order_groups
  where order_id = p_order_id;

  if v_new_subtotal < coalesce(v_order.discount_total, 0) then
    raise exception 'group_buy_discount_exceeds_subtotal' using errcode = '22023';
  end if;

  update public.orders
  set subtotal = v_new_subtotal,
      total = v_new_subtotal + delivery_fee - discount_total,
      updated_at = now()
  where id = p_order_id;

  insert into public.group_buy_orders(
    group_buy_id, order_id, customer_id, quantity
  )
  values(p_group_buy_id, p_order_id, v_user, v_quantity)
  returning id into v_link_id;

  return v_link_id;
end;
$function$;

revoke all on function public.prepare_group_buy_order(uuid,uuid)
  from public, anon, authenticated;
grant execute on function public.prepare_group_buy_order(uuid,uuid)
  to authenticated;

create or replace function private.record_paid_group_buy_order()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_group_id uuid;
  v_buyer_count integer;
  v_paid_quantity integer;
begin
  if new.status::text <> 'PAID'
     or old.status::text = 'PAID' then
    return new;
  end if;

  update public.group_buy_orders
  set status = 'PAID',
      paid_at = coalesce(paid_at, now())
  where order_id = new.id
    and status = 'PENDING_PAYMENT'
  returning group_buy_id into v_group_id;

  if v_group_id is null then
    return new;
  end if;

  update public.group_buys
  set first_paid_at = coalesce(first_paid_at, now()),
      group_deadline_at = coalesce(group_deadline_at, now() + interval '48 hours')
  where id = v_group_id;

  select count(distinct customer_id), coalesce(sum(quantity), 0)::integer
    into v_buyer_count, v_paid_quantity
  from public.group_buy_orders
  where group_buy_id = v_group_id
    and status = 'PAID';

  update public.group_buys
  set current_quantity = least(target_quantity, v_paid_quantity),
      status = case
        when v_buyer_count >= minimum_buyers then 'SUCCESS'
        else 'OPEN'
      end
  where id = v_group_id
    and status in ('OPEN','SUCCESS');

  return new;
end;
$function$;

alter function private.record_paid_group_buy_order() owner to postgres;
revoke all on function private.record_paid_group_buy_order() from public, anon, authenticated;

drop trigger if exists orders_record_paid_group_buy on public.orders;
create trigger orders_record_paid_group_buy
after update of status on public.orders
for each row
when (new.status::text = 'PAID' and old.status::text is distinct from 'PAID')
execute function private.record_paid_group_buy_order();

-- The legacy join endpoint must not count unpaid invitations as buyers.
revoke all on function public.join_group_buy(uuid,integer)
  from public, anon, authenticated;
grant execute on function public.join_group_buy(uuid,integer)
  to service_role;



create or replace function private.mark_group_buy_order_refunded()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if new.status = 'COMPLETED'
     and old.status is distinct from 'COMPLETED'
     and exists (
       select 1
       from public.payments p
       where p.order_id = new.order_id
         and p.status in ('SUCCEEDED','PARTIALLY_REFUNDED','REFUNDED')
     )
     and not exists (
       select 1
       from public.payments p
       where p.order_id = new.order_id
         and p.status in ('SUCCEEDED','PARTIALLY_REFUNDED','REFUNDED')
         and (
           select coalesce(sum(r.amount), 0)
           from public.refunds r
           where r.payment_id = p.id
             and r.status = 'COMPLETED'
         ) < p.amount
     ) then
    update public.group_buy_orders
    set status = 'REFUNDED'
    where order_id = new.order_id
      and status = 'REFUND_PENDING';
  end if;
  return new;
end;
$function$;

alter function private.mark_group_buy_order_refunded() owner to postgres;
revoke all on function private.mark_group_buy_order_refunded()
  from public, anon, authenticated;

drop trigger if exists refunds_mark_group_buy_order_refunded on public.refunds;
create trigger refunds_mark_group_buy_order_refunded
after update of status on public.refunds
for each row
when (new.status = 'COMPLETED' and old.status is distinct from 'COMPLETED')
execute function private.mark_group_buy_order_refunded();

commit;
