-- Restaurants : commande de plats avec ingrédients, et heure de livraison.
--  1. Heure de livraison souhaitée (« vers 12 h au bureau ») : posée sur le
--     panier avant le paiement, recopiée sur la commande à sa création.
--  2. Espace restaurant : le vendeur crée son restaurant, ses menus, ses
--     plats (liés à un de ses produits) et les ingrédients de chaque plat
--     (« Viande : Sans / Avec / Beaucoup », « Piment : Pas de / Un peu /
--     Beaucoup »…). Les options utilisent les tables et le calcul de prix
--     déjà en place (save_restaurant_item_option_group, quote, panier).
--  3. Fiche plat pour le client : restaurant_dish(produit).

-- ---------------------------------------------------------------- 1. Heure de livraison
alter table public.carts add column if not exists requested_delivery_at timestamptz;
alter table public.orders add column if not exists requested_delivery_at timestamptz;

create or replace function public.set_cart_delivery_time(p_at timestamptz)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := (select auth.uid());
begin
  if v_user is null then raise exception 'not_authenticated'; end if;
  perform private.require_active_account();
  -- Au plus tôt dans 20 minutes, au plus tard dans 7 jours.
  if p_at is not null and (p_at < now() + interval '20 minutes' or p_at > now() + interval '7 days') then
    raise exception 'invalid_delivery_time';
  end if;
  update public.carts set requested_delivery_at = p_at, updated_at = now()
   where customer_id = v_user and status = 'ACTIVE';
end;
$$;
revoke all on function public.set_cart_delivery_time(timestamptz) from public, anon;
grant execute on function public.set_cart_delivery_time(timestamptz) to authenticated;

create or replace function private.copy_requested_delivery_time()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  if new.requested_delivery_at is null then
    select c.requested_delivery_at into new.requested_delivery_at
    from public.carts c
    where c.customer_id = new.customer_id and c.status = 'ACTIVE'
      and c.requested_delivery_at > now()
    order by c.updated_at desc
    limit 1;
  end if;
  return new;
end;
$$;
revoke all on function private.copy_requested_delivery_time() from public, anon, authenticated;
drop trigger if exists trg_copy_requested_delivery_time on public.orders;
create trigger trg_copy_requested_delivery_time
  before insert on public.orders
  for each row execute function private.copy_requested_delivery_time();

-- ---------------------------------------------------------------- 2. Espace restaurant
create or replace function private.my_restaurant_id()
returns uuid
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select rp.id from public.restaurant_profiles rp
  join public.shops s on s.id = rp.shop_id
  join public.sellers se on se.id = s.seller_id
  where se.user_id = (select auth.uid())
  order by rp.created_at
  limit 1;
$$;
revoke all on function private.my_restaurant_id() from public, anon;
grant execute on function private.my_restaurant_id() to authenticated;

-- Crée (ou met à jour) le restaurant d'une de mes boutiques.
create or replace function public.seller_save_restaurant(
  p_shop_id uuid,
  p_preparation_time_min integer default 30,
  p_delivery_available boolean default true,
  p_restaurant_type text default 'TRADITIONAL'
)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_id uuid;
begin
  perform private.require_active_account();
  if not coalesce(private.is_my_shop(p_shop_id), false) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if p_preparation_time_min is null or p_preparation_time_min not between 5 and 240 then
    raise exception 'invalid_preparation_time';
  end if;
  insert into public.restaurant_profiles(shop_id, preparation_time_min, delivery_available, restaurant_type)
  values (p_shop_id, p_preparation_time_min, coalesce(p_delivery_available, true),
          coalesce(nullif(upper(trim(p_restaurant_type)), ''), 'TRADITIONAL'))
  on conflict (shop_id) do update set
    preparation_time_min = excluded.preparation_time_min,
    delivery_available = excluded.delivery_available,
    restaurant_type = excluded.restaurant_type
  returning id into v_id;
  return v_id;
end;
$$;
revoke all on function public.seller_save_restaurant(uuid, integer, boolean, text) from public, anon;
grant execute on function public.seller_save_restaurant(uuid, integer, boolean, text) to authenticated;

