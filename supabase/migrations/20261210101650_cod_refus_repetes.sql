-- Paiement à la livraison : retiré à un client après 3 livraisons échouées (absent ou refus) en 90 jours.
do $$
declare v text; n text;
begin
  v := pg_get_functiondef('public.choose_cash_on_delivery(uuid)'::regprocedure);
  if strpos(v, 'cod_blocked_failed_deliveries') > 0 then return; end if;
  n := replace(v,
    '  if v_order.status <> ''PENDING_PAYMENT'' then raise exception ''order_not_payable''; end if;' || chr(10),
    '  if v_order.status <> ''PENDING_PAYMENT'' then raise exception ''order_not_payable''; end if;' || chr(10) ||
    '  if (select count(*) from public.delivery_incidents di' || chr(10) ||
    '        join public.order_packages op on op.id = di.package_id' || chr(10) ||
    '        join public.order_groups og on og.id = op.order_group_id' || chr(10) ||
    '        join public.orders o2 on o2.id = og.order_id' || chr(10) ||
    '       where o2.customer_id = v_user and di.reason in (''CUSTOMER_REFUSED'', ''CUSTOMER_ABSENT'')' || chr(10) ||
    '         and di.created_at > now() - interval ''90 days'') >= 3 then' || chr(10) ||
    '    raise exception ''cod_blocked_failed_deliveries'';' || chr(10) ||
    '  end if;' || chr(10));
  if n = v then raise exception 'choose_cash_on_delivery_patch_failed'; end if;
  execute n;
end $$;
