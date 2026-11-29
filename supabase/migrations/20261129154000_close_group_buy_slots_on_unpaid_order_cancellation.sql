begin;

-- A cancelled unpaid order must immediately release its pending group-buy
-- slot. This central trigger also covers payment failure/cancellation webhooks
-- and the 48-hour campaign expiry worker.
create or replace function private.sync_group_buy_cancelled_order()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if new.status::text = 'CANCELLED'
     and old.status::text is distinct from 'CANCELLED' then
    update public.group_buy_orders
    set status = 'CANCELLED'
    where order_id = new.id
      and status = 'PENDING_PAYMENT';
  end if;
  return new;
end;
$function$;

alter function private.sync_group_buy_cancelled_order() owner to postgres;
revoke all on function private.sync_group_buy_cancelled_order()
  from public, anon, authenticated;

drop trigger if exists orders_cancel_pending_group_buy_links on public.orders;
create trigger orders_cancel_pending_group_buy_links
after update of status on public.orders
for each row
when (new.status::text = 'CANCELLED' and old.status::text is distinct from 'CANCELLED')
execute function private.sync_group_buy_cancelled_order();

commit;
