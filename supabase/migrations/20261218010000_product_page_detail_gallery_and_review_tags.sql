-- Fiche article « grandes images + description en bas » :
-- 1. images de description (rôle DETAIL, avec légende) séparées des photos du carrousel ;
-- 2. le vendeur peut légender, réordonner et retirer ses images ;
-- 3. étiquettes positives sur les avis (« Bon rapport qualité-prix »…) et
--    résumé public des avis d'une boutique avec le nombre par étiquette ;
-- 4. avis publics d'un produit avec un prénom masqué (« A***a »).

-- ---------------------------------------------------------------------------
-- 1. Rôle DETAIL
-- ---------------------------------------------------------------------------
alter table public.product_images drop constraint if exists product_images_image_role_check;
alter table public.product_images add constraint product_images_image_role_check
  check (image_role = any (array['PRODUCT','PACKAGING','LABEL','DETAIL']::text[]));

create or replace function private.add_seller_product_image(
  p_product_id uuid, p_storage_path text, p_image_role text, p_alt_text text default null)
returns uuid
language plpgsql
security definer
set search_path to ''
as $function$
declare v_uid uuid := (select auth.uid()); v_id uuid; v_seller uuid; v_shop uuid; v_sort integer;
begin
  if v_uid is null or not private.is_active_account() then raise exception 'active_authentication_required'; end if;
  if upper(p_image_role) not in ('PRODUCT','PACKAGING','LABEL','DETAIL') then raise exception 'invalid_image_role'; end if;
  if split_part(coalesce(p_storage_path,''),'/',1)<>'products'
     or split_part(coalesce(p_storage_path,''),'/',2)<>p_product_id::text then raise exception 'invalid_product_media_path'; end if;
  select p.shop_id,sh.seller_id into v_shop,v_seller
  from public.products p join public.shops sh on sh.id=p.shop_id where p.id=p_product_id;
  if v_shop is null or not exists(select 1 from public.sellers s where s.id=v_seller and s.user_id=v_uid) then
    raise exception 'product_not_owned';
  end if;
  if not exists(select 1 from storage.objects o where o.bucket_id='product-media' and o.name=p_storage_path) then
    raise exception 'media_object_missing';
  end if;
  if upper(p_image_role)='DETAIL'
     and (select count(*) from public.product_images where product_id=p_product_id and image_role='DETAIL')>=20 then
    raise exception 'too_many_detail_images';
  end if;
  select coalesce(max(sort_order),0)+1 into v_sort from public.product_images where product_id=p_product_id;
  insert into public.product_images(product_id,storage_path,sort_order,alt_text,image_role)
  values(p_product_id,p_storage_path,v_sort,left(nullif(trim(p_alt_text),''),300),upper(p_image_role))
  returning id into v_id;
  return v_id;
end;
$function$;

-- Le vendeur voit le rôle et la légende de ses images.
create or replace function public.seller_product_variants(p_product_id uuid)
returns jsonb
language plpgsql
stable security definer
set search_path to 'pg_catalog', 'public'
as $function$
begin
  perform private.require_active_account();
  perform private.assert_product_owner(p_product_id);
  return jsonb_build_object(
    'min_order_qty', (select min_order_qty from public.products where id = p_product_id),
    'tiers', coalesce((select jsonb_agg(jsonb_build_object('min_qty', min_qty,
                       'discount_percent', discount_percent) order by min_qty)
                       from public.product_price_tiers where product_id = p_product_id), '[]'::jsonb),
    'images', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'path', storage_path,
                          'role', image_role, 'caption', alt_text, 'sort_order', sort_order)
                          order by sort_order)
                        from public.product_images where product_id = p_product_id), '[]'::jsonb),
    'variants', coalesce((select jsonb_agg(jsonb_build_object(
                  'id', v.id, 'name', v.name, 'price', v.price, 'image_id', v.image_id,
                  'sort_order', v.sort_order, 'active', v.active,
                  'stock', vi.quantity, 'reserved', vi.reserved_quantity) order by v.sort_order, v.created_at)
                  from public.product_variants v
                  left join public.product_variant_inventory vi on vi.variant_id = v.id
                  where v.product_id = p_product_id), '[]'::jsonb));
