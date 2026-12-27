-- Poids gardé dans les commandes et les ventes en caisse (27 déc. 2026).
-- Viande, poisson, volaille, fruits et légumes sont vendus au poids
-- (products.weight_grams = poids d'une part). Jusqu'ici, le poids se perdait
-- une fois la commande passée : le client, le vendeur et la caisse ne voyaient
-- qu'un nombre. On le recopie maintenant sur chaque ligne, au moment de la
-- vente, pour qu'il reste exact même si le vendeur change le poids ensuite.
begin;

-- 1. Colonnes ---------------------------------------------------------------------
alter table public.order_items
  add column if not exists weight_grams integer;
alter table public.order_items
  drop constraint if exists order_items_weight_grams_check;
alter table public.order_items
  add constraint order_items_weight_grams_check
  check (weight_grams is null or weight_grams between 1 and 2000000);
comment on column public.order_items.weight_grams is
  'Poids d''une part (g) pour un article vendu au poids, recopié à la commande ; null sinon.';

alter table public.counter_sale_items
  add column if not exists weight_grams integer;
alter table public.counter_sale_items
  drop constraint if exists counter_sale_items_weight_grams_check;
alter table public.counter_sale_items
  add constraint counter_sale_items_weight_grams_check
  check (weight_grams is null or weight_grams between 1 and 2000000);
comment on column public.counter_sale_items.weight_grams is
  'Poids d''une part (g) pour un article vendu au poids, recopié à la vente ; null sinon.';

-- 2. Poids d'une part, seulement pour un article vendu au kilo ----------------------
-- Même règle que l'app (isSoldByWeight) : viande, poisson, volaille, et toute
-- catégorie à poids exact (fruits, légumes…), sauf le bétail vendu à la tête.
-- Une ligne avec conditionnement (variante) se vend à l'unité : pas de poids.
create or replace function private.sold_by_weight_grams(p_product_id uuid, p_variant_id uuid)
returns integer
language sql
stable
security definer
set search_path to 'pg_catalog', 'public'
as $function$
  select p.weight_grams
    from public.products p
    left join public.categories c on c.id = p.category_id
   where p.id = p_product_id
     and p_variant_id is null
     and p.weight_grams between 1 and 2000000
     and coalesce(c.slug, '') <> 'agriculture-elevage-et-peche--betail'
     and (c.slug in ('epicerie-et-alimentation--viandes-et-poissons',
                     'agriculture-elevage-et-peche--volaille',
                     'agriculture-elevage-et-peche--peche')
          or coalesce(c.weight_must_be_exact, false));
$function$;
revoke all on function private.sold_by_weight_grams(uuid, uuid) from public, anon, authenticated;

-- 3. Recopie à l'insertion (commandes en ligne et caisse) ---------------------------
create or replace function private.fill_line_weight()
returns trigger
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
begin
  if new.weight_grams is null then
    new.weight_grams := private.sold_by_weight_grams(new.product_id, new.variant_id);
  end if;
  return new;
end;
$function$;
revoke all on function private.fill_line_weight() from public, anon, authenticated;

drop trigger if exists trg_order_items_weight on public.order_items;
create trigger trg_order_items_weight before insert on public.order_items
  for each row execute function private.fill_line_weight();

drop trigger if exists trg_counter_sale_items_weight on public.counter_sale_items;
create trigger trg_counter_sale_items_weight before insert on public.counter_sale_items
  for each row execute function private.fill_line_weight();

-- 4. Anciennes lignes : poids actuel de l'article ----------------------------------
update public.order_items
   set weight_grams = private.sold_by_weight_grams(product_id, variant_id)
 where weight_grams is null
   and private.sold_by_weight_grams(product_id, variant_id) is not null;

update public.counter_sale_items
   set weight_grams = private.sold_by_weight_grams(product_id, variant_id)
 where weight_grams is null
   and private.sold_by_weight_grams(product_id, variant_id) is not null;

-- 5. Reçu d'une commande : le poids de chaque ligne ---------------------------------
-- (Dernière définition : 20261203100747, complétée par 20261204112902.)
create or replace function public.order_receipt(p_order_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := (select auth.uid());
  o public.orders%rowtype;
  v_seller uuid;
  v_full boolean;
begin
  perform private.require_active_account();
  select * into o from public.orders where id = p_order_id;
  if not found then raise exception 'order_not_found'; end if;
  v_full := o.customer_id = v_user or private.is_admin();
  if not v_full then
    v_seller := coalesce(private.owned_seller_id(v_user),
                         (select m.seller_id from private.agent_membership(v_user) m
                          where m.role_code in ('MANAGER','VENDEUR','CAISSIER') and private.agent_day_open(v_user)));
    if v_seller is null or not exists (select 1 from public.order_groups og join public.shops sh on sh.id = og.shop_id
                                       where og.order_id = o.id and sh.seller_id = v_seller) then
      raise exception 'order_not_found';
    end if;
  end if;
  return jsonb_build_object(
    'ref', public.order_ref(o.order_number), 'created_at', o.created_at, 'status', o.status,
    'customer_name', (select coalesce(nullif(display_name,''), trim(coalesce(first_name,'') || ' ' || coalesce(last_name,'')))
                      from public.profiles where id = o.customer_id),
    'city', o.delivery_address->>'city',
    'shops', coalesce((select jsonb_agg(jsonb_build_object(
        'shop_name', sh.name, 'subtotal', og.subtotal, 'discount', og.discount_amount, 'status', og.status,
        'items', (select jsonb_agg(jsonb_build_object('name', oi.product_name, 'quantity', oi.quantity,
                    'unit_price', oi.unit_price, 'total', oi.total_price,
                    'choices', (select string_agg(c ->> 'option_name', ', ')
                                from jsonb_array_elements(coalesce(oi.restaurant_customizations, '[]'::jsonb)) c),
                    'note', oi.kitchen_note,
                    'weight_grams', oi.weight_grams)) from public.order_items oi where oi.order_group_id = og.id))
        order by sh.name)
      from public.order_groups og join public.shops sh on sh.id = og.shop_id
      where og.order_id = o.id and (v_full or sh.seller_id = v_seller)), '[]'::jsonb),
    'subtotal', case when v_full then o.subtotal end,
    'delivery_fee', case when v_full then o.delivery_fee end,
    'discount', case when v_full then o.discount_total end,
    'total', case when v_full then o.total end,
    'payment', (select jsonb_build_object('provider', p.provider, 'status', p.status, 'reference', p.provider_reference,
                                          'paid_at', p.updated_at)
                from public.payments p where p.order_id = o.id and p.status = 'SUCCEEDED'
                order by p.created_at desc limit 1));
end;
$$;
revoke all on function public.order_receipt(uuid) from public, anon;
grant execute on function public.order_receipt(uuid) to authenticated;

-- 6. Commandes vues par les employés : même ajout (motif posé par 20261204112902).
do $patch$
declare v_def text; v_new text;
begin
  v_def := pg_get_functiondef('public.agent_orders'::regproc);
  if position('weight_grams' in v_def) = 0 then
    v_new := replace(v_def, $a$'note', oi.kitchen_note)$a$,
      $b$'note', oi.kitchen_note,
                          'weight_grams', oi.weight_grams)$b$);
    if v_new = v_def then raise exception 'patch agent_orders: motif introuvable'; end if;
    execute v_new;
  end if;
