create function public.my_cod_pending_orders() returns uuid[]
language sql stable security definer set search_path to 'pg_catalog','public' as $f$
  select coalesce(array_agg(distinct pa.order_id), '{}')
  from public.payments pa join public.orders o on o.id = pa.order_id
  where o.customer_id = (select auth.uid())
    and pa.provider = 'CASH_ON_DELIVERY' and pa.status = 'PROCESSING';
$f$;
revoke all on function public.my_cod_pending_orders() from public, anon;
grant execute on function public.my_cod_pending_orders() to authenticated;