end;
$function$;

-- ---------------------------------------------------------------------------
-- 2. Gestion des images par le vendeur
-- ---------------------------------------------------------------------------
create or replace function public.seller_set_image_caption(p_image_id uuid, p_caption text)
returns void
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare v_product uuid;
begin
  perform private.require_active_account();
  select product_id into v_product from public.product_images where id = p_image_id;
  if v_product is null then raise exception 'image_not_found'; end if;
  perform private.assert_product_owner(v_product);
  update public.product_images
     set alt_text = left(nullif(trim(coalesce(p_caption, '')), ''), 300)
   where id = p_image_id;
end;
$function$;

-- Monte (-1) ou descend (+1) une image parmi celles du même rôle.
create or replace function public.seller_move_product_image(p_image_id uuid, p_direction integer)
returns void
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare v_img public.product_images; v_other public.product_images;
begin
  perform private.require_active_account();
  select * into v_img from public.product_images where id = p_image_id;
  if v_img.id is null then raise exception 'image_not_found'; end if;
  perform private.assert_product_owner(v_img.product_id);
  if p_direction < 0 then
    select * into v_other from public.product_images
     where product_id = v_img.product_id and image_role = v_img.image_role
       and (sort_order, id) < (v_img.sort_order, v_img.id)
     order by sort_order desc, id desc limit 1;
  else
    select * into v_other from public.product_images
     where product_id = v_img.product_id and image_role = v_img.image_role
       and (sort_order, id) > (v_img.sort_order, v_img.id)
     order by sort_order, id limit 1;
  end if;
  if v_other.id is null then return; end if;
  if v_other.sort_order = v_img.sort_order then
    -- Ordres égaux (anciennes données) : on les sépare d'abord.
    update public.product_images set sort_order = sort_order + 1
     where product_id = v_img.product_id and sort_order >= v_img.sort_order and id <> v_img.id;
    select * into v_other from public.product_images where id = v_other.id;
  end if;
  update public.product_images set sort_order = v_other.sort_order where id = v_img.id;
  update public.product_images set sort_order = v_img.sort_order where id = v_other.id;
end;
$function$;

-- Retire une image ; renvoie son chemin pour que l'app supprime le fichier.
-- Refusé pour la dernière photo du carrousel d'un produit en ligne.
create or replace function public.seller_delete_product_image(p_image_id uuid)
returns text
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare v_img public.product_images; v_status text;
begin
  perform private.require_active_account();
  select * into v_img from public.product_images where id = p_image_id;
  if v_img.id is null then raise exception 'image_not_found'; end if;
  perform private.assert_product_owner(v_img.product_id);
  select status::text into v_status from public.products where id = v_img.product_id;
  if v_img.image_role = 'PRODUCT' and v_status <> 'DRAFT'
     and (select count(*) from public.product_images
           where product_id = v_img.product_id and image_role = 'PRODUCT') <= 1 then
    raise exception 'last_product_photo';
  end if;
  update public.product_variants set image_id = null where image_id = p_image_id;
  delete from public.product_images where id = p_image_id;
  return v_img.storage_path;
end;
$function$;