end;
$patch$;

-- 7. Caisse : poids dans le catalogue et sur le reçu --------------------------------
-- (Définitions uniques : 20261203095340.)
create or replace function public.counter_sale_receipt(p_sale_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  c public.counter_sales%rowtype;
  v_seller uuid;
begin
  perform private.require_active_account();
  select * into c from public.counter_sales where id = p_sale_id;
  if not found then raise exception 'sale_not_found'; end if;
  select a.seller_id into v_seller from private.counter_actor() a;
  if v_seller is distinct from c.seller_id then raise exception 'sale_not_found'; end if;
  return jsonb_build_object(
    'id', c.id, 'ref', public.counter_ref(c.sale_number), 'status', c.status,
    'shop_name', (select name from public.shops where id = c.shop_id),
    'shop_phone', (select phone from public.shops where id = c.shop_id),
    'created_at', c.created_at, 'payment_method', c.payment_method,
    'total', c.total, 'amount_received', c.amount_received, 'change_given', c.change_given,
    'sold_by', (select coalesce(nullif(display_name,''), trim(coalesce(first_name,'') || ' ' || coalesce(last_name,'')))
                from public.profiles where id = c.sold_by),
    'void_reason', c.void_reason,
    'items', coalesce((select jsonb_agg(jsonb_build_object('name', i.product_name, 'quantity', i.quantity,
               'unit_price', i.unit_price, 'total', i.total, 'weight_grams', i.weight_grams))
               from public.counter_sale_items i where i.sale_id = c.id), '[]'::jsonb));
end;
$$;
revoke all on function public.counter_sale_receipt(uuid) from public, anon;
grant execute on function public.counter_sale_receipt(uuid) to authenticated;

create or replace function public.counter_catalog(p_shop_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  v_seller uuid;
begin
  perform private.require_active_account();
  select a.seller_id into v_seller from private.counter_actor() a;
  if not exists (select 1 from public.shops where id = p_shop_id and seller_id = v_seller) then
    raise exception 'shop_not_owned';
  end if;
  return coalesce((select jsonb_agg(jsonb_build_object(
      'id', p.id, 'name', p.name, 'price', p.price,
      'available', coalesce(i.quantity - i.reserved_quantity, 0),
      'weight_grams', private.sold_by_weight_grams(p.id, null),
      'variants', coalesce((select jsonb_agg(jsonb_build_object(
          'id', v.id, 'name', v.name, 'price', coalesce(v.price, p.price),
          'available', coalesce(vi.quantity - vi.reserved_quantity, 0)) order by v.sort_order, v.name)
        from public.product_variants v left join public.product_variant_inventory vi on vi.variant_id = v.id
        where v.product_id = p.id and v.active), '[]'::jsonb)) order by p.name)
    from public.products p left join public.inventory i on i.product_id = p.id
    where p.shop_id = p_shop_id and p.status::text not in ('ARCHIVED','REJECTED')), '[]'::jsonb);
end;
$$;
revoke all on function public.counter_catalog(uuid) from public, anon;
grant execute on function public.counter_catalog(uuid) to authenticated;

commit;
