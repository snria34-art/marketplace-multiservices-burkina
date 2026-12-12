-- Confiance d'une boutique : taux de rachat, délai de réponse, taux de litiges.
-- Chiffres agrégés et publics ; aucun client n'est identifiable. Sous 5 observations, la valeur est masquée (null).
create or replace function public.shop_trust_stats(p_shop_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  v_customers int; v_repeat int; v_delivered int; v_disputes int; v_samples int; v_median numeric;
begin
  select count(*), count(*) filter (where n >= 2)
    into v_customers, v_repeat
  from (select o.customer_id, count(*) n
          from public.order_groups og join public.orders o on o.id = og.order_id
         where og.shop_id = p_shop_id and og.status = 'DELIVERED'
         group by o.customer_id) t;

  select count(*) into v_delivered from public.order_groups where shop_id = p_shop_id and status = 'DELIVERED';

  select count(distinct d.id) into v_disputes
    from public.disputes d
    join public.order_groups og on og.order_id = d.order_id
   where og.shop_id = p_shop_id and og.status = 'DELIVERED';

  with replies as (
    select extract(epoch from (r.created_at - m.created_at)) / 3600.0 as hours
    from public.messages m
    join public.conversations c on c.id = m.conversation_id and c.type = 'SHOP' and c.shop_id = p_shop_id
    cross join lateral (
      select m2.created_at from public.messages m2
       where m2.conversation_id = m.conversation_id and m2.created_at > m.created_at
         and m2.sender_id <> c.customer_id
       order by m2.created_at limit 1) r
    where m.sender_id = c.customer_id and m.created_at > now() - interval '90 days'
  )
  select count(*), percentile_cont(0.5) within group (order by hours) into v_samples, v_median from replies;

  return jsonb_build_object(
    'delivered_orders', v_delivered,
    'repeat_rate', case when v_customers >= 5 then round(100.0 * v_repeat / v_customers) end,
    'dispute_rate', case when v_delivered >= 5 then round(100.0 * v_disputes / v_delivered) end,
    'reply_hours', case when v_samples >= 5 then round(v_median::numeric, 1) end);
end;
$$;
revoke all on function public.shop_trust_stats(uuid) from public;
grant execute on function public.shop_trust_stats(uuid) to anon, authenticated;
