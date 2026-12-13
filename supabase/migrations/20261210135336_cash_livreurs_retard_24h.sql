create or replace function public.admin_cod_cash() returns jsonb
language plpgsql stable security definer set search_path to 'pg_catalog','public' as $f$
begin
  perform private.require_active_account();
  if not coalesce(private.is_owner(), false) then raise exception 'admin_required' using errcode='42501'; end if;
  return jsonb_build_object(
    'settings', public.cod_settings(),
    'pending_delivery', (select coalesce(sum(amount),0) from public.payments where provider='CASH_ON_DELIVERY' and status='PROCESSING'),
    'couriers', coalesce((select jsonb_agg(jsonb_build_object(
        'courier_id', x.courier, 'name', x.name, 'orders', x.n, 'amount', x.total,
        'oldest_at', x.oldest, 'overdue', x.oldest < now() - interval '24 hours')
        order by (x.oldest < now() - interval '24 hours') desc, x.total desc)
      from (select (pa.metadata->>'collected_by') courier,
                   coalesce(nullif(pr.display_name,''), trim(coalesce(pr.first_name,'')||' '||coalesce(pr.last_name,'')), 'Livreur') name,
                   count(*) n, sum(pa.amount) total, min(pa.updated_at) oldest
            from public.payments pa
            left join public.profiles pr on pr.id::text = pa.metadata->>'collected_by'
            where pa.provider='CASH_ON_DELIVERY' and pa.status='SUCCEEDED' and pa.metadata->>'remitted_at' is null
            group by 1,2) x), '[]'::jsonb));
end; $f$;
