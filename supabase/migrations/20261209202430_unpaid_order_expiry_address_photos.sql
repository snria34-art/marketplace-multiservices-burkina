-- Commandes non payees : annulation automatique apres 24 h + photos d'adresse.

alter table public.delivery_addresses
  add column if not exists photo_paths text[] not null default '{}';

alter table public.delivery_addresses
  drop constraint if exists delivery_addresses_photo_paths_max3;
alter table public.delivery_addresses
  add constraint delivery_addresses_photo_paths_max3
  check (cardinality(photo_paths) <= 3);

create or replace function private.check_address_photo_paths()
returns trigger
language plpgsql
set search_path = pg_catalog, public
as $$
declare p text;
begin
  foreach p in array coalesce(new.photo_paths, '{}') loop
    if split_part(p, '/', 1) <> new.customer_id::text then
      raise exception 'address_photo_not_owned';
    end if;
  end loop;
  return new;
end;
$$;

drop trigger if exists delivery_addresses_check_photos on public.delivery_addresses;
create trigger delivery_addresses_check_photos
  before insert or update of photo_paths on public.delivery_addresses
  for each row execute function private.check_address_photo_paths();

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('address-media', 'address-media', false, 5242880,
        array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do nothing;

drop policy if exists address_media_owner_insert on storage.objects;
create policy address_media_owner_insert on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'address-media'
    and (storage.foldername(name))[1] = (select auth.uid())::text
    and (select private.is_active_account())
  );

drop policy if exists address_media_owner_read on storage.objects;
create policy address_media_owner_read on storage.objects
  for select to authenticated
  using (
    bucket_id = 'address-media'
    and (storage.foldername(name))[1] = (select auth.uid())::text
    and (select private.is_active_account())
  );

drop policy if exists address_media_owner_delete on storage.objects;
create policy address_media_owner_delete on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'address-media'
    and (storage.foldername(name))[1] = (select auth.uid())::text
    and (select private.is_active_account())
  );

create or replace function public.expire_unpaid_orders()
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  r record;
  n integer := 0;
begin
  for r in
    select o.id, o.customer_id, o.order_number
    from public.orders o
    where o.status = 'PENDING_PAYMENT'
      and o.created_at < now() - interval '24 hours'
      and not exists (
        select 1 from public.payments p
        where p.order_id = o.id
          and (
            p.status::text in ('SUCCEEDED', 'PARTIALLY_REFUNDED', 'REFUNDED')
            or (p.status::text in ('PENDING', 'PROCESSING', 'INITIATED')
                and p.created_at > now() - interval '1 hour')
          )
      )
    order by o.created_at
    limit 200
  loop
    begin
      perform set_config('request.jwt.claim.sub', r.customer_id::text, true);
      perform set_config('request.jwt.claims',
        json_build_object('sub', r.customer_id, 'role', 'authenticated')::text, true);
      perform public.cancel_unpaid_order(r.id);

      update public.order_events
      set metadata = metadata || jsonb_build_object(
            'source', 'expire_unpaid_orders',
            'reason', 'expired_after_24h',
            'actor_type', 'SYSTEM')
      where order_id = r.id
        and metadata ->> 'source' = 'cancel_unpaid_order'
        and created_at > now() - interval '1 minute';

      insert into public.notifications(user_id, type, title, data)
      values (
        r.customer_id,
        'order_expired',
        'Commande ' || r.order_number || ' annulée : non payée sous 24 h',
        jsonb_build_object('order_id', r.id)
      );
      n := n + 1;
    exception when others then
      null;
    end;
  end loop;

  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claims', '', true);
  return n;
end;
$$;

revoke all on function public.expire_unpaid_orders() from public, anon, authenticated;

select cron.unschedule('expire-unpaid-orders')
where exists (select 1 from cron.job where jobname = 'expire-unpaid-orders');
select cron.schedule('expire-unpaid-orders', '*/5 * * * *',
  $c$select public.expire_unpaid_orders()$c$);