create or replace function public.seller_save_menu(
  p_name text,
  p_description text default null,
  p_menu_id uuid default null,
  p_active boolean default true
)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_restaurant uuid := private.my_restaurant_id();
  v_id uuid;
begin
  perform private.require_active_account();
  if v_restaurant is null then raise exception 'restaurant_required'; end if;
  if length(trim(coalesce(p_name, ''))) not between 1 and 80 then raise exception 'invalid_menu_name'; end if;
  if p_menu_id is null then
    insert into public.restaurant_menus(restaurant_id, name, description, active, sort_order)
    values (v_restaurant, trim(p_name), nullif(trim(coalesce(p_description, '')), ''), coalesce(p_active, true),
            coalesce((select max(sort_order) + 1 from public.restaurant_menus where restaurant_id = v_restaurant), 0))
    returning id into v_id;
  else
    update public.restaurant_menus
       set name = trim(p_name), description = nullif(trim(coalesce(p_description, '')), ''),
           active = coalesce(p_active, true)
     where id = p_menu_id and restaurant_id = v_restaurant
    returning id into v_id;
    if v_id is null then raise exception 'menu_not_found'; end if;
  end if;
  return v_id;
end;
$$;
revoke all on function public.seller_save_menu(text, text, uuid, boolean) from public, anon;
grant execute on function public.seller_save_menu(text, text, uuid, boolean) to authenticated;

-- Un plat = un produit de la boutique du restaurant (prix, photos, avis).
create or replace function public.seller_save_menu_item(
  p_menu_id uuid,
  p_product_id uuid,
  p_item_id uuid default null,
  p_active boolean default true
)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_restaurant uuid := private.my_restaurant_id();
  v_product record;
  v_id uuid;
begin
  perform private.require_active_account();
  if v_restaurant is null then raise exception 'restaurant_required'; end if;
  if not exists (select 1 from public.restaurant_menus where id = p_menu_id and restaurant_id = v_restaurant) then
    raise exception 'menu_not_found';
  end if;
  select p.id, p.name, p.description, p.price into v_product
  from public.products p
  join public.restaurant_profiles rp on rp.shop_id = p.shop_id
  where p.id = p_product_id and rp.id = v_restaurant;
  if not found then raise exception 'product_not_in_restaurant_shop'; end if;
  if p_item_id is null then
    select id into v_id from public.restaurant_menu_items where menu_id = p_menu_id and product_id = p_product_id;
  else
    v_id := p_item_id;
  end if;
  if v_id is null then
    insert into public.restaurant_menu_items(menu_id, product_id, name, description, price, active, sort_order)
    values (p_menu_id, v_product.id, v_product.name, v_product.description, v_product.price, coalesce(p_active, true),
            coalesce((select max(sort_order) + 1 from public.restaurant_menu_items where menu_id = p_menu_id), 0))
    returning id into v_id;
  else
    update public.restaurant_menu_items mi
       set menu_id = p_menu_id, product_id = v_product.id, name = v_product.name,
           description = v_product.description, price = v_product.price, active = coalesce(p_active, true)
     where mi.id = v_id
       and exists (select 1 from public.restaurant_menus m where m.id = mi.menu_id and m.restaurant_id = v_restaurant)
    returning mi.id into v_id;
    if v_id is null then raise exception 'menu_item_not_found'; end if;
  end if;
  return v_id;
end;
$$;
revoke all on function public.seller_save_menu_item(uuid, uuid, uuid, boolean) from public, anon;
grant execute on function public.seller_save_menu_item(uuid, uuid, uuid, boolean) to authenticated;

-- Retire (désactive) un groupe d'ingrédients d'un de mes plats.
create or replace function public.seller_disable_option_group(p_group_id uuid)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_restaurant uuid := private.my_restaurant_id();
begin
  perform private.require_active_account();
  update public.restaurant_menu_item_option_groups g set active = false, updated_at = now()
   where g.id = p_group_id
     and exists (select 1 from public.restaurant_menu_items mi
                 join public.restaurant_menus m on m.id = mi.menu_id
                 where mi.id = g.menu_item_id and m.restaurant_id = v_restaurant);
  if not found then raise exception 'option_group_not_found'; end if;
