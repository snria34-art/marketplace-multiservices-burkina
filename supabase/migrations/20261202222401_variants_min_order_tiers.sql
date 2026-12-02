-- Achat par variantes (style « grille de conditionnements ») :
--  * variantes avec photo, ordre d'affichage et activation ;
--  * quantité minimum de commande par produit (« 1 boîte minimum ») ;
--  * prix dégressifs optionnels : remise en % selon la quantité totale du produit ;
--  * ajout au panier de plusieurs variantes en une fois ;
--  * le paiement (checkout_cart) applique les paliers et contrôle le minimum.
-- La remise de palier baisse le prix unitaire de la ligne : elle est donc supportée
-- par le vendeur (sa vente brute baisse), pas par la plateforme.

-- 1. Variantes enrichies ------------------------------------------------------
alter table public.product_variants
  add column if not exists image_id uuid references public.product_images(id) on delete set null,
  add column if not exists sort_order integer not null default 0,
  add column if not exists active boolean not null default true;
create index if not exists product_variants_image_id_idx on public.product_variants(image_id);
create index if not exists product_variants_product_sort_idx on public.product_variants(product_id, sort_order);

-- 2. Minimum de commande et paliers ----------------------------------------------
alter table public.products
  add column if not exists min_order_qty integer not null default 1;
alter table public.products drop constraint if exists products_min_order_qty_valid;
alter table public.products add constraint products_min_order_qty_valid
  check (min_order_qty between 1 and 10000);

create table if not exists public.product_price_tiers (
  product_id uuid not null references public.products(id) on delete cascade,
  min_qty integer not null check (min_qty between 2 and 100000),
  discount_percent numeric(5,2) not null check (discount_percent > 0 and discount_percent <= 90),
  primary key (product_id, min_qty)
);
alter table public.product_price_tiers enable row level security;
drop policy if exists product_price_tiers_read on public.product_price_tiers;
create policy product_price_tiers_read on public.product_price_tiers
  for select to anon, authenticated using (true);
revoke insert, update, delete on public.product_price_tiers from anon, authenticated;
grant select on public.product_price_tiers to anon, authenticated;

-- Remise applicable pour une quantité totale donnée.
create or replace function private.tier_discount_for(p_product_id uuid, p_qty integer)
returns numeric
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select coalesce((select t.discount_percent from public.product_price_tiers t
                   where t.product_id = p_product_id and t.min_qty <= p_qty
                   order by t.min_qty desc limit 1), 0);
$$;

-- Prix unitaire après palier, selon la quantité totale du produit dans le panier.
create or replace function private.tiered_unit_price(p_product_id uuid, p_base numeric, p_cart_id uuid)
returns numeric
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select round(p_base * (1 - private.tier_discount_for(p_product_id,
           (select coalesce(sum(ci.quantity),0)::integer from public.cart_items ci
            where ci.cart_id = p_cart_id and ci.product_id = p_product_id)) / 100), 0);
$$;

-- Minimum de commande : chaque produit du panier doit l'atteindre (toutes variantes confondues).
create or replace function private.assert_cart_min_orders(p_cart_id uuid)
returns void
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  r record;
begin
  for r in
    select p.name, p.min_order_qty, sum(ci.quantity)::integer qty
    from public.cart_items ci join public.products p on p.id = ci.product_id
    where ci.cart_id = p_cart_id
    group by p.id, p.name, p.min_order_qty
    having sum(ci.quantity) < p.min_order_qty
  loop
    raise exception 'min_order_not_reached'
      using hint = r.name || ' : minimum ' || r.min_order_qty || ', vous en avez ' || r.qty || '.';
  end loop;
end;
$$;
revoke all on function private.tier_discount_for(uuid, integer) from public, anon, authenticated;
revoke all on function private.tiered_unit_price(uuid, numeric, uuid) from public, anon, authenticated;
revoke all on function private.assert_cart_min_orders(uuid) from public, anon, authenticated;

