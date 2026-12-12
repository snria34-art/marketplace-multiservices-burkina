-- Vérification « opérationnel » du 4 décembre 2026.
-- Bugs : (1) produit à variantes ajouté au panier sans variante → paiement
-- impossible ; (2) le vendeur n'était pas prévenu d'une commande payée et le
-- client ne l'était pas quand la boutique confirmait / préparait.
-- Ajouts : mode vacances des boutiques, toutes les commandes pour l'admin,
-- gestion des rayons et catégories par l'admin.

-- ---------------------------------------------------------------- 1. Variantes
do $$
declare v_def text; v_new text;
begin
  v_def := pg_get_functiondef('public.add_to_cart(uuid,integer,uuid)'::regprocedure);
  if position('variant_required' in v_def) = 0 then
    v_new := replace(v_def,
      $a$  select public.get_available_variant_stock(p_product_id, p_variant_id)$a$,
      $b$  if p_variant_id is null and exists (select 1 from public.product_variants pv where pv.product_id = p_product_id) then
    raise exception 'variant_required' using errcode = '22023';
  end if;

  select public.get_available_variant_stock(p_product_id, p_variant_id)$b$);
    if v_new = v_def then raise exception 'patch add_to_cart: motif introuvable'; end if;
    execute v_new;
  end if;
end;
$$;

-- ---------------------------------------------------------------- 2. Mode vacances
alter table public.shops add column if not exists vacation_until timestamptz;
alter table public.shops add column if not exists vacation_message text
  check (vacation_message is null or length(vacation_message) <= 200);

create or replace function private.shop_on_vacation(p_shop_id uuid)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select coalesce((select vacation_until > now() from public.shops where id = p_shop_id), false);
$$;
revoke all on function private.shop_on_vacation(uuid) from public, anon, authenticated;

create or replace function public.seller_set_shop_vacation(p_shop_id uuid, p_until timestamptz, p_message text default null)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  if not coalesce(private.is_my_shop(p_shop_id), false) then raise exception 'not_allowed' using errcode = '42501'; end if;
  if p_until is not null and (p_until <= now() or p_until > now() + interval '90 days') then
    raise exception 'invalid_vacation_date';
  end if;
  update public.shops
     set vacation_until = p_until,
         vacation_message = case when p_until is null then null else nullif(trim(coalesce(p_message, '')), '') end,
         updated_at = now()
   where id = p_shop_id;
end;
$$;
revoke all on function public.seller_set_shop_vacation(uuid, timestamptz, text) from public, anon;
grant execute on function public.seller_set_shop_vacation(uuid, timestamptz, text) to authenticated;

-- Panier : on ne peut pas ajouter un produit d'une boutique en vacances.
do $$
declare v_def text; v_new text;
begin
  v_def := pg_get_functiondef('public.add_to_cart(uuid,integer,uuid)'::regprocedure);
  if position('shop_on_vacation' in v_def) = 0 then
    v_new := replace(v_def,
      $a$  if v_unit_price is null then
    raise exception 'product_unavailable' using errcode = 'P0001';
  end if;$a$,
      $b$  if v_unit_price is null then
    raise exception 'product_unavailable' using errcode = 'P0001';
  end if;

  if private.shop_on_vacation((select shop_id from public.products where id = p_product_id)) then
    raise exception 'shop_on_vacation' using errcode = 'P0001';
  end if;$b$);
    if v_new = v_def then raise exception 'patch add_to_cart vacances: motif introuvable'; end if;
    execute v_new;
  end if;
end;
$$;

-- Paiement : refus si une boutique du panier est passée en vacances entre-temps.
create or replace function private.guard_shop_vacation()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  if private.shop_on_vacation(new.shop_id) then
    raise exception 'shop_on_vacation' using errcode = 'P0001';
  end if;
  return new;
