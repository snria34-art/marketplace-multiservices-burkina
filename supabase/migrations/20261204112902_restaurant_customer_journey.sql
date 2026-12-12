-- Restauration : ce qui manquait réellement au client et au restaurant.
--  1. Le restaurant voit les choix du client (et sa note) sur la commande.
--  2. Le client voit ses choix et suppléments dans le panier et le reçu.
--  3. Note pour la cuisine (« sans sel »).
--  4. Horaires d'ouverture : restaurant fermé = pas de commande.
--  5. Plat du jour avec nombre de portions.
--  6. « Commander à nouveau ».

alter table public.cart_items add column if not exists kitchen_note text
  check (kitchen_note is null or length(kitchen_note) <= 200);
alter table public.order_items add column if not exists kitchen_note text
  check (kitchen_note is null or length(kitchen_note) <= 200);
alter table public.restaurant_profiles add column if not exists opens_at time;
alter table public.restaurant_profiles add column if not exists closes_at time;
alter table public.restaurant_profiles add column if not exists closed_days smallint[] not null default '{}';
alter table public.restaurant_menu_items add column if not exists is_dish_of_day boolean not null default false;
alter table public.restaurant_menu_items add column if not exists daily_limit integer
  check (daily_limit is null or daily_limit between 1 and 1000);

-- ---------------------------------------------------------------- Note pour la cuisine
create or replace function public.set_cart_item_note(p_cart_item_id uuid, p_note text)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  update public.cart_items ci set kitchen_note = nullif(left(trim(coalesce(p_note, '')), 200), '')
    from public.carts c
   where ci.id = p_cart_item_id and c.id = ci.cart_id and c.customer_id = (select auth.uid()) and c.status = 'ACTIVE';
  if not found then raise exception 'cart_item_not_found'; end if;
end;
$$;
revoke all on function public.set_cart_item_note(uuid, text) from public, anon;
grant execute on function public.set_cart_item_note(uuid, text) to authenticated;

-- La note suit la ligne du panier jusqu'à la commande.
create or replace function private.copy_kitchen_note()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  if new.kitchen_note is null then
    select ci.kitchen_note into new.kitchen_note
      from public.order_groups og
      join public.orders o on o.id = og.order_id
      join public.carts c on c.customer_id = o.customer_id and c.status = 'ACTIVE'
      join public.cart_items ci on ci.cart_id = c.id and ci.product_id = new.product_id
       and coalesce(ci.variant_id, '00000000-0000-0000-0000-000000000000'::uuid)
           = coalesce(new.variant_id, '00000000-0000-0000-0000-000000000000'::uuid)
     where og.id = new.order_group_id
     limit 1;
  end if;
  return new;
end;
$$;
drop trigger if exists trg_copy_kitchen_note on public.order_items;
create trigger trg_copy_kitchen_note before insert on public.order_items
  for each row execute function private.copy_kitchen_note();

-- ---------------------------------------------------------------- Détails du panier (choix + suppléments)
create or replace function public.cart_restaurant_details(p_cart_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare v_user uuid := (select auth.uid());
begin
  perform private.require_active_account();
  if not exists (select 1 from public.carts where id = p_cart_id and customer_id = v_user) then
    raise exception 'cart_not_owned';
  end if;
  return coalesce((select jsonb_object_agg(ci.id::text, jsonb_build_object(
      'choices', (select coalesce(jsonb_agg(op.name order by g.sort_order, op.sort_order), '[]'::jsonb)
                  from jsonb_each(coalesce(ci.restaurant_selections, '{}'::jsonb)) s(group_id, ids)
                  join public.restaurant_menu_item_option_groups g on g.id::text = s.group_id
                  cross join lateral jsonb_array_elements_text(s.ids) x(option_id)
                  join public.restaurant_menu_item_options op on op.id::text = x.option_id and op.option_group_id = g.id),
      'extra_per_unit', (select coalesce(sum(op.price_delta), 0)
                  from jsonb_each(coalesce(ci.restaurant_selections, '{}'::jsonb)) s(group_id, ids)
                  cross join lateral jsonb_array_elements_text(s.ids) x(option_id)
                  join public.restaurant_menu_item_options op on op.id::text = x.option_id and op.active),
      'note', ci.kitchen_note,
      'restaurant', ci.restaurant_menu_item_id is not null))
    from public.cart_items ci where ci.cart_id = p_cart_id), '{}'::jsonb);
end;
$$;
revoke all on function public.cart_restaurant_details(uuid) from public, anon;
grant execute on function public.cart_restaurant_details(uuid) to authenticated;

-- ---------------------------------------------------------------- Reçu (client, vendeur, équipe) : choix + note
do $$
declare v_def text; v_new text;
begin
  v_def := pg_get_functiondef('public.order_receipt(uuid)'::regprocedure);
  if position('kitchen_note' in v_def) = 0 then
    v_new := replace(v_def, $a$'total', oi.total_price)$a$,
      $b$'total', oi.total_price,
                    'choices', (select string_agg(c ->> 'option_name', ', ')
                                from jsonb_array_elements(coalesce(oi.restaurant_customizations, '[]'::jsonb)) c),
                    'note', oi.kitchen_note)$b$);
    if v_new = v_def then raise exception 'patch order_receipt: motif introuvable'; end if;
    execute v_new;
  end if;
  v_def := pg_get_functiondef('public.agent_orders'::regproc);
  if position('kitchen_note' in v_def) = 0 then
    v_new := replace(v_def, $a$'total', case when v_amounts then oi.total_price end)$a$,
      $b$'total', case when v_amounts then oi.total_price end,
                          'choices', (select string_agg(c ->> 'option_name', ', ')
                                      from jsonb_array_elements(coalesce(oi.restaurant_customizations, '[]'::jsonb)) c),
                          'note', oi.kitchen_note)$b$);
    if v_new = v_def then raise exception 'patch agent_orders: motif introuvable'; end if;
    execute v_new;
  end if;