-- 3. Fiche produit : options d'achat (public) ---------------------------------------
create or replace function public.product_buy_options(p_product_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select case when p.id is null then null else jsonb_build_object(
    'min_order_qty', p.min_order_qty,
    'tiers', coalesce((select jsonb_agg(jsonb_build_object('min_qty', t.min_qty,
                               'discount_percent', t.discount_percent) order by t.min_qty)
                       from public.product_price_tiers t where t.product_id = p.id), '[]'::jsonb),
    'variants', coalesce((select jsonb_agg(jsonb_build_object(
                    'id', v.id, 'name', v.name, 'price', coalesce(v.price, p.price),
                    'image_path', pi.storage_path,
                    'available', greatest(0, coalesce(vi.quantity - vi.reserved_quantity, 0)))
                    order by v.sort_order, v.created_at)
                  from public.product_variants v
                  left join public.product_images pi on pi.id = v.image_id
                  left join public.product_variant_inventory vi on vi.variant_id = v.id
                  where v.product_id = p.id and v.active), '[]'::jsonb))
  end
  from public.products p
  join public.shops s on s.id = p.shop_id
  where p.id = p_product_id
    and p.status = 'ACTIVE'
    and s.status = 'ACTIVE' and s.verification_status = 'VERIFIED';
$$;
revoke all on function public.product_buy_options(uuid) from public;
grant execute on function public.product_buy_options(uuid) to anon, authenticated;

-- 4. Ajout groupé au panier ----------------------------------------------------
-- p_items : [{"variant_id": "...", "quantity": 3}, ...]
create or replace function public.add_variants_to_cart(p_product_id uuid, p_items jsonb)
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_item jsonb;
  v_total integer := 0;
  v_in_cart integer;
  v_min integer;
  v_lines integer := 0;
begin
  perform private.require_active_account();
  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'items_required';
  end if;
  if jsonb_array_length(p_items) > 50 then raise exception 'too_many_items'; end if;

  select min_order_qty into v_min from public.products where id = p_product_id;
  if v_min is null then raise exception 'product_unavailable'; end if;

  for v_item in select value from jsonb_array_elements(p_items) loop
    if coalesce((v_item->>'quantity')::integer, 0) > 0 then
      v_total := v_total + (v_item->>'quantity')::integer;
    end if;
  end loop;

  select coalesce(sum(ci.quantity),0)::integer into v_in_cart
  from public.cart_items ci join public.carts c on c.id = ci.cart_id
  where c.customer_id = (select auth.uid()) and c.status = 'ACTIVE' and ci.product_id = p_product_id;

  if v_total + v_in_cart < v_min then
    raise exception 'min_order_not_reached'
      using hint = 'Minimum ' || v_min || ' pour ce produit.';
  end if;

  for v_item in select value from jsonb_array_elements(p_items) loop
    if coalesce((v_item->>'quantity')::integer, 0) > 0 then
      perform public.add_to_cart(p_product_id, (v_item->>'quantity')::integer,
                                 nullif(v_item->>'variant_id','')::uuid);
      v_lines := v_lines + 1;
    end if;
  end loop;
  return v_lines;
end;
$$;
revoke all on function public.add_variants_to_cart(uuid, jsonb) from public, anon;
grant execute on function public.add_variants_to_cart(uuid, jsonb) to authenticated;

-- 5. Vendeur : variantes, minimum et paliers -------------------------------------------
create or replace function private.assert_product_owner(p_product_id uuid)
returns void
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  if not exists (select 1 from public.products p join public.shops s on s.id = p.shop_id
                 where p.id = p_product_id and s.seller_id = private.owned_seller_id((select auth.uid()))) then
    raise exception 'product_not_owned';
  end if;
end;
$$;
revoke all on function private.assert_product_owner(uuid) from public, anon, authenticated;

create or replace function public.seller_save_variant(
  p_product_id uuid, p_variant_id uuid, p_name text, p_price numeric,
  p_image_id uuid default null, p_sort_order integer default 0,
  p_active boolean default true, p_initial_stock integer default 0)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_id uuid := p_variant_id;
  v_old_price numeric;
begin
  perform private.require_active_account();
  perform private.assert_product_owner(p_product_id);
  if length(trim(coalesce(p_name,''))) < 1 or length(p_name) > 120 then raise exception 'variant_name_invalid'; end if;
  if p_price is not null and p_price < 0 then raise exception 'price_invalid'; end if;
  if p_image_id is not null and not exists (select 1 from public.product_images
                                            where id = p_image_id and product_id = p_product_id) then
    raise exception 'image_not_of_product';
  end if;

  if v_id is null then
    insert into public.product_variants(product_id, name, price, image_id, sort_order, active)
    values (p_product_id, trim(p_name), p_price, p_image_id, coalesce(p_sort_order,0), coalesce(p_active,true))
    returning id into v_id;
    insert into public.product_variant_inventory(variant_id, product_id, quantity, reserved_quantity)
    values (v_id, p_product_id, greatest(coalesce(p_initial_stock,0),0), 0)
    on conflict do nothing;
  else
    select price into v_old_price from public.product_variants
    where id = v_id and product_id = p_product_id for update;
    if not found then raise exception 'invalid_variant'; end if;
    -- Un changement de prix exige le code personnel, comme pour le produit.
    if p_price is distinct from v_old_price then
      perform private.require_recent_code();
    end if;
    update public.product_variants
       set name = trim(p_name), price = p_price, image_id = p_image_id,
           sort_order = coalesce(p_sort_order,0), active = coalesce(p_active,true)
     where id = v_id;
  end if;
  return v_id;
end;
$$;
revoke all on function public.seller_save_variant(uuid, uuid, text, numeric, uuid, integer, boolean, integer) from public, anon;
grant execute on function public.seller_save_variant(uuid, uuid, text, numeric, uuid, integer, boolean, integer) to authenticated;

-- p_tiers : [{"min_qty": 10, "discount_percent": 5}, ...] ; [] supprime les paliers.
create or replace function public.seller_set_sales_rules(
  p_product_id uuid, p_min_order_qty integer, p_tiers jsonb default '[]'::jsonb)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_tier jsonb;
  v_old jsonb;
begin
  perform private.require_active_account();
  perform private.assert_product_owner(p_product_id);
  if p_min_order_qty is null or p_min_order_qty < 1 or p_min_order_qty > 10000 then
    raise exception 'min_order_invalid';
  end if;
  if p_tiers is null or jsonb_typeof(p_tiers) <> 'array' or jsonb_array_length(p_tiers) > 6 then
    raise exception 'tiers_invalid';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object('min_qty', min_qty, 'discount_percent', discount_percent)
                            order by min_qty), '[]'::jsonb)
    into v_old from public.product_price_tiers where product_id = p_product_id;
  -- Les paliers sont des prix : code personnel exigé s'ils changent.
  if (select coalesce(jsonb_agg(jsonb_build_object('min_qty', (t->>'min_qty')::integer,
                     'discount_percent', (t->>'discount_percent')::numeric(5,2))
                     order by (t->>'min_qty')::integer), '[]'::jsonb)
      from jsonb_array_elements(p_tiers) t) is distinct from v_old then
    perform private.require_recent_code();
  end if;

  update public.products set min_order_qty = p_min_order_qty, updated_at = now() where id = p_product_id;
  delete from public.product_price_tiers where product_id = p_product_id;
  for v_tier in select value from jsonb_array_elements(p_tiers) loop
    insert into public.product_price_tiers(product_id, min_qty, discount_percent)
    values (p_product_id, (v_tier->>'min_qty')::integer, (v_tier->>'discount_percent')::numeric);
  end loop;