end;
$$;
revoke all on function public.seller_disable_option_group(uuid) from public, anon;
grant execute on function public.seller_disable_option_group(uuid) to authenticated;

-- Vue d'ensemble pour l'espace restaurant du vendeur.
create or replace function public.seller_restaurant_overview()
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  v_restaurant uuid := private.my_restaurant_id();
begin
  perform private.require_active_account();
  return jsonb_build_object(
    'restaurant', (select to_jsonb(r) - 'created_at' from public.restaurant_profiles r where r.id = v_restaurant),
    'shops', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name) order by s.created_at), '[]'::jsonb)
              from public.shops s join public.sellers se on se.id = s.seller_id
              where se.user_id = (select auth.uid())),
    'products', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'price', p.price, 'status', p.status) order by p.name), '[]'::jsonb)
                 from public.products p join public.restaurant_profiles rp on rp.shop_id = p.shop_id
                 where rp.id = v_restaurant),
    'menus', (select coalesce(jsonb_agg(jsonb_build_object(
                'id', m.id, 'name', m.name, 'description', m.description, 'active', m.active,
                'items', (select coalesce(jsonb_agg(jsonb_build_object(
                    'id', mi.id, 'product_id', mi.product_id, 'name', mi.name, 'price', mi.price, 'active', mi.active,
                    'groups', (select coalesce(jsonb_agg(jsonb_build_object(
                        'id', g.id, 'name', g.name, 'selection_type', g.selection_type,
                        'min', g.min_selections, 'max', g.max_selections,
                        'options', (select coalesce(jsonb_agg(jsonb_build_object(
                            'id', o.id, 'name', o.name, 'price_delta', o.price_delta) order by o.sort_order), '[]'::jsonb)
                          from public.restaurant_menu_item_options o where o.option_group_id = g.id and o.active))
                      order by g.sort_order, g.created_at), '[]'::jsonb)
                      from public.restaurant_menu_item_option_groups g where g.menu_item_id = mi.id and g.active))
                  order by mi.sort_order), '[]'::jsonb)
                  from public.restaurant_menu_items mi where mi.menu_id = m.id))
              order by m.sort_order), '[]'::jsonb)
              from public.restaurant_menus m where m.restaurant_id = v_restaurant)
  );
end;
$$;
revoke all on function public.seller_restaurant_overview() from public, anon;
grant execute on function public.seller_restaurant_overview() to authenticated;

-- ---------------------------------------------------------------- 3. Fiche plat (client)
-- Si le produit est un plat de restaurant : le plat, son temps de préparation
-- et ses ingrédients au choix. Sinon : null (fiche produit classique).
create or replace function public.restaurant_dish(p_product_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select jsonb_build_object(
    'menu_item_id', mi.id,
    'menu_name', m.name,
    'name', mi.name,
    'preparation_time_min', rp.preparation_time_min,
    'delivery_available', rp.delivery_available,
    'groups', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', g.id, 'name', g.name, 'selection_type', g.selection_type,
        'min', g.min_selections, 'max', g.max_selections,
        'options', (select coalesce(jsonb_agg(jsonb_build_object(
            'id', o.id, 'name', o.name, 'price_delta', o.price_delta) order by o.sort_order), '[]'::jsonb)
          from public.restaurant_menu_item_options o where o.option_group_id = g.id and o.active))
      order by g.sort_order, g.created_at), '[]'::jsonb)
      from public.restaurant_menu_item_option_groups g where g.menu_item_id = mi.id and g.active)
  )
  from public.restaurant_menu_items mi
  join public.restaurant_menus m on m.id = mi.menu_id
  join public.restaurant_profiles rp on rp.id = m.restaurant_id
  join public.products p on p.id = mi.product_id
  where mi.product_id = p_product_id and mi.active and m.active
    and p.status = 'ACTIVE'::public.product_status
  order by mi.sort_order
  limit 1;
$$;
revoke all on function public.restaurant_dish(uuid) from public;
grant execute on function public.restaurant_dish(uuid) to anon, authenticated;
