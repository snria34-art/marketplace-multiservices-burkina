-- Statistiques admin : par jour (heure de Ouagadougou = UTC) sur 7 à 90 jours.
create or replace function public.admin_daily_stats(p_days integer default 30)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  v_days integer := greatest(7, least(coalesce(p_days, 30), 90));
  v_from date := (now() at time zone 'Africa/Ouagadougou')::date - (v_days - 1);
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'admin_required'; end if;

  return jsonb_build_object(
    'days', (
      select jsonb_agg(jsonb_build_object(
        'day', d.jour::date,
        'orders', coalesce(o.orders, 0),
        'sales', coalesce(o.sales, 0),
        'cancelled', coalesce(o.cancelled, 0),
        'new_customers', coalesce(u.n, 0),
        'commissions', coalesce(c.amount, 0)) order by d.jour::date)
      from generate_series(v_from, (now() at time zone 'Africa/Ouagadougou')::date, interval '1 day') d(jour)
      left join (
        select (created_at at time zone 'Africa/Ouagadougou')::date as jour,
               count(*) filter (where status not in ('PENDING_PAYMENT','CANCELLED')) orders,
               sum(total) filter (where status not in ('PENDING_PAYMENT','CANCELLED')) sales,
               count(*) filter (where status = 'CANCELLED') cancelled
        from public.orders where created_at >= v_from group by 1) o on o.jour = d.jour::date
      left join (
        select (created_at at time zone 'Africa/Ouagadougou')::date as jour, count(*) n
        from public.profiles where created_at >= v_from group by 1) u on u.jour = d.jour::date
      left join (
        select (created_at at time zone 'Africa/Ouagadougou')::date as jour, sum(commission_amount) amount
        from public.commissions where created_at >= v_from group by 1) c on c.jour = d.jour::date),
    'totals', jsonb_build_object(
      'customers', (select count(*) from public.profiles),
      'active_shops', (select count(*) from public.shops where status = 'ACTIVE' and verification_status = 'VERIFIED'),
      'active_products', (select count(*) from public.products where status = 'ACTIVE'),
      'pending_sellers', (select count(*) from public.shops where verification_status = 'PENDING'),
      'orders_to_ship', (select count(*) from public.order_groups where status in ('PAID','CONFIRMED','PREPARING','READY_FOR_PICKUP')),
      'open_refunds', (select count(*) from public.refunds where status = 'REQUESTED')),
    'top_products', coalesce((
      select jsonb_agg(x) from (
        select jsonb_build_object('name', oi.product_name, 'quantity', sum(oi.quantity), 'sales', sum(oi.total_price)) x
        from public.order_items oi
        join public.order_groups og on og.id = oi.order_group_id
        join public.orders o on o.id = og.order_id
        where o.created_at >= v_from and o.status not in ('PENDING_PAYMENT','CANCELLED')
        group by oi.product_name order by sum(oi.total_price) desc limit 5) t), '[]'::jsonb));
end;
$$;
revoke all on function public.admin_daily_stats(integer) from public, anon;
grant execute on function public.admin_daily_stats(integer) to authenticated;
