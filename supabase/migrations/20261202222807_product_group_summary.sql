-- Fiche produit, bloc achat groupé (style Pinduoduo) :
-- nombre de personnes en train de grouper, places restantes par groupe,
-- nombre d'achats groupés réussis de la boutique. Lecture publique, sans
-- donnée personnelle (les noms/photos restent dans group_buy_public_previews).
create or replace function public.product_group_summary(p_product_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select jsonb_build_object(
    'people_grouping', coalesce((
      select sum(g.current_quantity)::integer from public.group_buys g
      where g.product_id = pr.id and g.status = 'OPEN'
        and g.starts_at <= now() and g.ends_at > now()), 0),
    'groups', coalesce((
      select jsonb_agg(jsonb_build_object(
               'group_buy_id', g.id,
               'paid', g.current_quantity,
               'target', g.target_quantity,
               'remaining', greatest(g.target_quantity - g.current_quantity, 0))
             order by g.ends_at)
      from public.group_buys g
      where g.product_id = pr.id and g.status = 'OPEN'
        and g.starts_at <= now() and g.ends_at > now()), '[]'::jsonb),
    'shop_group_sold', coalesce((
      select count(*)::integer
      from public.group_buy_members m
      join public.group_buys g on g.id = m.group_buy_id and g.status = 'SUCCESS'
      join public.products p2 on p2.id = g.product_id
      where p2.shop_id = pr.shop_id and m.status = 'PAID'), 0))
  from public.products pr
  where pr.id = p_product_id and pr.status = 'ACTIVE';
$$;
revoke all on function public.product_group_summary(uuid) from public;
grant execute on function public.product_group_summary(uuid) to anon, authenticated;
