-- Reglages de secours (maintenance, pause des commandes), frais de livraison a fixer
-- plus tard, journal des erreurs de l'App avec alerte, photos d'adresse pour le livreur.

-- 1) Etat de l'App : lisible par tous, modifiable par le proprietaire seulement.
create or replace function public.get_app_status()
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare v jsonb;
begin
  select value into v from public.platform_settings where key = 'app_status';
  v := coalesce(v, '{}'::jsonb);
  return jsonb_build_object(
    'maintenance', coalesce((v ->> 'maintenance')::boolean, false),
    'checkout_paused', coalesce((v ->> 'checkout_paused')::boolean, false),
    'message', coalesce(v ->> 'message', '')
  );
end;
$$;
revoke all on function public.get_app_status() from public;
grant execute on function public.get_app_status() to anon, authenticated;

create or replace function public.owner_set_app_status(
  p_maintenance boolean,
  p_checkout_paused boolean,
  p_message text
) returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  if not private.is_owner() then
    raise exception 'owner_only';
  end if;
  insert into public.platform_settings(key, value, updated_by, updated_at)
  values ('app_status',
          jsonb_build_object(
            'maintenance', coalesce(p_maintenance, false),
            'checkout_paused', coalesce(p_checkout_paused, false),
            'message', left(coalesce(p_message, ''), 300)),
          (select auth.uid()), now())
  on conflict (key) do update
    set value = excluded.value, updated_by = excluded.updated_by, updated_at = now();
  return public.get_app_status();
end;
$$;
revoke all on function public.owner_set_app_status(boolean, boolean, text) from public, anon;
grant execute on function public.owner_set_app_status(boolean, boolean, text) to authenticated;

-- 2) Pause des nouvelles commandes (le catalogue reste consultable).
create or replace function private.block_orders_when_paused()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare s jsonb := public.get_app_status();
begin
  if new.status::text = 'PENDING_PAYMENT'
     and ((s ->> 'maintenance')::boolean or (s ->> 'checkout_paused')::boolean) then
    raise exception 'checkout_paused';
  end if;
  return new;
end;
$$;
drop trigger if exists orders_block_when_paused on public.orders;
create trigger orders_block_when_paused
  before insert on public.orders
  for each row execute function private.block_orders_when_paused();

-- 3) Frais de livraison : gratuit tant que le proprietaire ne les a pas fixes.
create or replace function public.owner_set_delivery_fee_mode(p_mode text)
returns text
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  if not private.is_owner() then
    raise exception 'owner_only';
  end if;
  if p_mode not in ('FREE', 'RULES') then
    raise exception 'invalid_mode';
  end if;
  insert into public.platform_settings(key, value, updated_by, updated_at)
  values ('delivery_fee_mode', jsonb_build_object('mode', p_mode), (select auth.uid()), now())
  on conflict (key) do update
    set value = excluded.value, updated_by = excluded.updated_by, updated_at = now();
  return p_mode;
end;
$$;
revoke all on function public.owner_set_delivery_fee_mode(text) from public, anon;
grant execute on function public.owner_set_delivery_fee_mode(text) to authenticated;

do $$
declare v text; n text; ins text;
begin
  v := pg_get_functiondef('public.calculate_delivery_fee(uuid, jsonb)'::regprocedure);
  if strpos(v, 'delivery_fee_mode') > 0 then return; end if;
  ins := $ins$  if coalesce((select s.value ->> 'mode' from public.platform_settings s where s.key = 'delivery_fee_mode'), 'FREE') = 'FREE' then
    return jsonb_build_object('customer_fee', 0, 'distance_km', round(v_distance, 2),
      'stop_count', greatest(v_stop_count, 1), 'pricing_rule_id', null, 'currency', 'XOF');
  end if;

$ins$;
  n := replace(v, '  select id, base_fee, per_km_fee, per_stop_fee' || chr(10),
                  ins || '  select id, base_fee, per_km_fee, per_stop_fee' || chr(10));
  if n = v then raise exception 'calculate_delivery_fee_patch_failed'; end if;
  execute n;
end $$;

-- 4) Journal des erreurs de l'App.
create table if not exists public.client_error_logs (
  id bigint generated always as identity primary key,
  user_id uuid,
  app_version text,
  platform text,
  route text,
  message text not null,
  stack text,
  created_at timestamptz not null default now()
);
alter table public.client_error_logs enable row level security;
create index if not exists client_error_logs_created_idx on public.client_error_logs (created_at desc);

create or replace function public.log_client_error(
  p_message text,
  p_stack text default null,
  p_route text default null,
  p_app_version text default null,
  p_platform text default null
) returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare v_user uuid := (select auth.uid());
begin
  if coalesce(trim(p_message), '') = '' then return; end if;
  if v_user is not null then
    if (select count(*) from public.client_error_logs
        where user_id = v_user and created_at > now() - interval '10 minutes') >= 30 then
      return;
    end if;
  elsif (select count(*) from public.client_error_logs
         where user_id is null and created_at > now() - interval '1 minute') >= 60 then
    return;
  end if;
  insert into public.client_error_logs(user_id, app_version, platform, route, message, stack)
  values (v_user, left(p_app_version, 40), left(p_platform, 20), left(p_route, 200),
          left(p_message, 500), left(p_stack, 3000));
