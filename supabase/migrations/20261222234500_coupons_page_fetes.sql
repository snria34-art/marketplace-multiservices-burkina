-- Page promo des fêtes : coupons publics valables maintenant ou qui
-- s'ouvrent dans les 24 prochaines heures (« coupons à heure fixe »).
-- Mêmes informations que product_coupons (codes publics), lecture seule.
create or replace function public.festive_coupons()
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select coalesce(jsonb_agg(x order by (x->>'starts_at'), (x->>'discount_value')::numeric desc), '[]'::jsonb)
  from (
    select jsonb_build_object(
      'code', c.code,
      'discount_type', c.discount_type,
      'discount_value', c.discount_value,
      'min_order_amount', c.min_order_amount,
      'starts_at', c.starts_at,
      'ends_at', c.ends_at,
      'first_order_only', c.first_order_only,
      'scope', case when c.seller_id is null then 'PLATFORM' else 'SHOP' end,
      'shop_name', (select sh.name from public.shops sh
                     where sh.seller_id = c.seller_id and sh.status = 'ACTIVE'
                     order by sh.created_at limit 1),
      'available', now() >= c.starts_at) as x
    from public.coupons c
    where c.visibility = 'PUBLIC'
      and c.active
      and c.starts_at < now() + interval '24 hours'
      and (c.ends_at is null or now() < c.ends_at)
      and (c.max_uses is null or c.used_count < c.max_uses)
      and (c.seller_id is null
           or exists (select 1 from public.shops sh
                       where sh.seller_id = c.seller_id and sh.status = 'ACTIVE'))
    order by c.starts_at
    limit 50
  ) s;
$$;

revoke all on function public.festive_coupons() from public;
grant execute on function public.festive_coupons() to anon, authenticated;
