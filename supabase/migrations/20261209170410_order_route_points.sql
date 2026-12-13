-- Points du trajet d'une commande pour l'acheteur : boutique et adresse de livraison.
create or replace function public.order_route_points(p_order_id uuid)
returns table (shop_name text, shop_latitude double precision, shop_longitude double precision,
               dest_latitude double precision, dest_longitude double precision)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_lat double precision;
  v_lng double precision;
begin
  perform private.require_active_account();
  select nullif(o.delivery_address->>'latitude','')::double precision,
         nullif(o.delivery_address->>'longitude','')::double precision
    into v_lat, v_lng
  from public.orders o
  where o.id = p_order_id and o.customer_id = auth.uid();
  if not found then
    raise exception 'order_not_found';
  end if;
  return query
    select sh.name,
           case when sh.location is null then null else public.st_y(sh.location::public.geometry) end,
           case when sh.location is null then null else public.st_x(sh.location::public.geometry) end,
           v_lat, v_lng
    from public.order_groups og
    join public.shops sh on sh.id = og.shop_id
    where og.order_id = p_order_id;
end $$;

revoke all on function public.order_route_points(uuid) from public, anon;
grant execute on function public.order_route_points(uuid) to authenticated;