end;
$$;
revoke all on function public.seller_set_sales_rules(uuid, integer, jsonb) from public, anon;
grant execute on function public.seller_set_sales_rules(uuid, integer, jsonb) to authenticated;

-- Vendeur : lecture de ses variantes (y compris inactives) avec stock.
create or replace function public.seller_product_variants(p_product_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  perform private.assert_product_owner(p_product_id);
  return jsonb_build_object(
    'min_order_qty', (select min_order_qty from public.products where id = p_product_id),
    'tiers', coalesce((select jsonb_agg(jsonb_build_object('min_qty', min_qty,
                       'discount_percent', discount_percent) order by min_qty)
                       from public.product_price_tiers where product_id = p_product_id), '[]'::jsonb),
    'images', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'path', storage_path) order by sort_order)
                        from public.product_images where product_id = p_product_id), '[]'::jsonb),
    'variants', coalesce((select jsonb_agg(jsonb_build_object(
                  'id', v.id, 'name', v.name, 'price', v.price, 'image_id', v.image_id,
                  'sort_order', v.sort_order, 'active', v.active,
                  'stock', vi.quantity, 'reserved', vi.reserved_quantity) order by v.sort_order, v.created_at)
                  from public.product_variants v
                  left join public.product_variant_inventory vi on vi.variant_id = v.id
                  where v.product_id = p_product_id), '[]'::jsonb));
end;
$$;
revoke all on function public.seller_product_variants(uuid) from public, anon;
grant execute on function public.seller_product_variants(uuid) to authenticated;

-- 6. Paiement : paliers et minimum appliqués dans checkout_cart -------------------------------
-- Modification ciblée de la fonction en place (aucune autre logique n'est touchée).
do $patch$
declare
  v_def text := pg_get_functiondef('public.checkout_cart(uuid,jsonb,numeric,text,text)'::regprocedure);
  v_new text;
  v_count integer;
begin
  if strpos(v_def, 'private.tiered_unit_price') > 0 then
    return; -- déjà appliqué
  end if;
  v_count := (length(v_def) - length(replace(v_def, 'coalesce(v_item.variant_price, v_item.price)', '')))
             / length('coalesce(v_item.variant_price, v_item.price)');
  if v_count < 4 then
    raise exception 'checkout_cart_pattern_not_found (%)', v_count;
  end if;
  v_new := replace(v_def, 'coalesce(v_item.variant_price, v_item.price)',
                   'private.tiered_unit_price(v_item.product_id, coalesce(v_item.variant_price, v_item.price), p_cart_id)');
  if strpos(v_new, '  select (public.calculate_delivery_fee(') = 0 then
    raise exception 'checkout_cart_delivery_pattern_not_found';
  end if;
  v_new := replace(v_new, '  select (public.calculate_delivery_fee(',
                   E'  perform private.assert_cart_min_orders(p_cart_id);\n\n  select (public.calculate_delivery_fee(');
  execute v_new;
end
$patch$;
