-- Preuve sociale et classement (comme les grandes plateformes) :
--  * product_sales_stats : ventes totales et sur 7 jours, avis (nombre, note),
--    clients fidèles, consultations sur 7 jours. Chiffres agrégés publics,
--    recalculés toutes les 30 minutes (aucune donnée personnelle).
--  * top_products : « Top ventes », classement mis à jour en continu.
--  * product_social_proof : bloc de confiance de la fiche produit.
-- Seules les commandes payées et non annulées/remboursées sont comptées.

create table if not exists public.product_sales_stats (
  product_id uuid primary key references public.products(id) on delete cascade,
  sold_total integer not null default 0,
  sold_7d integer not null default 0,
  buyers_total integer not null default 0,
  repeat_buyers integer not null default 0,
  reviews_count integer not null default 0,
  rating_avg numeric(3,2),
  views_7d integer not null default 0,
  rank_score numeric not null default 0,
  refreshed_at timestamptz not null default now()
);
create index if not exists product_sales_stats_rank_idx on public.product_sales_stats(rank_score desc);
alter table public.product_sales_stats enable row level security;
revoke all on public.product_sales_stats from anon, authenticated;
grant select on public.product_sales_stats to anon, authenticated;
drop policy if exists product_sales_stats_public_read on public.product_sales_stats;
create policy product_sales_stats_public_read on public.product_sales_stats
  for select to anon, authenticated using (true);

create or replace function private.refresh_product_sales_stats()
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_count integer;
begin
  with sales as (
    select oi.product_id,
           sum(oi.quantity)::integer as sold_total,
           sum(oi.quantity) filter (where og.created_at > now() - interval '7 days')::integer as sold_7d,
           count(distinct o.customer_id)::integer as buyers_total
    from public.order_items oi
    join public.order_groups og on og.id = oi.order_group_id
    join public.orders o on o.id = og.order_id
    where oi.product_id is not null
      and og.status in ('PAID','CONFIRMED','PREPARING','READY_FOR_PICKUP','PARTIALLY_FULFILLED','IN_TRANSIT','DELIVERED')
    group by oi.product_id
  ),
  repeaters as (
    select product_id, count(*)::integer as repeat_buyers
    from (
      select oi.product_id, o.customer_id
      from public.order_items oi
      join public.order_groups og on og.id = oi.order_group_id
      join public.orders o on o.id = og.order_id
      where oi.product_id is not null
        and og.status in ('PAID','CONFIRMED','PREPARING','READY_FOR_PICKUP','PARTIALLY_FULFILLED','IN_TRANSIT','DELIVERED')
      group by oi.product_id, o.customer_id
      having count(distinct o.id) >= 2
    ) r
    group by product_id
  ),
  revs as (
    select product_id, count(*)::integer as reviews_count, round(avg(rating)::numeric, 2) as rating_avg
    from public.reviews
    where product_id is not null and status = 'PUBLISHED'
    group by product_id
  ),
  views as (
    select product_id, count(*)::integer as views_7d
    from public.product_views
    where viewed_at > now() - interval '7 days'
    group by product_id
  ),
  allp as (
    select p.id as product_id,
           coalesce(s.sold_total, 0) as sold_total,
           coalesce(s.sold_7d, 0) as sold_7d,
           coalesce(s.buyers_total, 0) as buyers_total,
           coalesce(r.repeat_buyers, 0) as repeat_buyers,
           coalesce(v.reviews_count, 0) as reviews_count,
           v.rating_avg,
           coalesce(w.views_7d, 0) as views_7d
    from public.products p
    left join sales s on s.product_id = p.id
    left join repeaters r on r.product_id = p.id
    left join revs v on v.product_id = p.id
    left join views w on w.product_id = p.id
    where p.status = 'ACTIVE'::public.product_status
  )
  insert into public.product_sales_stats as t
    (product_id, sold_total, sold_7d, buyers_total, repeat_buyers, reviews_count, rating_avg, views_7d, rank_score, refreshed_at)
  select product_id, sold_total, sold_7d, buyers_total, repeat_buyers, reviews_count, rating_avg, views_7d,
         -- Ventes récentes d'abord, puis ventes totales, avis et consultations.
         sold_7d * 10 + sold_total + reviews_count * 2 + coalesce(rating_avg, 0) + views_7d * 0.5,
         now()
  from allp
  on conflict (product_id) do update set
    sold_total = excluded.sold_total, sold_7d = excluded.sold_7d,
    buyers_total = excluded.buyers_total, repeat_buyers = excluded.repeat_buyers,
    reviews_count = excluded.reviews_count, rating_avg = excluded.rating_avg,
    views_7d = excluded.views_7d, rank_score = excluded.rank_score, refreshed_at = now();
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;
revoke all on function private.refresh_product_sales_stats() from public, anon, authenticated;

-- « Top ventes » : classement (catégories optionnelles), produits actifs seulement.
create or replace function public.top_products(
  p_category_ids uuid[] default null,
  p_limit integer default 50
)
returns setof public.products
language sql
stable
security invoker
set search_path = ''
as $$
  select p.*
  from public.products p
  left join public.product_sales_stats s on s.product_id = p.id
  where p.status = 'ACTIVE'::public.product_status
    and (p_category_ids is null or p.category_id = any (p_category_ids))
  order by coalesce(s.rank_score, 0) desc, p.created_at desc, p.id
  limit least(greatest(coalesce(p_limit, 50), 1), 100);
$$;
revoke all on function public.top_products(uuid[], integer) from public;
grant execute on function public.top_products(uuid[], integer) to anon, authenticated;

-- Bloc de confiance de la fiche produit (ventes, avis, clients fidèles, rang).
create or replace function public.product_social_proof(p_product_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select jsonb_build_object(
    'sold_total', coalesce(s.sold_total, 0),
    'sold_7d', coalesce(s.sold_7d, 0),
    'repeat_buyers', coalesce(s.repeat_buyers, 0),
    'reviews_count', coalesce(s.reviews_count, 0),
    'rating_avg', s.rating_avg,
    'category_rank', (
      select r.rn from (
        select x.product_id, row_number() over (order by x.rank_score desc, x.product_id) rn
        from public.product_sales_stats x
        join public.products px on px.id = x.product_id
        where px.category_id = p.category_id and px.status = 'ACTIVE'::public.product_status
          and x.sold_total > 0
      ) r where r.product_id = p.id
    )
  )
  from public.products p
  left join public.product_sales_stats s on s.product_id = p.id
  where p.id = p_product_id and p.status = 'ACTIVE'::public.product_status;
$$;
revoke all on function public.product_social_proof(uuid) from public;
grant execute on function public.product_social_proof(uuid) to anon, authenticated;

-- Premier calcul puis toutes les 30 minutes.
select private.refresh_product_sales_stats();
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    if exists (select 1 from cron.job where jobname = 'refresh-product-sales-stats') then
      perform cron.unschedule('refresh-product-sales-stats');
    end if;
    perform cron.schedule('refresh-product-sales-stats', '*/30 * * * *',
                          'select private.refresh_product_sales_stats();');
  end if;
end;
$$;