end;
$$;

-- ---------------------------------------------------------------- Horaires
create or replace function private.restaurant_is_open(p_restaurant_id uuid)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select case
    when rp.opens_at is null or rp.closes_at is null then
      not (extract(dow from now() at time zone 'Africa/Ouagadougou')::smallint = any(rp.closed_days))
    else
      not (extract(dow from now() at time zone 'Africa/Ouagadougou')::smallint = any(rp.closed_days))
      and case when rp.opens_at <= rp.closes_at
               then (now() at time zone 'Africa/Ouagadougou')::time between rp.opens_at and rp.closes_at
               else (now() at time zone 'Africa/Ouagadougou')::time >= rp.opens_at
                    or (now() at time zone 'Africa/Ouagadougou')::time <= rp.closes_at end
  end
  from public.restaurant_profiles rp where rp.id = p_restaurant_id;
$$;
revoke all on function private.restaurant_is_open(uuid) from public, anon, authenticated;

create or replace function public.seller_set_restaurant_hours(p_opens_at time, p_closes_at time, p_closed_days smallint[] default '{}')
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare v_restaurant uuid := private.my_restaurant_id();
begin
  perform private.require_active_account();
  if v_restaurant is null then raise exception 'restaurant_required' using errcode = '42501'; end if;
  if (p_opens_at is null) <> (p_closes_at is null) then raise exception 'invalid_hours'; end if;
  if exists (select 1 from unnest(coalesce(p_closed_days, '{}')) d where d not between 0 and 6) then
    raise exception 'invalid_days';
  end if;
  update public.restaurant_profiles set opens_at = p_opens_at, closes_at = p_closes_at,
         closed_days = coalesce(p_closed_days, '{}')
   where id = v_restaurant;
end;
$$;
revoke all on function public.seller_set_restaurant_hours(time, time, smallint[]) from public, anon;
grant execute on function public.seller_set_restaurant_hours(time, time, smallint[]) to authenticated;

-- ---------------------------------------------------------------- Plat du jour
create or replace function private.dish_sold_today(p_menu_item_id uuid)
returns integer
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select coalesce(sum(oi.quantity), 0)::int
  from public.order_items oi
  join public.order_groups og on og.id = oi.order_group_id
  join public.orders o on o.id = og.order_id
  where oi.restaurant_menu_item_id = p_menu_item_id
    and o.status not in ('CANCELLED', 'REFUNDED')
    and oi.created_at >= ((now() at time zone 'Africa/Ouagadougou')::date::timestamp at time zone 'Africa/Ouagadougou');
$$;
revoke all on function private.dish_sold_today(uuid) from public, anon, authenticated;

create or replace function public.seller_set_dish_of_day(p_menu_item_id uuid, p_on boolean, p_daily_limit integer default null)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare v_restaurant uuid := private.my_restaurant_id();
begin
  perform private.require_active_account();
  if v_restaurant is null then raise exception 'restaurant_required' using errcode = '42501'; end if;
  update public.restaurant_menu_items mi set is_dish_of_day = coalesce(p_on, false), daily_limit = p_daily_limit
    from public.restaurant_menus m
   where mi.id = p_menu_item_id and m.id = mi.menu_id and m.restaurant_id = v_restaurant;
  if not found then raise exception 'menu_item_not_owned' using errcode = '42501'; end if;
end;
$$;
revoke all on function public.seller_set_dish_of_day(uuid, boolean, integer) from public, anon;
grant execute on function public.seller_set_dish_of_day(uuid, boolean, integer) to authenticated;

-- Accueil : plats du jour des restaurants ouverts.
create or replace function public.dishes_of_day(p_limit integer default 12)
returns setof public.products
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select p.* from public.restaurant_menu_items mi
  join public.restaurant_menus m on m.id = mi.menu_id and m.active
  join public.products p on p.id = mi.product_id and p.status = 'ACTIVE'::public.product_status
  where mi.is_dish_of_day and mi.active and private.restaurant_is_open(m.restaurant_id)
    and (mi.daily_limit is null or private.dish_sold_today(mi.id) < mi.daily_limit)
  limit least(greatest(coalesce(p_limit, 12), 1), 40);
