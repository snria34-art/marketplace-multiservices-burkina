-- Page « Vendeurs » façon 1688 : liste publique des fournisseurs et
-- conditions d'un fournisseur.
--
-- L'App lit Supabase directement (pas de serveur REST) : la « route
-- GET /vendeurs » est la fonction list_suppliers, appelée par
-- client.rpc('list_suppliers', ...).
--
-- Règles :
-- - seules les boutiques déjà publiques sont listées (ACTIVE et VERIFIED,
--   comme la règle de lecture des boutiques) ; les restaurants ont leur
--   page à part et une boutique sans article visible n'est pas listée ;
-- - ville : le début de l'adresse, avant la première virgule ; quartier ou
--   marché : la suite (« Ouagadougou, Gounghin ») ;
-- - catégorie principale : la famille de produits de la boutique ;
-- - badge « Vérifié » : entreprise dont l'IFU a été vérifié par l'équipe
--   (sellers.ifu_status = 'VERIFIED') ;
-- - note : avis publiés, sans ceux des proches de la boutique (comme
--   shop_review_summary) ;
-- - commande minimum (MOQ) : la plus petite quantité minimum des articles ;
--   prix de gros : meilleur palier de product_price_tiers.
-- Aucune donnée privée (téléphone, vendeur, IFU) n'est renvoyée.

create or replace function private.supplier_rows()
returns table (
  id uuid,
  name text,
  description text,
  logo_url text,
  cover_url text,
  handling_hours integer,
  created_at timestamptz,
  family_id uuid,
  family_name text,
  city text,
  area text,
  verified boolean,
  rating_avg numeric,
  reviews_count bigint,
  sold_total bigint,
  products_count bigint,
  min_order_qty integer
)
language sql
stable
security definer
set search_path to 'pg_catalog', 'public'
as $function$
  select s.id, s.name, s.description, s.logo_url, s.cover_url, s.handling_hours,
         s.created_at, s.product_family_id, ct.name,
         nullif(btrim(split_part(coalesce(s.address, ''), ',', 1)), ''),
         case when strpos(coalesce(s.address, ''), ',') > 0
              then nullif(btrim(substr(s.address, strpos(s.address, ',') + 1)), '')
         end,
         exists (select 1 from public.sellers se
                  where se.id = s.seller_id and se.ifu_status = 'VERIFIED'),
         rv.rating_avg, coalesce(rv.reviews_count, 0),
         coalesce(pv.sold_total, 0), pv.products_count, pv.min_order_qty
  from public.shops s
  left join public.category_types ct on ct.id = s.product_family_id
  cross join lateral (
    select count(*) as products_count,
           min(greatest(coalesce(p.min_order_qty, 1), 1))::integer as min_order_qty,
           (select coalesce(sum(st.sold_total), 0)::bigint
              from public.product_sales_stats st
              join public.products p2 on p2.id = st.product_id
             where p2.shop_id = s.id and p2.status = 'ACTIVE') as sold_total
    from public.products p
    where p.shop_id = s.id
      and p.status = 'ACTIVE'
      and (not p.is_expirable or p.expiry_date is null or p.expiry_date >= current_date)
  ) pv
  left join lateral (
    select round(avg(r.rating)::numeric, 1) as rating_avg, count(*) as reviews_count
    from public.reviews r
    where r.shop_id = s.id
      and r.status = 'PUBLISHED'
      and not private.is_shop_insider(r.customer_id, r.shop_id)
  ) rv on true
  where s.status = 'ACTIVE'::public.shop_status
    and s.verification_status = 'VERIFIED'::public.verification_status
    and pv.products_count > 0
    and not exists (select 1 from public.restaurant_profiles rp where rp.shop_id = s.id);
$function$;

revoke all on function private.supplier_rows() from public, anon, authenticated;

-- Articles phares d'un fournisseur : plus vendus d'abord, avec prix de gros.
create or replace function private.supplier_featured_products(p_shop_id uuid, p_limit integer)
returns jsonb
language sql
stable
security definer
set search_path to 'pg_catalog', 'public'
as $function$
  select coalesce(jsonb_agg(x.item order by x.sold desc, x.created_at desc), '[]'::jsonb)
  from (
    select p.created_at, coalesce(st.sold_total, 0) as sold,
           jsonb_build_object(
             'id', p.id,
             'name', p.name,
             'price', p.price,
             'compare_at_price', p.compare_at_price,
             'min_order_qty', greatest(coalesce(p.min_order_qty, 1), 1),
             'image_path', (select pi.storage_path from public.product_images pi
                             where pi.product_id = p.id
                             order by (coalesce(pi.image_role::text, '') = 'DETAIL'), pi.sort_order
                             limit 1),
             'wholesale_min_qty', t.min_qty,
             'wholesale_price', case when t.min_qty is null then null
                                     else round(p.price * (100 - t.discount_percent) / 100) end
           ) as item
    from public.products p
    left join public.product_sales_stats st on st.product_id = p.id
    left join lateral (
      select pt.min_qty, pt.discount_percent
      from public.product_price_tiers pt
      where pt.product_id = p.id
        and pt.discount_percent > 0 and pt.discount_percent < 100
      order by pt.discount_percent desc, pt.min_qty
      limit 1
    ) t on true
    where p.shop_id = p_shop_id
      and p.status = 'ACTIVE'
      and (not p.is_expirable or p.expiry_date is null or p.expiry_date >= current_date)
    order by coalesce(st.sold_total, 0) desc, p.created_at desc
    limit least(greatest(coalesce(p_limit, 3), 1), 6)
  ) x;
