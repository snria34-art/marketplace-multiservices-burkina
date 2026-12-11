drop function if exists public.search_products(text, uuid[], integer, integer);

create function public.search_products(
  p_query text, p_category_ids uuid[] default null, p_limit integer default 24, p_offset integer default 0,
  p_sort text default 'recent', p_min numeric default null, p_max numeric default null)
returns setof public.products language sql stable set search_path to '' as $f$
  with q as (
    select coalesce(array_remove(regexp_split_to_array(private.search_norm(left(trim(coalesce(p_query,'')),80)),'[^[:alnum:]]+'),''),'{}') as words
  ), hits as (
    select p as prod, p.created_at, p.price,
           coalesce(st.rank_score,0) as rank_score,
           private.search_norm(p.name) as n_name,
           private.search_norm(p.name||' '||coalesce(p.description,'')||' '||coalesce(s.name,'')) as n_all
    from public.products p
    left join public.shops s on s.id=p.shop_id
    left join public.product_sales_stats st on st.product_id=p.id
    where p.status='ACTIVE'::public.product_status
      and (p_category_ids is null or p.category_id = any(p_category_ids))
      and (p_min is null or p.price >= p_min)
      and (p_max is null or p.price <= p_max)
  )
  select (h.prod).* from hits h, q
  where cardinality(q.words)>0 and not exists (select 1 from unnest(q.words) w where strpos(h.n_all,w)=0)
  order by
    case when p_sort='cheapest' then h.price end asc,
    case when p_sort='priciest' then h.price end desc,
    case when p_sort='popular' then h.rank_score end desc,
    (select count(*) from unnest(q.words) w where strpos(h.n_name,w)>0) desc,
    (strpos(h.n_name,q.words[1])=1) desc,
    h.created_at desc
  limit least(greatest(coalesce(p_limit,24),1),100) offset greatest(coalesce(p_offset,0),0);
$f$;

-- Articles proches quand la recherche exacte ne donne rien : un mot en commun,
-- sinon les produits populaires.
create function public.similar_products(p_query text, p_limit integer default 12)
returns setof public.products language sql stable set search_path to '' as $f$
  with q as (
    select coalesce(array_remove(regexp_split_to_array(private.search_norm(left(trim(coalesce(p_query,'')),80)),'[^[:alnum:]]+'),''),'{}') as words
  ), scored as (
    select p as prod, coalesce(st.rank_score,0) as rank_score,
      (select count(*) from unnest(q.words) w where length(w)>=3 and strpos(private.search_norm(p.name||' '||coalesce(p.description,'')),left(w,greatest(3,length(w)-1)))>0) as hit
    from public.products p
    left join public.product_sales_stats st on st.product_id=p.id, q
    where p.status='ACTIVE'::public.product_status
  )
  select (prod).* from scored
  order by (hit>0) desc, hit desc, rank_score desc, (prod).created_at desc
  limit least(greatest(coalesce(p_limit,12),1),50);
$f$;

-- Liste sans recherche : tri choisi, ou mélange automatique de prix.
-- Sans préférence connue : produits bon marché, moyens et chers en alternance.
-- Dès que le client a assez d'historique : 2 produits sur 3 dans son budget
-- habituel, 1 sur 3 en dehors pour qu'il continue à découvrir.
create function public.browse_products(
  p_category_ids uuid[] default null, p_sort text default 'recent',
  p_min numeric default null, p_max numeric default null,
  p_limit integer default 24, p_offset integer default 0)
returns setof public.products language plpgsql stable set search_path to '' as $f$
declare v_pref jsonb := public.my_price_preference(); v_lo numeric; v_hi numeric; v_known boolean;
begin
  v_known := coalesce((v_pref->>'count')::int,0) >= 3 and (v_pref->>'low') is not null;
  if v_known then v_lo := (v_pref->>'low')::numeric; v_hi := (v_pref->>'high')::numeric; end if;
  if coalesce(p_sort,'recent') <> 'recent' or p_min is not null or p_max is not null then
    return query
      select p.* from public.products p
      left join public.product_sales_stats st on st.product_id=p.id
      where p.status='ACTIVE'::public.product_status
        and (p_category_ids is null or p.category_id = any(p_category_ids))
        and (p_min is null or p.price>=p_min) and (p_max is null or p.price<=p_max)
      order by case when p_sort='cheapest' then p.price end asc,
               case when p_sort='priciest' then p.price end desc,
               case when p_sort='popular' then coalesce(st.rank_score,0) end desc,
               p.created_at desc, p.id
      limit least(greatest(coalesce(p_limit,24),1),100) offset greatest(coalesce(p_offset,0),0);
  else
    return query
      with base as (
        select p.id, p.created_at, ntile(3) over (order by p.price) as tier,
               (v_known and p.price between v_lo and v_hi) as inrange
        from public.products p
        where p.status='ACTIVE'::public.product_status
          and (p_category_ids is null or p.category_id = any(p_category_ids))
      ), ranked as (
        select b.id, b.created_at,
          case when v_known
               then row_number() over (partition by b.inrange order by b.created_at desc, b.id)::numeric / case when b.inrange then 2.0 else 1.0 end
               else row_number() over (partition by b.tier order by b.created_at desc, b.id)::numeric end as k
        from base b
      )
      select p.* from ranked r join public.products p on p.id=r.id
      order by r.k, r.created_at desc, p.id
      limit least(greatest(coalesce(p_limit,24),1),100) offset greatest(coalesce(p_offset,0),0);
  end if;
end $f$;

grant execute on function public.search_products(text,uuid[],integer,integer,text,numeric,numeric), public.similar_products(text,integer), public.browse_products(uuid[],text,numeric,numeric,integer,integer) to anon, authenticated;
