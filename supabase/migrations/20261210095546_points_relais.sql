-- Points relais : le client retire son colis chez un commerçant partenaire avec son code de livraison.
-- Le livreur dépose le colis au relais ; le relais le remet contre le code du client.
-- Aucun nom ni téléphone de client n'est jamais montré au relais. Fonction coupée tant que
-- l'interrupteur « pickup_points » est désactivé.

alter table public.pickup_points
  add column if not exists operator_user_id uuid references auth.users(id) on delete set null,
  add column if not exists city text,
  add column if not exists opening_hours text;
create index if not exists pickup_points_operator_idx on public.pickup_points(operator_user_id) where operator_user_id is not null;

alter table public.order_packages
  add column if not exists pickup_point_id uuid references public.pickup_points(id) on delete set null,
  add column if not exists relay_received_at timestamptz,
  add column if not exists relay_collected_at timestamptz;
create index if not exists order_packages_pickup_point_idx on public.order_packages(pickup_point_id) where pickup_point_id is not null;

create or replace function private.pickup_points_enabled()
returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select enabled from public.feature_flags where key = 'pickup_points'), false);
$$;

-- Liste publique des relais actifs.
create or replace function public.list_pickup_points(p_city text default null)
returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select case when not private.pickup_points_enabled() then '[]'::jsonb else coalesce((
    select jsonb_agg(jsonb_build_object('id', id, 'name', name, 'address', address, 'city', city,
             'opening_hours', opening_hours, 'latitude', latitude, 'longitude', longitude) order by city, name)
    from public.pickup_points
    where active and (p_city is null or lower(city) = lower(p_city))), '[]'::jsonb) end;
$$;
revoke all on function public.list_pickup_points(text) from public;
grant execute on function public.list_pickup_points(text) to anon, authenticated;

-- Le propriétaire crée ou modifie un relais et désigne son responsable.
create or replace function public.owner_upsert_pickup_point(
  p_id uuid, p_name text, p_address text, p_city text, p_latitude double precision,
  p_longitude double precision, p_opening_hours text, p_operator_user_id uuid, p_active boolean)
returns uuid language plpgsql security definer set search_path = pg_catalog, public as $$
declare v_id uuid;
begin
  perform private.require_active_account();
  if not private.is_owner() then raise exception 'owner_only' using errcode = '42501'; end if;
  if length(trim(coalesce(p_name, ''))) < 2 then raise exception 'name_required'; end if;
  if p_id is null then
    insert into public.pickup_points(name, address, city, latitude, longitude, opening_hours, operator_user_id, active)
    values (trim(p_name), nullif(trim(coalesce(p_address,'')), ''), nullif(trim(coalesce(p_city,'')), ''),
            p_latitude, p_longitude, nullif(trim(coalesce(p_opening_hours,'')), ''), p_operator_user_id, coalesce(p_active, true))
    returning id into v_id;
  else
    update public.pickup_points set name = trim(p_name), address = nullif(trim(coalesce(p_address,'')), ''),
           city = nullif(trim(coalesce(p_city,'')), ''), latitude = p_latitude, longitude = p_longitude,
           opening_hours = nullif(trim(coalesce(p_opening_hours,'')), ''), operator_user_id = p_operator_user_id,
           active = coalesce(p_active, true)
     where id = p_id returning id into v_id;
    if v_id is null then raise exception 'pickup_point_not_found'; end if;
  end if;
  return v_id;
end $$;
revoke all on function public.owner_upsert_pickup_point(uuid, text, text, text, double precision, double precision, text, uuid, boolean) from public, anon;
grant execute on function public.owner_upsert_pickup_point(uuid, text, text, text, double precision, double precision, text, uuid, boolean) to authenticated;

-- Le client choisit un relais pour sa commande (avant la prise en charge par un livreur).
create or replace function public.set_order_pickup_point(p_order_id uuid, p_pickup_point_id uuid)
returns integer language plpgsql security definer set search_path = pg_catalog, public as $$
declare v_user uuid := (select auth.uid()); v_n integer;
begin
  perform private.require_active_account();
  if v_user is null then raise exception 'not_authenticated' using errcode = '42501'; end if;
  if not private.pickup_points_enabled() then raise exception 'pickup_points_disabled'; end if;
  if not exists (select 1 from public.orders where id = p_order_id and customer_id = v_user) then
    raise exception 'order_not_owned';
  end if;
  if p_pickup_point_id is not null and not exists (select 1 from public.pickup_points where id = p_pickup_point_id and active) then
    raise exception 'pickup_point_invalid';
  end if;
  update public.order_packages op set pickup_point_id = p_pickup_point_id, updated_at = now()
   from public.order_groups og
   where og.id = op.order_group_id and og.order_id = p_order_id
     and op.status::text in ('CREATED', 'READY_FOR_PICKUP');
  get diagnostics v_n = row_count;
  return v_n;
end $$;
revoke all on function public.set_order_pickup_point(uuid, uuid) from public, anon;
grant execute on function public.set_order_pickup_point(uuid, uuid) to authenticated;

