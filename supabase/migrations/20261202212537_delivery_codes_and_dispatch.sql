-- Livraison opérationnelle. Avant : aucun code de retrait n'était jamais créé, le code de
-- livraison ne pouvait pas l'être depuis l'App, et personne ne pouvait affecter un colis
-- à un livreur depuis l'App. Désormais :
--  * paiement confirmé  -> code de livraison à 6 chiffres, détenu par le CLIENT
--    (il le donne au livreur à la remise) ;
--  * sous-commande prête -> code de retrait à 6 chiffres, détenu par le VENDEUR
--    (il le donne au livreur à l'enlèvement) ;
--  * l'admin affecte un colis à un livreur ; un livreur peut aussi prendre une mission
--    disponible (3 missions en cours au maximum).
-- Les codes en clair restent dans le schéma private ; les colis ne gardent que l'empreinte.

create table if not exists private.package_pickup_codes (
  package_id uuid primary key references public.order_packages(id) on delete cascade,
  code text not null,
  created_at timestamptz not null default now()
);
create table if not exists private.order_delivery_codes (
  order_id uuid primary key references public.orders(id) on delete cascade,
  code text not null,
  created_at timestamptz not null default now()
);
alter table private.package_pickup_codes enable row level security;
alter table private.order_delivery_codes enable row level security;
revoke all on private.package_pickup_codes, private.order_delivery_codes from public, anon, authenticated;

create or replace function private.random_six_digits()
returns text
language sql
volatile
set search_path = pg_catalog, extensions
as $$
  select lpad(((('x' || encode(extensions.gen_random_bytes(4), 'hex'))::bit(32)::bigint) % 1000000)::text, 6, '0');
$$;
revoke all on function private.random_six_digits() from public, anon, authenticated;

-- Code de livraison au paiement.
create or replace function private.issue_delivery_code()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, extensions
as $$
declare
  v_code text;
begin
  if new.status = 'PAID' and old.status is distinct from 'PAID' then
    select code into v_code from private.order_delivery_codes where order_id = new.id;
    if v_code is null then
      v_code := private.random_six_digits();
      insert into private.order_delivery_codes(order_id, code) values (new.id, v_code)
      on conflict (order_id) do nothing;
    end if;
    update public.order_packages op
       set delivery_code_hash = encode(extensions.digest(v_code, 'sha256'), 'hex'), updated_at = now()
      from public.order_groups og
     where op.order_group_id = og.id and og.order_id = new.id
       and op.delivery_code_hash is null;
  end if;
  return null;
end;
$$;
revoke all on function private.issue_delivery_code() from public, anon, authenticated;
drop trigger if exists trg_issue_delivery_code on public.orders;
create trigger trg_issue_delivery_code after update of status on public.orders
  for each row execute function private.issue_delivery_code();

-- Code de retrait quand la sous-commande est prête.
create or replace function private.issue_pickup_codes()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, extensions
as $$
declare
  v_pkg record;
  v_code text;
begin
  if new.status = 'READY_FOR_PICKUP' and old.status is distinct from 'READY_FOR_PICKUP' then
    for v_pkg in
      select op.id from public.order_packages op
      where op.order_group_id = new.id and op.pickup_code_hash is null
    loop
      v_code := private.random_six_digits();
      insert into private.package_pickup_codes(package_id, code) values (v_pkg.id, v_code)
      on conflict (package_id) do update set code = excluded.code, created_at = now();
      update public.order_packages
         set pickup_code_hash = encode(extensions.digest(v_code, 'sha256'), 'hex'), updated_at = now()
       where id = v_pkg.id;
    end loop;
  end if;
  return null;
end;
$$;
revoke all on function private.issue_pickup_codes() from public, anon, authenticated;
drop trigger if exists trg_issue_pickup_codes on public.order_groups;
create trigger trg_issue_pickup_codes after update of status on public.order_groups
  for each row execute function private.issue_pickup_codes();

-- Client : son code de livraison (affiché dans le détail de la commande).
create or replace function public.my_order_delivery_code(p_order_id uuid)
returns text
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  if not exists (select 1 from public.orders o
                 where o.id = p_order_id and o.customer_id = (select auth.uid())
                   and o.status in ('PAID','CONFIRMED','PREPARING','READY_FOR_PICKUP',
                                    'IN_TRANSIT','PARTIALLY_FULFILLED')) then
    return null;
  end if;
  return (select code from private.order_delivery_codes where order_id = p_order_id);
end;
$$;
revoke all on function public.my_order_delivery_code(uuid) from public, anon;
grant execute on function public.my_order_delivery_code(uuid) to authenticated;

-- Vendeur / manager / préparateur : colis prêts et leur code de retrait.
create or replace function public.seller_ready_packages()
returns table (
  package_id uuid, order_group_id uuid, order_ref text, shop_name text,
  pickup_code text, courier_assigned boolean, package_status text)
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := (select auth.uid());
  v_seller uuid;
begin
  perform private.require_active_account();
  v_seller := private.owned_seller_id(v_user);
  if v_seller is null then
    select m.seller_id into v_seller from private.agent_membership(v_user) m
    where m.role_code in ('MANAGER','PREPARATEUR','VENDEUR') and private.agent_day_open(v_user);
  end if;
  if v_seller is null then raise exception 'seller_required'; end if;

  return query
    select op.id, og.id, upper(left(og.order_id::text, 8)), sh.name, pc.code,
           exists (select 1 from public.delivery_assignments da
                   where da.package_id = op.id and da.status not in ('CANCELLED','DELIVERED')),
           op.status::text
    from public.order_packages op
    join public.order_groups og on og.id = op.order_group_id
    join public.shops sh on sh.id = og.shop_id and sh.seller_id = v_seller
    left join private.package_pickup_codes pc on pc.package_id = op.id
    where og.status = 'READY_FOR_PICKUP' and op.status in ('CREATED','READY_FOR_PICKUP')
    order by op.created_at;
end;
$$;
revoke all on function public.seller_ready_packages() from public, anon;
grant execute on function public.seller_ready_packages() to authenticated;

-- Admin : livreurs actifs et affectation d'un colis prêt.
create or replace function public.admin_list_couriers()
returns table (courier_id uuid, display_name text, phone text, active_missions integer)
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'not_authorized' using errcode = '42501'; end if;
  return query
    select pr.id, coalesce(pr.display_name, pr.first_name, 'Livreur'), pr.phone,
           (select count(*)::integer from public.delivery_assignments da
            where da.courier_id = pr.id and da.status in ('ASSIGNED','ACCEPTED','PICKED_UP','IN_TRANSIT'))
    from public.profiles pr
    join public.user_roles ur on ur.user_id = pr.id and ur.role = 'COURIER'::public.user_role
    where pr.status = 'ACTIVE'::public.account_status
    order by 4, 2;
end;
$$;
revoke all on function public.admin_list_couriers() from public, anon;
grant execute on function public.admin_list_couriers() to authenticated;

create or replace function public.admin_dispatch_package(p_package_id uuid, p_courier_id uuid)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'not_authorized' using errcode = '42501'; end if;
  if not exists (select 1 from public.order_packages op
                 join public.order_groups og on og.id = op.order_group_id
                 where op.id = p_package_id and og.status = 'READY_FOR_PICKUP') then
    raise exception 'package_not_ready_for_assignment';
  end if;
  return public.assign_package_to_courier(p_package_id, p_courier_id);
end;
$$;
revoke all on function public.admin_dispatch_package(uuid, uuid) from public, anon;
grant execute on function public.admin_dispatch_package(uuid, uuid) to authenticated;

-- Livreur : missions disponibles et prise de mission.
create or replace function public.courier_available_packages()
returns table (package_id uuid, shop_name text, shop_address text, city text,
               delivery_fee numeric, ready_since timestamptz)
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  if not private.has_role('COURIER'::public.user_role) then
    raise exception 'courier_role_required' using errcode = '42501';
  end if;
  return query
    select op.id, sh.name, sh.address, o.delivery_address->>'city', o.delivery_fee, op.updated_at
    from public.order_packages op
    join public.order_groups og on og.id = op.order_group_id and og.status = 'READY_FOR_PICKUP'
    join public.orders o on o.id = og.order_id
    join public.shops sh on sh.id = og.shop_id
    where op.status in ('CREATED','READY_FOR_PICKUP')
      and not exists (select 1 from public.delivery_assignments da
                      where da.package_id = op.id and da.status not in ('CANCELLED','DELIVERED'))
    order by op.updated_at
    limit 50;
end;
$$;
revoke all on function public.courier_available_packages() from public, anon;
grant execute on function public.courier_available_packages() to authenticated;

create or replace function public.courier_claim_package(p_package_id uuid)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := (select auth.uid());
  v_id uuid;
begin
  perform private.require_active_account();
  if not private.has_role('COURIER'::public.user_role) then
    raise exception 'courier_role_required' using errcode = '42501';
  end if;
  if (select count(*) from public.delivery_assignments
      where courier_id = v_user and status in ('ASSIGNED','ACCEPTED','PICKED_UP','IN_TRANSIT')) >= 3 then
    raise exception 'courier_mission_limit_reached';
  end if;
  -- Verrou sur le colis : deux livreurs ne peuvent pas prendre la même mission.
  perform 1 from public.order_packages where id = p_package_id for update;
  if not exists (select 1 from public.order_packages op
                 join public.order_groups og on og.id = op.order_group_id
                 where op.id = p_package_id and og.status = 'READY_FOR_PICKUP') then
    raise exception 'package_not_ready_for_assignment';
  end if;
  v_id := public.assign_package_to_courier(p_package_id, v_user);
  update public.delivery_assignments set status = 'ACCEPTED', accepted_at = now() where id = v_id;
  return v_id;
end;
$$;
revoke all on function public.courier_claim_package(uuid) from public, anon;
grant execute on function public.courier_claim_package(uuid) to authenticated;

-- Admin : colis prêts sans livreur (pour l'affectation).
create or replace function public.admin_unassigned_packages()
returns table (package_id uuid, order_ref text, shop_name text, shop_address text,
               city text, ready_since timestamptz)
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'not_authorized' using errcode = '42501'; end if;
  return query
    select op.id, upper(left(og.order_id::text, 8)), sh.name, sh.address,
           o.delivery_address->>'city', op.updated_at
    from public.order_packages op
    join public.order_groups og on og.id = op.order_group_id and og.status = 'READY_FOR_PICKUP'
    join public.orders o on o.id = og.order_id
    join public.shops sh on sh.id = og.shop_id
    where op.status in ('CREATED','READY_FOR_PICKUP')
      and not exists (select 1 from public.delivery_assignments da
                      where da.package_id = op.id and da.status not in ('CANCELLED','DELIVERED'))
    order by op.updated_at
    limit 200;
end;
$$;
revoke all on function public.admin_unassigned_packages() from public, anon;
grant execute on function public.admin_unassigned_packages() to authenticated;