$$;
revoke all on function public.dishes_of_day(integer) from public;
grant execute on function public.dishes_of_day(integer) to anon, authenticated;

-- Fiche du plat : ouvert ?, horaires, plat du jour, portions restantes.
do $$
declare v_def text; v_new text;
begin
  v_def := pg_get_functiondef('public.restaurant_dish(uuid)'::regprocedure);
  if position('is_open' in v_def) = 0 then
    v_new := replace(v_def, $a$'delivery_available', rp.delivery_available,$a$,
      $b$'delivery_available', rp.delivery_available,
    'is_open', private.restaurant_is_open(rp.id),
    'opens_at', to_char(rp.opens_at, 'HH24"h"MI'), 'closes_at', to_char(rp.closes_at, 'HH24"h"MI'),
    'dish_of_day', mi.is_dish_of_day,
    'portions_left', case when mi.daily_limit is null then null
                          else greatest(mi.daily_limit - private.dish_sold_today(mi.id), 0) end,$b$);
    if v_new = v_def then raise exception 'patch restaurant_dish: motif introuvable'; end if;
    execute v_new;
  end if;
  v_def := pg_get_functiondef('public.seller_restaurant_overview()'::regprocedure);
  if position('is_dish_of_day' in v_def) = 0 then
    v_new := replace(v_def, $a$'id', mi.id, 'product_id', mi.product_id, 'name', mi.name, 'price', mi.price, 'active', mi.active,$a$,
      $b$'id', mi.id, 'product_id', mi.product_id, 'name', mi.name, 'price', mi.price, 'active', mi.active,
                    'is_dish_of_day', mi.is_dish_of_day, 'daily_limit', mi.daily_limit,
                    'sold_today', private.dish_sold_today(mi.id),$b$);
    if v_new = v_def then raise exception 'patch seller_restaurant_overview: motif introuvable'; end if;
    execute v_new;
  end if;
  -- Ajout au panier : restaurant ouvert et portions disponibles.
  v_def := pg_get_functiondef('public.add_restaurant_menu_item_to_cart(uuid,integer,jsonb)'::regprocedure);
  if position('restaurant_closed' in v_def) = 0 then
    v_new := replace(v_def, $a$  perform public.quote_restaurant_menu_item(p_menu_item_id, p_selections);$a$,
      $b$  if not coalesce((select private.restaurant_is_open(m.restaurant_id)
                     from public.restaurant_menu_items mi join public.restaurant_menus m on m.id = mi.menu_id
                     where mi.id = p_menu_item_id), true) then
    raise exception 'restaurant_closed';
  end if;
  if exists (select 1 from public.restaurant_menu_items mi where mi.id = p_menu_item_id and mi.daily_limit is not null
             and private.dish_sold_today(mi.id) + p_quantity > mi.daily_limit) then
    raise exception 'daily_limit_reached';
  end if;

  perform public.quote_restaurant_menu_item(p_menu_item_id, p_selections);$b$);
    if v_new = v_def then raise exception 'patch add_restaurant_menu_item_to_cart: motif introuvable'; end if;
    execute v_new;
  end if;
end;
$$;

-- ---------------------------------------------------------------- Commander à nouveau
create or replace function public.reorder(p_order_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := (select auth.uid());
  it record;
  v_added integer := 0;
  v_skipped integer := 0;
  v_selections jsonb;
begin
  perform private.require_active_account();
  if not exists (select 1 from public.orders where id = p_order_id and customer_id = v_user) then
    raise exception 'order_not_owned' using errcode = '42501';
  end if;
  for it in select oi.* from public.order_items oi join public.order_groups og on og.id = oi.order_group_id
            where og.order_id = p_order_id loop
    begin
      if it.restaurant_menu_item_id is not null then
        select coalesce(jsonb_object_agg(g, ids), '{}'::jsonb) into v_selections
          from (select c ->> 'group_id' g, jsonb_agg(c ->> 'option_id') ids
                from jsonb_array_elements(coalesce(it.restaurant_customizations, '[]'::jsonb)) c group by 1) x;
        perform public.add_restaurant_menu_item_to_cart(it.restaurant_menu_item_id, it.quantity, v_selections);
      else
        perform public.add_to_cart(it.product_id, it.quantity, it.variant_id);
      end if;
      v_added := v_added + 1;
    exception when others then
      v_skipped := v_skipped + 1;
    end;
  end loop;
  return jsonb_build_object('added', v_added, 'skipped', v_skipped);
end;
$$;
revoke all on function public.reorder(uuid) from public, anon;
grant execute on function public.reorder(uuid) to authenticated;
