-- Restauration : choix d'ingrédients avec photos (comme la maquette du
-- propriétaire) et « épuisé aujourd'hui » géré par le restaurant.

alter table public.restaurant_menu_item_options add column if not exists image_url text;
alter table public.restaurant_menu_item_options add column if not exists sold_out boolean not null default false;

-- Photos des ingrédients : bucket public, chaque vendeur écrit dans son dossier.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('restaurant-media', 'restaurant-media', true, 2097152, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do update set public = true, file_size_limit = 2097152,
  allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp'];

drop policy if exists restaurant_media_read on storage.objects;
create policy restaurant_media_read on storage.objects for select to anon, authenticated
  using (bucket_id = 'restaurant-media');
drop policy if exists restaurant_media_seller_insert on storage.objects;
create policy restaurant_media_seller_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'restaurant-media'
              and (storage.foldername(name))[1] = private.owned_seller_id((select auth.uid()))::text);
drop policy if exists restaurant_media_seller_update on storage.objects;
create policy restaurant_media_seller_update on storage.objects for update to authenticated
  using (bucket_id = 'restaurant-media'
         and (storage.foldername(name))[1] = private.owned_seller_id((select auth.uid()))::text)
  with check (bucket_id = 'restaurant-media'
              and (storage.foldername(name))[1] = private.owned_seller_id((select auth.uid()))::text);
drop policy if exists restaurant_media_seller_delete on storage.objects;
create policy restaurant_media_seller_delete on storage.objects for delete to authenticated
  using (bucket_id = 'restaurant-media'
         and (storage.foldername(name))[1] = private.owned_seller_id((select auth.uid()))::text);

do $$
declare v_def text; v_new text;
begin
  -- 1. Enregistrement d'un groupe : photo (stockage de la plateforme uniquement) et épuisé.
  v_def := pg_get_functiondef('public.save_restaurant_item_option_group(uuid,text,text,integer,integer,jsonb,uuid)'::regprocedure);
  if position('image_url' in v_def) = 0 then
    v_new := replace(v_def,
      $a$    insert into public.restaurant_menu_item_options(
      option_group_id, name, price_delta, sort_order
    ) values (v_group_id, v_name, v_delta, v_count);$a$,
      $b$    if nullif(v_option->>'image_url', '') is not null
       and (v_option->>'image_url') !~ '^https://[a-z0-9]+\.supabase\.co/storage/v1/object/public/restaurant-media/' then
      raise exception 'invalid_option_image';
    end if;
    insert into public.restaurant_menu_item_options(
      option_group_id, name, price_delta, sort_order, image_url, sold_out
    ) values (v_group_id, v_name, v_delta, v_count, nullif(v_option->>'image_url', ''),
              coalesce((v_option->>'sold_out')::boolean, false));$b$);
    if v_new = v_def then raise exception 'patch save_restaurant_item_option_group: motif introuvable'; end if;
    execute v_new;
  end if;

  -- 2. Prix et validation : une option épuisée ne peut pas être choisie.
  v_def := pg_get_functiondef('public.quote_restaurant_menu_item'::regproc);
  if position('sold_out' in v_def) = 0 then
    v_new := replace(v_def, 'and o.active = true', 'and o.active = true and not o.sold_out');
    if v_new = v_def then raise exception 'patch quote_restaurant_menu_item: motif introuvable'; end if;
    execute v_new;
  end if;

  -- 3. Fiche du plat (client) et vue du restaurant (vendeur) : photo + épuisé.
  v_def := pg_get_functiondef('public.restaurant_dish(uuid)'::regprocedure);
  if position('image_url' in v_def) = 0 then
    v_new := replace(v_def, $a$'id', o.id, 'name', o.name, 'price_delta', o.price_delta)$a$,
      $b$'id', o.id, 'name', o.name, 'price_delta', o.price_delta, 'image_url', o.image_url, 'sold_out', o.sold_out)$b$);
    if v_new = v_def then raise exception 'patch restaurant_dish: motif introuvable'; end if;
    execute v_new;
  end if;
  v_def := pg_get_functiondef('public.seller_restaurant_overview()'::regprocedure);
  if position('image_url' in v_def) = 0 then
    v_new := replace(v_def, $a$'id', o.id, 'name', o.name, 'price_delta', o.price_delta)$a$,
      $b$'id', o.id, 'name', o.name, 'price_delta', o.price_delta, 'image_url', o.image_url, 'sold_out', o.sold_out)$b$);
    if v_new = v_def then raise exception 'patch seller_restaurant_overview: motif introuvable'; end if;
    execute v_new;
  end if;
end;
$$;

-- « Plus de poisson aujourd'hui » : épuisé / disponible pour TOUS les plats
-- du restaurant qui proposent cet ingrédient.
create or replace function public.seller_set_ingredient_sold_out(p_name text, p_sold_out boolean)
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_restaurant uuid := private.my_restaurant_id();
  v_n integer;
begin
  perform private.require_active_account();
  if v_restaurant is null then raise exception 'restaurant_required' using errcode = '42501'; end if;
  update public.restaurant_menu_item_options o set sold_out = coalesce(p_sold_out, false)
    from public.restaurant_menu_item_option_groups g
    join public.restaurant_menu_items mi on mi.id = g.menu_item_id
    join public.restaurant_menus m on m.id = mi.menu_id
   where o.option_group_id = g.id and m.restaurant_id = v_restaurant
     and lower(trim(o.name)) = lower(trim(p_name));
  get diagnostics v_n = row_count;
  return v_n;
end;
$$;
revoke all on function public.seller_set_ingredient_sold_out(text, boolean) from public, anon;
grant execute on function public.seller_set_ingredient_sold_out(text, boolean) to authenticated;