-- Écran du responsable de relais : colis attendus ou à remettre, sans aucune donnée client.
create or replace function public.my_relay_packages()
returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v_user uuid := (select auth.uid()); v_point public.pickup_points%rowtype;
begin
  perform private.require_active_account();
  select * into v_point from public.pickup_points where operator_user_id = v_user and active limit 1;
  if not found then raise exception 'not_relay_operator' using errcode = '42501'; end if;
  return jsonb_build_object(
    'point', jsonb_build_object('id', v_point.id, 'name', v_point.name, 'address', v_point.address),
    'packages', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', op.id, 'order_ref', public.order_ref(o.order_number), 'shop', sh.name,
        'status', op.status, 'received_at', op.relay_received_at, 'collected_at', op.relay_collected_at)
        order by coalesce(op.relay_received_at, op.created_at) desc)
      from public.order_packages op
      join public.order_groups og on og.id = op.order_group_id
      join public.orders o on o.id = og.order_id
      join public.shops sh on sh.id = og.shop_id
      where op.pickup_point_id = v_point.id
        and (op.relay_collected_at is null or op.relay_collected_at > now() - interval '7 days')
        and op.status::text not in ('CANCELLED')), '[]'::jsonb));
end $$;
revoke all on function public.my_relay_packages() from public, anon;
grant execute on function public.my_relay_packages() to authenticated;

-- Le livreur dépose le colis au relais (photo de dépose obligatoire, comme pour une remise).
create or replace function public.courier_drop_at_relay(p_package_id uuid)
returns uuid language plpgsql security definer set search_path = pg_catalog, public as $$
declare v_user uuid := (select auth.uid()); v_customer uuid; v_ref text;
begin
  perform private.require_active_account();
  if not private.has_role('COURIER'::public.user_role) then raise exception 'courier_role_required' using errcode = '42501'; end if;
  if not exists (select 1 from public.order_packages where id = p_package_id and pickup_point_id is not null
                 and status::text = 'IN_TRANSIT' and relay_received_at is null) then
    raise exception 'relay_drop_not_allowed';
  end if;
  if not exists (select 1 from public.delivery_evidence de
                 join public.delivery_assignments da on da.id = de.assignment_id
                 where de.package_id = p_package_id and de.courier_id = v_user and de.evidence_type = 'DELIVERY'
                   and de.media_type = 'IMAGE' and da.courier_id = v_user and da.package_id = p_package_id
                   and da.status::text = 'IN_TRANSIT') then
    raise exception 'delivery_photo_required';
  end if;
  update public.order_packages set relay_received_at = now(), updated_at = now() where id = p_package_id;
  update public.delivery_assignments set status = 'DELIVERED', completed_at = now()
   where package_id = p_package_id and courier_id = v_user and status::text = 'IN_TRANSIT';
  select o.customer_id, public.order_ref(o.order_number) into v_customer, v_ref
    from public.order_packages op join public.order_groups og on og.id = op.order_group_id
    join public.orders o on o.id = og.order_id where op.id = p_package_id;
  insert into public.notifications(user_id, type, title, body, data)
  values (v_customer, 'relay_ready', 'Votre colis est au point relais',
          'Commande ' || v_ref || ' : présentez votre code de livraison au point relais.',
          jsonb_build_object('package_id', p_package_id));
  return p_package_id;
end $$;
revoke all on function public.courier_drop_at_relay(uuid) from public, anon;
grant execute on function public.courier_drop_at_relay(uuid) to authenticated;

-- Le relais remet le colis contre le code de livraison du client.
create or replace function public.relay_hand_over(p_package_id uuid, p_code text)
returns boolean language plpgsql security definer set search_path = pg_catalog, public, extensions as $$
declare v_user uuid := (select auth.uid()); v_hash text;
begin
  perform private.require_active_account();
  if p_code is null or p_code !~ '^[0-9]{6}$' then raise exception 'delivery_code_invalid'; end if;
  select op.delivery_code_hash into v_hash
    from public.order_packages op
    join public.pickup_points pp on pp.id = op.pickup_point_id
   where op.id = p_package_id and pp.operator_user_id = v_user and pp.active
     and op.relay_received_at is not null and op.relay_collected_at is null
     and op.status::text = 'IN_TRANSIT'
   for update of op;
  if not found then raise exception 'relay_hand_over_not_allowed'; end if;
  if not private.check_package_code(p_package_id, 'DELIVERY', p_code, v_hash) then
    return false;
  end if;
  update public.order_packages set status = 'DELIVERED', delivered_at = now(), relay_collected_at = now(), updated_at = now()
   where id = p_package_id;
  insert into public.delivery_events(package_id, actor_id, status, metadata)
  values (p_package_id, v_user, 'DELIVERED', jsonb_build_object('relay_hand_over', true));
  perform public.sync_after_package_delivery(p_package_id);
  return true;
end $$;
revoke all on function public.relay_hand_over(uuid, text) from public, anon;
grant execute on function public.relay_hand_over(uuid, text) to authenticated;

-- Le livreur de la mission voit si son colis doit être déposé dans un relais (nom et adresse seulement).
create or replace function public.courier_package_relay(p_package_id uuid)
returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v_user uuid := (select auth.uid()); v jsonb;
begin
  perform private.require_active_account();
  if not private.has_role('COURIER'::public.user_role) then raise exception 'courier_role_required' using errcode = '42501'; end if;
  select jsonb_build_object('id', pp.id, 'name', pp.name, 'address', pp.address) into v
    from public.order_packages op
    join public.pickup_points pp on pp.id = op.pickup_point_id
    join public.delivery_assignments da on da.package_id = op.id and da.courier_id = v_user
   where op.id = p_package_id
   limit 1;
  return v;
end $$;
revoke all on function public.courier_package_relay(uuid) from public, anon;
grant execute on function public.courier_package_relay(uuid) to authenticated;
