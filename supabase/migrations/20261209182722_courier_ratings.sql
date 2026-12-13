-- Note du livreur : le client note la livraison (1 à 5), le livreur voit sa moyenne.
create table public.courier_ratings (
  package_id uuid primary key references public.order_packages(id),
  courier_id uuid not null references auth.users(id),
  customer_id uuid not null references auth.users(id),
  stars smallint not null check (stars between 1 and 5),
  comment text check (comment is null or length(comment) <= 300),
  created_at timestamptz not null default now()
);
create index courier_ratings_courier_idx on public.courier_ratings(courier_id);
create index courier_ratings_customer_idx on public.courier_ratings(customer_id);
alter table public.courier_ratings enable row level security;
create policy courier_ratings_read on public.courier_ratings for select to authenticated using (customer_id = (select auth.uid()) or courier_id = (select auth.uid()) or private.is_admin());

create or replace function public.order_rateable_packages(p_order_id uuid)
returns table(package_id uuid, courier_name text, rated boolean)
language plpgsql stable security definer set search_path = 'pg_catalog','public' as $$
begin
  perform private.require_active_account();
  return query
    select op.id, coalesce(nullif(pr.display_name,''), nullif(pr.first_name,''), 'Livreur'), (cr.package_id is not null)
    from public.orders o
    join public.order_groups og on og.order_id = o.id
    join public.order_packages op on op.order_group_id = og.id and op.delivered_at is not null
    join public.delivery_assignments da on da.package_id = op.id and da.status = 'DELIVERED'
    left join public.profiles pr on pr.id = da.courier_id
    left join public.courier_ratings cr on cr.package_id = op.id
    where o.id = p_order_id and o.customer_id = (select auth.uid());
end $$;

create or replace function public.rate_courier(p_package_id uuid, p_stars integer, p_comment text default null) returns void
language plpgsql security definer set search_path = 'pg_catalog','public' as $$
declare v_user uuid := (select auth.uid()); v_courier uuid;
begin
  perform private.require_active_account();
  if p_stars is null or p_stars < 1 or p_stars > 5 then raise exception 'invalid_stars'; end if;
  select da.courier_id into v_courier
  from public.order_packages op
  join public.order_groups og on og.id = op.order_group_id
  join public.orders o on o.id = og.order_id and o.customer_id = v_user
  join public.delivery_assignments da on da.package_id = op.id and da.status = 'DELIVERED'
  where op.id = p_package_id and op.delivered_at is not null
  limit 1;
  if v_courier is null then raise exception 'package_not_rateable'; end if;
  insert into public.courier_ratings(package_id, courier_id, customer_id, stars, comment)
  values (p_package_id, v_courier, v_user, p_stars, left(nullif(trim(coalesce(p_comment,'')),''), 300))
  on conflict (package_id) do nothing;
  if not found then raise exception 'already_rated'; end if;
end $$;

create or replace function public.courier_my_rating()
returns table(average numeric, total integer)
language plpgsql stable security definer set search_path = 'pg_catalog','public' as $$
begin
  perform private.require_active_account();
  if not private.has_role('COURIER'::public.user_role) then raise exception 'courier_role_required' using errcode = '42501'; end if;
  return query select round(avg(stars)::numeric, 1), count(*)::integer from public.courier_ratings where courier_id = (select auth.uid());
end $$;
revoke all on function public.order_rateable_packages(uuid) from public, anon;
revoke all on function public.rate_courier(uuid,integer,text) from public, anon;
revoke all on function public.courier_my_rating() from public, anon;
grant execute on function public.order_rateable_packages(uuid) to authenticated;
grant execute on function public.rate_courier(uuid,integer,text) to authenticated;
grant execute on function public.courier_my_rating() to authenticated;
