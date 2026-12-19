-- Accueil : les visiteurs sans compte voyaient « Le catalogue n'a pas pu être
-- chargé ». browse_products appelait toujours my_price_preference(), dont
-- l'exécution est retirée au rôle anon (durcissement des fonctions
-- SECURITY DEFINER). Pour un visiteur, il n'y a de toute façon aucune
-- préférence de prix : on ne l'appelle que pour un client connecté
-- (dans une instruction à part, pas dans la déclaration).
-- Le reste de la fonction est inchangé.
create or replace function public.browse_products(
  p_category_ids uuid[] default null,
  p_sort text default 'recent',
  p_min numeric default null,
  p_max numeric default null,
  p_limit integer default 24,
  p_offset integer default 0
)
returns setof public.products
language plpgsql
stable
set search_path to ''
as $function$
declare
  v_pref jsonb := jsonb_build_object('count', 0);
  v_lo numeric; v_hi numeric; v_known boolean;
begin
  -- Instruction séparée : Postgres ne vérifie le droit d'exécution qu'au
  -- moment où elle s'exécute, donc jamais pour un visiteur.
  if (select auth.uid()) is not null then
    v_pref := public.my_price_preference();
  end if;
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
end $function$;

grant execute on function public.browse_products(uuid[],text,numeric,numeric,integer,integer) to anon, authenticated;