revoke all on function public.seller_set_image_caption(uuid, text) from public, anon;
revoke all on function public.seller_move_product_image(uuid, integer) from public, anon;
revoke all on function public.seller_delete_product_image(uuid) from public, anon;
grant execute on function public.seller_set_image_caption(uuid, text) to authenticated;
grant execute on function public.seller_move_product_image(uuid, integer) to authenticated;
grant execute on function public.seller_delete_product_image(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- 3. Étiquettes positives des avis
-- ---------------------------------------------------------------------------
alter table public.reviews add column if not exists praise_tags text[] not null default '{}'::text[];
alter table public.reviews drop constraint if exists reviews_praise_tags_check;
alter table public.reviews add constraint reviews_praise_tags_check check (
  cardinality(praise_tags) <= 4 and praise_tags <@ array[
    'GOOD_VALUE','GOOD_QUALITY','EASY_TO_USE','AS_DESCRIBED','FAST_DELIVERY','GOOD_SERVICE','WELL_PACKED'
  ]::text[]);

-- L'auteur ajoute ses étiquettes juste après avoir écrit l'avis (avant modération).
create or replace function public.set_review_praise_tags(p_review_id uuid, p_tags text[])
returns void
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare v_tags text[] := coalesce((select array_agg(distinct t) from unnest(coalesce(p_tags, '{}')) t), '{}');
begin
  perform private.require_active_account();
  if cardinality(v_tags) > 4 or not (v_tags <@ array[
    'GOOD_VALUE','GOOD_QUALITY','EASY_TO_USE','AS_DESCRIBED','FAST_DELIVERY','GOOD_SERVICE','WELL_PACKED'
  ]::text[]) then raise exception 'invalid_praise_tags'; end if;
  update public.reviews set praise_tags = v_tags
   where id = p_review_id and customer_id = (select auth.uid()) and status = 'PENDING';
  if not found then raise exception 'review_not_editable'; end if;
end;
$function$;
revoke all on function public.set_review_praise_tags(uuid, text[]) from public, anon;
grant execute on function public.set_review_praise_tags(uuid, text[]) to authenticated;

-- Avis publiés d'une boutique : nombre, moyenne, nombre par étiquette, articles vendus.
create or replace function public.shop_review_summary(p_shop_id uuid)
returns jsonb
language sql
stable security definer
set search_path to 'pg_catalog', 'public'
as $function$
  select jsonb_build_object(
    'reviews_count', (select count(*) from public.reviews r
                       where r.shop_id = sh.id and r.status = 'PUBLISHED'),
    'rating_avg', (select round(avg(r.rating)::numeric, 1) from public.reviews r
                    where r.shop_id = sh.id and r.status = 'PUBLISHED'),
    'sold_total', (select coalesce(sum(s.sold_total), 0) from public.product_sales_stats s
                    join public.products p on p.id = s.product_id where p.shop_id = sh.id),
    'tags', coalesce((select jsonb_agg(jsonb_build_object('code', t.code, 'count', t.n) order by t.n desc, t.code)
                        from (select tag as code, count(*) n
                                from public.reviews r, unnest(r.praise_tags) tag
                               where r.shop_id = sh.id and r.status = 'PUBLISHED'
                               group by tag) t), '[]'::jsonb))
  from public.shops sh
  where sh.id = p_shop_id and sh.status = 'ACTIVE'::public.shop_status;
$function$;
revoke all on function public.shop_review_summary(uuid) from public;
grant execute on function public.shop_review_summary(uuid) to anon, authenticated;

-- ---------------------------------------------------------------------------
-- 4. Avis publics d'un produit, auteur masqué
-- ---------------------------------------------------------------------------
create or replace function public.product_reviews_public(p_product_id uuid, p_limit integer default 2)
returns table (id uuid, rating smallint, body text, created_at timestamptz,
               praise_tags text[], author text)
language sql
stable security definer
set search_path to 'pg_catalog', 'public'
as $function$
  select r.id, r.rating, r.body, r.created_at, r.praise_tags,
         case
           when n.name is null then null
           when length(n.name) <= 2 then left(n.name, 1) || '***'
           else left(n.name, 1) || '***' || right(n.name, 1)
         end
  from public.reviews r
  left join public.profiles pr on pr.id = r.customer_id
  cross join lateral (
    select nullif(trim(coalesce(pr.first_name, pr.display_name, '')), '') as name
  ) n
  where r.product_id = p_product_id and r.status = 'PUBLISHED'
  order by r.created_at desc
  limit least(greatest(coalesce(p_limit, 2), 1), 50);
$function$;
revoke all on function public.product_reviews_public(uuid, integer) from public;
grant execute on function public.product_reviews_public(uuid, integer) to anon, authenticated;