end;
$$;
drop trigger if exists trg_guard_shop_vacation on public.order_groups;
create trigger trg_guard_shop_vacation before insert on public.order_groups
  for each row execute function private.guard_shop_vacation();

-- ---------------------------------------------------------------- 3. Notifications de commande
create or replace function private.notify_order_group_status()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_order public.orders%rowtype;
  v_shop text;
  v_seller uuid;
  v_owner uuid;
  v_ref text;
  v_items integer;
  v_title text;
  v_body text;
begin
  if old.status is not distinct from new.status then return new; end if;
  select * into v_order from public.orders where id = new.order_id;
  select sh.name, sh.seller_id, se.user_id into v_shop, v_seller, v_owner
    from public.shops sh join public.sellers se on se.id = sh.seller_id where sh.id = new.shop_id;
  v_ref := public.order_ref(v_order.order_number);

  -- Vendeur et son équipe : nouvelle commande payée à préparer.
  if new.status = 'PAID' then
    select coalesce(sum(quantity), 0) into v_items from public.order_items where order_group_id = new.id;
    insert into public.notifications(user_id, type, title, body, data)
    select u, 'new_order', 'Nouvelle commande à préparer',
           'Commande ' || v_ref || ' · ' || v_items || ' article(s) · '
             || replace(to_char(new.subtotal, 'FM999,999,999'), ',', ' ') || ' FCFA'
             || case when v_order.requested_delivery_at is not null
                     then ' · à livrer vers ' || to_char(v_order.requested_delivery_at at time zone 'Africa/Ouagadougou', 'DD/MM HH24"h"MI')
                     else '' end,
           jsonb_build_object('order_id', new.order_id, 'order_group_id', new.id, 'seller', true)
    from (select v_owner as u
          union
          select st.user_id from public.seller_staff st
           where st.seller_id = v_seller and st.status = 'ACTIVE'
             and st.role_code in ('MANAGER', 'VENDEUR', 'PREPARATEUR')) recipients
    where u is not null;
  end if;

  -- Client : étapes de la boutique (la commande globale reste « payée »).
  v_title := case new.status::text
    when 'CONFIRMED' then 'Commande confirmée par la boutique'
    when 'PREPARING' then 'Commande en préparation'
    when 'READY_FOR_PICKUP' then 'Commande prête, en attente du livreur'
    when 'CANCELLED' then 'Commande annulée par la boutique'
    else null end;
  if v_title is not null then
    v_body := v_shop || ' · commande ' || v_ref
      || case when new.status = 'CANCELLED' then ' · vous serez remboursé(e).' else '' end;
    insert into public.notifications(user_id, type, title, body, data)
    values (v_order.customer_id, 'order_group_' || lower(new.status::text), v_title, v_body,
            jsonb_build_object('order_id', new.order_id, 'order_group_id', new.id));
  end if;
  return new;
exception when others then
  -- Une notification ne doit jamais bloquer une commande.
  return new;
end;
$$;
drop trigger if exists trg_notify_order_group_status on public.order_groups;
create trigger trg_notify_order_group_status after update of status on public.order_groups
  for each row execute function private.notify_order_group_status();

-- Texte en français avec la référence de commande (au lieu de « PAID »).
do $$
declare v_def text; v_new text;
begin
  select pg_get_functiondef(p.oid) into v_def from pg_proc p
   where p.proname = 'notify_order_status' and p.pronamespace = 'private'::regnamespace;
  if position('order_ref(new.order_number)' in v_def) = 0 then
    v_new := replace(v_def,
      $a$v_body := 'Commande ' || left(new.id::text,8) || ' : ' || replace(new.status::text,'_',' ');$a$,
      $b$v_body := 'Commande ' || public.order_ref(new.order_number) || ' · ' || lower(v_title) || '.';$b$);
    if v_new = v_def then raise exception 'patch notify_order_status: motif introuvable'; end if;
    execute v_new;
  end if;
end;
$$;