$function$;

revoke all on function private.supplier_featured_products(uuid, integer) from public, anon, authenticated;

-- « GET /vendeurs » : fournisseurs actifs, filtres et pagination.
create or replace function public.list_suppliers(
  p_query text default null,
  p_family_id uuid default null,
  p_city text default null,
  p_verified_only boolean default false,
  p_page integer default 1,
  p_limit integer default 20
)
returns jsonb
language sql
stable
security definer
set search_path to 'pg_catalog', 'public'
as $function$
  with params as (
    select greatest(coalesce(p_page, 1), 1) as page,
           least(greatest(coalesce(p_limit, 20), 1), 50) as lim,
           lower(nullif(btrim(left(coalesce(p_query, ''), 80)), '')) as q,
           lower(nullif(btrim(coalesce(p_city, '')), '')) as city
  ),
  everyone as (select * from private.supplier_rows()),
  matched as (
    select e.*
    from everyone e, params pr
    where (p_family_id is null or e.family_id = p_family_id)
      and (pr.city is null or lower(e.city) = pr.city)
      and (not coalesce(p_verified_only, false) or e.verified)
      and (pr.q is null
           or position(pr.q in lower(e.name)) > 0
           or position(pr.q in lower(coalesce(e.description, ''))) > 0
           or position(pr.q in lower(coalesce(e.family_name, ''))) > 0
           or position(pr.q in lower(coalesce(e.area, ''))) > 0
           or exists (select 1 from public.products p
                       where p.shop_id = e.id and p.status = 'ACTIVE'
                         and position(pr.q in lower(p.name)) > 0))
  ),
  page_rows as (
    select m.*
    from matched m
    order by m.verified desc, m.rating_avg desc nulls last, m.sold_total desc, m.name, m.id
    -- OFFSET et LIMIT n'acceptent pas les colonnes d'une autre table :
    -- mêmes bornes que params, écrites avec les arguments.
    offset (greatest(coalesce(p_page, 1), 1) - 1) * least(greatest(coalesce(p_limit, 20), 1), 50)
    limit least(greatest(coalesce(p_limit, 20), 1), 50)
  )
  select jsonb_build_object(
    'page', (select page from params),
    'limit', (select lim from params),
    'total', (select count(*) from matched),
    'has_more', (select count(*) from matched) > (select page * lim from params),
    'items', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', r.id,
               'name', r.name,
               'logo_url', r.logo_url,
               'city', r.city,
               'area', r.area,
               'family_id', r.family_id,
               'main_category', r.family_name,
               'verified', r.verified,
               'rating_avg', r.rating_avg,
               'reviews_count', r.reviews_count,
               'sold_total', r.sold_total,
               'years_active', floor(extract(epoch from (now() - r.created_at)) / 31557600)::integer,
               'since', r.created_at,
               'handling_hours', r.handling_hours,
               'min_order_qty', r.min_order_qty,
               'products', private.supplier_featured_products(r.id, 3))
             order by r.verified desc, r.rating_avg desc nulls last, r.sold_total desc, r.name, r.id)
      from page_rows r), '[]'::jsonb),
    -- Choix des filtres rapides, tirés de tous les fournisseurs listés.
    'cities', coalesce((select jsonb_agg(c.city order by c.n desc, c.city)
                          from (select e.city, count(*) n from everyone e
                                 where e.city is not null group by e.city) c), '[]'::jsonb),
    'families', coalesce((select jsonb_agg(jsonb_build_object('id', f.family_id, 'name', f.family_name)
                                           order by f.family_name)
                            from (select distinct e.family_id, e.family_name from everyone e
                                   where e.family_id is not null) f), '[]'::jsonb)
  );
$function$;

revoke all on function public.list_suppliers(text, uuid, text, boolean, integer, integer) from public;
grant execute on function public.list_suppliers(text, uuid, text, boolean, integer, integer) to anon, authenticated;

-- Conditions d'un fournisseur, pour sa page /vendeurs/{id}.
create or replace function public.supplier_conditions(p_shop_id uuid)
returns jsonb
language sql
stable
security definer
set search_path to 'pg_catalog', 'public'
as $function$
  select jsonb_build_object(
    'id', r.id,
    'city', r.city,
    'area', r.area,
    'main_category', r.family_name,
    'verified', r.verified,
    'handling_hours', r.handling_hours,
    'min_order_qty', r.min_order_qty,
    'years_active', floor(extract(epoch from (now() - r.created_at)) / 31557600)::integer,
    'since', r.created_at,
    'products_count', r.products_count,
    'best_discount_percent', (select max(pt.discount_percent)
                                from public.product_price_tiers pt
                                join public.products p on p.id = pt.product_id
                               where p.shop_id = r.id and p.status = 'ACTIVE'
                                 and pt.discount_percent > 0 and pt.discount_percent < 100),
    'wholesale_from_qty', (select min(pt.min_qty)
                             from public.product_price_tiers pt
                             join public.products p on p.id = pt.product_id
                            where p.shop_id = r.id and p.status = 'ACTIVE'
                              and pt.discount_percent > 0 and pt.discount_percent < 100))
  from private.supplier_rows() r
  where r.id = p_shop_id;
$function$;

revoke all on function public.supplier_conditions(uuid) from public;
grant execute on function public.supplier_conditions(uuid) to anon, authenticated;