end;
$$;
revoke all on function public.log_client_error(text, text, text, text, text) from public;
grant execute on function public.log_client_error(text, text, text, text, text) to anon, authenticated;

create or replace function public.admin_recent_client_errors(p_hours integer default 24)
returns table (message text, occurrences bigint, users bigint, last_seen timestamptz,
               route text, app_version text, platform text)
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  if not private.is_admin() then
    raise exception 'admin_only';
  end if;
  return query
  select l.message,
         count(*)::bigint,
         count(distinct l.user_id)::bigint,
         max(l.created_at),
         (array_agg(l.route order by l.created_at desc))[1],
         (array_agg(l.app_version order by l.created_at desc))[1],
         (array_agg(l.platform order by l.created_at desc))[1]
  from public.client_error_logs l
  where l.created_at > now() - make_interval(hours => greatest(1, least(coalesce(p_hours, 24), 168)))
  group by l.message
  order by max(l.created_at) desc
  limit 100;
end;
$$;
revoke all on function public.admin_recent_client_errors(integer) from public, anon;
grant execute on function public.admin_recent_client_errors(integer) to authenticated;

create or replace function private.client_error_alert()
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare n integer;
begin
  select count(*) into n from public.client_error_logs
  where created_at > now() - interval '10 minutes';
  if n >= 15 and not exists (
    select 1 from public.notifications
    where type = 'admin_app_errors' and created_at > now() - interval '1 hour'
  ) then
    insert into public.notifications(user_id, type, title, data)
    select a.user_id, 'admin_app_errors',
           'Alerte : ' || n || ' erreurs dans l''App en 10 minutes',
           jsonb_build_object('count', n)
    from public.admin_users a
    where a.active;
  end if;
  delete from public.client_error_logs where created_at < now() - interval '14 days';
  return n;
end;
$$;
revoke all on function private.client_error_alert() from public, anon, authenticated;

select cron.unschedule('client-error-alert')
where exists (select 1 from cron.job where jobname = 'client-error-alert');
select cron.schedule('client-error-alert', '*/10 * * * *', $c$select private.client_error_alert()$c$);

-- 5) Photos d'adresse visibles par le livreur de la course en cours seulement.
create or replace function private.courier_can_read_address_photo(p_name text)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select exists (
    select 1
    from public.delivery_assignments da
    join public.order_packages op on op.id = da.package_id
    join public.order_groups og on og.id = op.order_group_id
    join public.orders o on o.id = og.order_id
    where da.courier_id = (select auth.uid())
      and da.status::text in ('ASSIGNED', 'ACCEPTED', 'READY_FOR_PICKUP', 'PICKED_UP', 'IN_TRANSIT')
      and o.customer_id::text = split_part(p_name, '/', 1)
  );
$$;
revoke all on function private.courier_can_read_address_photo(text) from public, anon;
grant execute on function private.courier_can_read_address_photo(text) to authenticated;

drop policy if exists address_media_courier_read on storage.objects;
create policy address_media_courier_read on storage.objects
  for select to authenticated
  using (
    bucket_id = 'address-media'
    and (select private.courier_can_read_address_photo(name))
  );

create or replace function public.courier_package_address_photos(p_package_id uuid)
returns text[]
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := (select auth.uid());
  v_customer uuid;
  v_line text;
  v_paths text[];
begin
  select o.customer_id, o.delivery_address ->> 'address_line'
    into v_customer, v_line
  from public.delivery_assignments da
  join public.order_packages op on op.id = da.package_id
  join public.order_groups og on og.id = op.order_group_id
  join public.orders o on o.id = og.order_id
  where da.package_id = p_package_id
    and da.courier_id = v_user
    and da.status::text in ('ASSIGNED', 'ACCEPTED', 'READY_FOR_PICKUP', 'PICKED_UP', 'IN_TRANSIT')
  limit 1;
  if v_customer is null then
    return '{}';
  end if;
  select coalesce(array_agg(p), '{}') into v_paths
  from (
    select unnest(a.photo_paths) p
    from public.delivery_addresses a
    where a.customer_id = v_customer
      and lower(trim(coalesce(a.address_line, ''))) = lower(trim(coalesce(v_line, '')))
    limit 3
  ) x;
  return v_paths;
end;
$$;
revoke all on function public.courier_package_address_photos(uuid) from public, anon;
grant execute on function public.courier_package_address_photos(uuid) to authenticated;

-- 6) Raison d'annulation visible par le client.
create or replace function public.my_order_cancel_reason(p_order_id uuid)
returns text
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare r text;
begin
  if not exists (select 1 from public.orders
                 where id = p_order_id and customer_id = (select auth.uid())) then
    return null;
  end if;
  select case
           when e.metadata ->> 'reason' = 'expired_after_24h' then 'EXPIRED'
           when e.metadata ->> 'actor_type' = 'CUSTOMER' then 'CUSTOMER'
           else 'OTHER'
         end
    into r
  from public.order_events e
  where e.order_id = p_order_id and e.status::text = 'CANCELLED'
  order by e.created_at desc
  limit 1;
  return r;
end;
$$;
revoke all on function public.my_order_cancel_reason(uuid) from public, anon;
grant execute on function public.my_order_cancel_reason(uuid) to authenticated;