-- ---------------------------------------------------------------- 4. Admin : toutes les commandes
create or replace function public.admin_orders(p_query text default null, p_status text default null,
                                               p_limit integer default 50, p_offset integer default 0)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  v_q text := nullif(trim(coalesce(p_query, '')), '');
begin
  perform private.require_active_account();
  if not coalesce(private.is_admin(), false) then raise exception 'admin_required' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(x order by (x->>'created_at') desc) from (
    select jsonb_build_object(
      'id', o.id, 'ref', public.order_ref(o.order_number), 'status', o.status, 'total', o.total,
      'created_at', o.created_at, 'requested_delivery_at', o.requested_delivery_at,
      'city', o.delivery_address ->> 'city',
      'customer', coalesce(nullif(pr.display_name, ''), trim(coalesce(pr.first_name, '') || ' ' || coalesce(pr.last_name, ''))),
      'shops', (select string_agg(sh.name || ' (' || og.status || ')', ', ') from public.order_groups og
                join public.shops sh on sh.id = og.shop_id where og.order_id = o.id),
      'paid', exists (select 1 from public.payments pa where pa.order_id = o.id and pa.status = 'SUCCEEDED')) x
    from public.orders o
    left join public.profiles pr on pr.id = o.customer_id
    where (p_status is null or p_status = '' or o.status::text = p_status)
      and (v_q is null
           or public.order_ref(o.order_number) ilike '%' || v_q || '%'
           or o.id::text = v_q
           or pr.display_name ilike '%' || v_q || '%'
           or exists (select 1 from public.order_groups og join public.shops sh on sh.id = og.shop_id
                      where og.order_id = o.id and sh.name ilike '%' || v_q || '%'))
    order by o.created_at desc
    limit least(greatest(coalesce(p_limit, 50), 1), 200) offset greatest(coalesce(p_offset, 0), 0)) s), '[]'::jsonb);
end;
$$;
revoke all on function public.admin_orders(text, text, integer, integer) from public, anon;
grant execute on function public.admin_orders(text, text, integer, integer) to authenticated;

create or replace function public.admin_order_counts()
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  if not coalesce(private.is_admin(), false) then raise exception 'admin_required' using errcode = '42501'; end if;
  return jsonb_build_object(
    'today', (select count(*) from public.orders where created_at >= date_trunc('day', now() at time zone 'Africa/Ouagadougou') at time zone 'Africa/Ouagadougou'),
    'to_prepare', (select count(*) from public.order_groups where status in ('PAID', 'CONFIRMED', 'PREPARING')),
    'waiting_courier', (select count(*) from public.order_groups where status = 'READY_FOR_PICKUP'),
    'in_transit', (select count(*) from public.orders where status = 'IN_TRANSIT'),
    'disputed', (select count(*) from public.orders where status = 'DISPUTED'),
    'unpaid', (select count(*) from public.orders where status = 'PENDING_PAYMENT'));
end;
$$;
revoke all on function public.admin_order_counts() from public, anon;
grant execute on function public.admin_order_counts() to authenticated;

-- ---------------------------------------------------------------- 5. Admin : rayons et catégories
create or replace function private.unique_slug(p_name text, p_table text, p_exclude uuid)
returns text
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  v_base text := trim(both '-' from regexp_replace(private.search_norm(p_name), '[^a-z0-9]+', '-', 'g'));
  v_slug text;
  v_n integer := 1;
  v_taken boolean;
begin
  if v_base = '' then v_base := 'rayon'; end if;
  v_slug := v_base;
  loop
    if p_table = 'category_types' then
      select exists (select 1 from public.category_types where slug = v_slug and id is distinct from p_exclude) into v_taken;
    else
      select exists (select 1 from public.categories where slug = v_slug and id is distinct from p_exclude) into v_taken;
    end if;
    exit when not v_taken;
    v_n := v_n + 1;
    v_slug := v_base || '-' || v_n;
  end loop;
  return v_slug;
