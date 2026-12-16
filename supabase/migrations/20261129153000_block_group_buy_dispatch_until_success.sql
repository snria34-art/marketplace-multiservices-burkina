begin;

create or replace function private.guard_group_buy_dispatch()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_order_id uuid;
  v_next_status text;
begin
  v_next_status := new.status::text;

  if tg_table_name = 'orders' then
    if v_next_status not in (
      'PREPARING','READY_FOR_PICKUP','PARTIALLY_FULFILLED','IN_TRANSIT','DELIVERED'
    ) then
      return new;
    end if;
    v_order_id := new.id;
  elsif tg_table_name = 'order_groups' then
    if v_next_status not in (
      'PREPARING','READY_FOR_PICKUP','ASSIGNED','ACCEPTED',
      'PICKED_UP','IN_TRANSIT','DELIVERED'
    ) then
      return new;
    end if;
    v_order_id := new.order_id;
  elsif tg_table_name = 'order_packages' then
    if v_next_status not in (
      'READY_FOR_PICKUP','ASSIGNED','ACCEPTED','PICKED_UP','IN_TRANSIT','DELIVERED'
    ) then
      return new;
    end if;
    select og.order_id into v_order_id
    from public.order_groups og
    where og.id = new.order_group_id;
  elsif tg_table_name = 'delivery_assignments' then
    if v_next_status not in (
      'ASSIGNED','ACCEPTED','READY_FOR_PICKUP','PICKED_UP','IN_TRANSIT','DELIVERED'
    ) then
      return new;
    end if;
    select og.order_id into v_order_id
    from public.order_packages op
    join public.order_groups og on og.id = op.order_group_id
    where op.id = new.package_id;
  else
    return new;
  end if;

  if v_order_id is null then
    return new;
  end if;

  if exists (
    select 1
    from public.group_buy_orders gbo
    join public.group_buys gb on gb.id = gbo.group_buy_id
    where gbo.order_id = v_order_id
      and (
        gbo.status <> 'PAID'
        or gb.status <> 'SUCCESS'
      )
  ) then
    raise exception 'group_buy_waiting_for_four_paid_buyers'
      using errcode = '55000';
  end if;

  return new;
end;
$function$;

alter function private.guard_group_buy_dispatch() owner to postgres;
revoke all on function private.guard_group_buy_dispatch()
  from public, anon, authenticated;

drop trigger if exists guard_group_buy_order_dispatch on public.orders;
create trigger guard_group_buy_order_dispatch
before update of status on public.orders
for each row
execute function private.guard_group_buy_dispatch();

drop trigger if exists guard_group_buy_group_dispatch on public.order_groups;
create trigger guard_group_buy_group_dispatch
before update of status on public.order_groups
for each row
execute function private.guard_group_buy_dispatch();

drop trigger if exists guard_group_buy_package_dispatch on public.order_packages;
create trigger guard_group_buy_package_dispatch
before insert or update on public.order_packages
for each row
execute function private.guard_group_buy_dispatch();

drop trigger if exists guard_group_buy_assignment_dispatch on public.delivery_assignments;
create trigger guard_group_buy_assignment_dispatch
before insert or update on public.delivery_assignments
for each row
execute function private.guard_group_buy_dispatch();

commit;
