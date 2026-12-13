create function public.my_price_preference() returns jsonb language plpgsql stable security definer set search_path to 'pg_catalog','public' as $f$
declare v_user uuid := (select auth.uid()); v jsonb;
begin
  if v_user is null then return jsonb_build_object('count',0); end if;
  select jsonb_build_object('count',count(*),'low',round(percentile_cont(0.25) within group (order by price)),'median',round(percentile_cont(0.5) within group (order by price)),'high',round(percentile_cont(0.75) within group (order by price)))
  into v from (
    select p.price from (select product_id from public.product_views where user_id=v_user order by viewed_at desc limit 40) a join public.products p on p.id=a.product_id
    union all
    select oi.unit_price from public.order_items oi join public.order_groups og on og.id=oi.order_group_id join public.orders o on o.id=og.order_id where o.customer_id=v_user order by 1 limit 40
  ) x;
  return coalesce(v, jsonb_build_object('count',0));
end $f$;
revoke all on function public.my_price_preference() from public, anon;
grant execute on function public.my_price_preference() to authenticated;