end;
$$;
revoke all on function private.unique_slug(text, text, uuid) from public, anon, authenticated;

create or replace function public.admin_save_category_type(p_name text, p_sort_order integer default null,
                                                           p_active boolean default true, p_id uuid default null)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare v_id uuid; v_name text := trim(coalesce(p_name, ''));
begin
  perform private.require_active_account();
  if not coalesce(private.is_admin(), false) then raise exception 'admin_required' using errcode = '42501'; end if;
  if length(v_name) not between 2 and 40 then raise exception 'invalid_name'; end if;
  if exists (select 1 from public.category_types where lower(name) = lower(v_name) and id is distinct from p_id) then
    raise exception 'name_taken';
  end if;
  if p_id is null then
    insert into public.category_types(name, slug, is_active, sort_order)
    values (v_name, private.unique_slug(v_name, 'category_types', null), coalesce(p_active, true),
            coalesce(p_sort_order, (select coalesce(max(sort_order), 0) + 10 from public.category_types)))
    returning id into v_id;
  else
    update public.category_types set name = v_name, is_active = coalesce(p_active, is_active),
           sort_order = coalesce(p_sort_order, sort_order)
     where id = p_id returning id into v_id;
    if v_id is null then raise exception 'not_found'; end if;
  end if;
  return v_id;
end;
$$;
revoke all on function public.admin_save_category_type(text, integer, boolean, uuid) from public, anon;
grant execute on function public.admin_save_category_type(text, integer, boolean, uuid) to authenticated;

create or replace function public.admin_save_category(p_type_id uuid, p_name text, p_sort_order integer default null,
                                                      p_active boolean default true, p_id uuid default null)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare v_id uuid; v_name text := trim(coalesce(p_name, ''));
begin
  perform private.require_active_account();
  if not coalesce(private.is_admin(), false) then raise exception 'admin_required' using errcode = '42501'; end if;
  if length(v_name) not between 2 and 60 then raise exception 'invalid_name'; end if;
  if not exists (select 1 from public.category_types where id = p_type_id) then raise exception 'type_not_found'; end if;
  if p_id is null then
    insert into public.categories(category_type_id, name, slug, is_active, sort_order)
    values (p_type_id, v_name, private.unique_slug(v_name, 'categories', null), coalesce(p_active, true),
            coalesce(p_sort_order, (select coalesce(max(sort_order), 0) + 10 from public.categories where category_type_id = p_type_id)))
    returning id into v_id;
  else
    update public.categories set category_type_id = p_type_id, name = v_name,
           is_active = coalesce(p_active, is_active), sort_order = coalesce(p_sort_order, sort_order), updated_at = now()
     where id = p_id returning id into v_id;
    if v_id is null then raise exception 'not_found'; end if;
  end if;
  return v_id;
end;
$$;
revoke all on function public.admin_save_category(uuid, text, integer, boolean, uuid) from public, anon;
grant execute on function public.admin_save_category(uuid, text, integer, boolean, uuid) to authenticated;

-- Liste complète pour l'admin (y compris masqués) avec nombre de produits.
create or replace function public.admin_category_tree()
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  if not coalesce(private.is_admin(), false) then raise exception 'admin_required' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object(
      'id', t.id, 'name', t.name, 'is_active', t.is_active, 'sort_order', t.sort_order,
      'categories', coalesce((select jsonb_agg(jsonb_build_object(
          'id', c.id, 'name', c.name, 'is_active', c.is_active, 'sort_order', c.sort_order,
          'products', (select count(*) from public.products p where p.category_id = c.id))
          order by c.sort_order, c.name)
        from public.categories c where c.category_type_id = t.id), '[]'::jsonb))
      order by t.sort_order, t.name)
    from public.category_types t), '[]'::jsonb);
end;
$$;
revoke all on function public.admin_category_tree() from public, anon;
grant execute on function public.admin_category_tree() to authenticated;
