-- Livreur : disponible / hors ligne, signalement de livraison impossible,
-- coordonnées dans la liste des missions (distance).
alter table public.courier_applications add column if not exists available boolean not null default true;

create or replace function public.courier_set_available(p_available boolean) returns boolean
language plpgsql security definer set search_path = 'pg_catalog','public' as $$
begin
  perform private.require_active_account();
  if not private.has_role('COURIER'::public.user_role) then raise exception 'courier_role_required' using errcode = '42501'; end if;
  update public.courier_applications set available = p_available, updated_at = now() where user_id = (select auth.uid());
  return p_available;
end $$;

create or replace function public.courier_is_available() returns boolean
language plpgsql stable security definer set search_path = 'pg_catalog','public' as $$
begin
  perform private.require_active_account();
  return coalesce((select ca.available from public.courier_applications ca where ca.user_id = (select auth.uid())), true);
end $$;

drop function public.courier_available_packages();
create function public.courier_available_packages()
returns table(package_id uuid, shop_name text, shop_address text, city text, delivery_fee numeric, ready_since timestamptz,
  shop_latitude double precision, shop_longitude double precision, delivery_latitude double precision, delivery_longitude double precision)
language plpgsql stable security definer set search_path = 'pg_catalog','public' as $$
begin
  perform private.require_active_account();
  if not private.has_role('COURIER'::public.user_role) then raise exception 'courier_role_required' using errcode = '42501'; end if;
  if not coalesce((select ca.available from public.courier_applications ca where ca.user_id = (select auth.uid())), true) then return; end if;
  return query
    select op.id, sh.name, sh.address, o.delivery_address->>'city', o.delivery_fee, op.updated_at,
      case when sh.location is null then null else st_y(sh.location::geometry) end,
      case when sh.location is null then null else st_x(sh.location::geometry) end,
      case when (o.delivery_address->>'latitude') ~ '^-?[0-9]+(\.[0-9]+)?$' then (o.delivery_address->>'latitude')::double precision end,
      case when (o.delivery_address->>'longitude') ~ '^-?[0-9]+(\.[0-9]+)?$' then (o.delivery_address->>'longitude')::double precision end
    from public.order_packages op
    join public.order_groups og on og.id = op.order_group_id and og.status = 'READY_FOR_PICKUP'
    join public.orders o on o.id = og.order_id
    join public.shops sh on sh.id = og.shop_id
    where op.status in ('CREATED','READY_FOR_PICKUP')
      and not exists (select 1 from public.delivery_assignments da where da.package_id = op.id and da.status not in ('CANCELLED','DELIVERED'))
    order by op.updated_at limit 50;
end $$;
revoke all on function public.courier_available_packages() from public, anon;
grant execute on function public.courier_available_packages() to authenticated, service_role;

create table public.delivery_incidents (
  id uuid primary key default gen_random_uuid(),
  package_id uuid not null references public.order_packages(id),
  courier_id uuid not null references auth.users(id),
  reason text not null check (reason in ('CUSTOMER_ABSENT','ADDRESS_NOT_FOUND','CUSTOMER_REFUSED','OTHER')),
  note text check (note is null or length(note) <= 500),
  created_at timestamptz not null default now()
);
create index delivery_incidents_package_idx on public.delivery_incidents(package_id, created_at desc);
create index delivery_incidents_courier_idx on public.delivery_incidents(courier_id);
alter table public.delivery_incidents enable row level security;
create policy delivery_incidents_read on public.delivery_incidents for select to authenticated using (courier_id = (select auth.uid()) or private.is_admin());

create or replace function public.courier_report_delivery_issue(p_package_id uuid, p_reason text, p_note text default null) returns uuid
language plpgsql security definer set search_path = 'pg_catalog','public' as $$
declare
  v_user uuid := (select auth.uid());
  v_id uuid;
  v_customer uuid;
  v_order uuid;
  v_body text;
begin
  perform private.require_active_account();
  if not private.has_role('COURIER'::public.user_role) then raise exception 'courier_role_required' using errcode = '42501'; end if;
  if p_reason not in ('CUSTOMER_ABSENT','ADDRESS_NOT_FOUND','CUSTOMER_REFUSED','OTHER') then raise exception 'invalid_reason'; end if;
  if not exists (select 1 from public.delivery_assignments da where da.package_id = p_package_id and da.courier_id = v_user and da.status in ('ACCEPTED','PICKED_UP','IN_TRANSIT')) then
    raise exception 'active_courier_assignment_required';
  end if;
  if exists (select 1 from public.delivery_incidents i where i.package_id = p_package_id and i.created_at > now() - interval '10 minutes') then
    raise exception 'issue_already_reported';
  end if;
  insert into public.delivery_incidents(package_id, courier_id, reason, note) values (p_package_id, v_user, p_reason, left(nullif(trim(coalesce(p_note,'')),''), 500)) returning id into v_id;
  select o.customer_id, o.id into v_customer, v_order from public.order_packages op join public.order_groups og on og.id = op.order_group_id join public.orders o on o.id = og.order_id where op.id = p_package_id;
  v_body := case p_reason
    when 'CUSTOMER_ABSENT' then 'Le livreur est arrivé mais n''a trouvé personne. Rappelez-le ou contactez le service client.'
    when 'ADDRESS_NOT_FOUND' then 'Le livreur ne trouve pas votre adresse. Rappelez-le pour le guider.'
    when 'CUSTOMER_REFUSED' then 'Le livreur signale que le colis a été refusé. Le service client va vous contacter.'
    else 'Le livreur signale un problème de livraison. Le service client va vous contacter.' end;
  if v_customer is not null then
    insert into public.notifications(user_id, type, title, body, data) values (v_customer, 'delivery_issue', 'Problème de livraison', v_body, jsonb_build_object('order_id', v_order));
  end if;
  insert into public.notifications(user_id, type, title, body, data)
  select au.user_id, 'admin_delivery_issue', 'Livraison impossible', 'Un livreur signale un problème de livraison (' || p_reason || ').', jsonb_build_object('package_id', p_package_id, 'order_id', v_order)
  from public.admin_users au where au.active;
  return v_id;
end $$;
revoke all on function public.courier_report_delivery_issue(uuid,text,text) from public, anon;
grant execute on function public.courier_report_delivery_issue(uuid,text,text) to authenticated;
revoke all on function public.courier_set_available(boolean) from public, anon;
grant execute on function public.courier_set_available(boolean) to authenticated;
revoke all on function public.courier_is_available() from public, anon;
grant execute on function public.courier_is_available() to authenticated;
