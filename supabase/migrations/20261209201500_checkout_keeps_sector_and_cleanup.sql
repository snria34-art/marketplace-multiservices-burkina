-- 1) checkout_cart gardait seulement la ville : on fige aussi région, province et secteur,
--    pour que les livreurs voient le secteur exact dans les notifications et les missions.
do $m$
declare v_def text; v_new text;
begin
  v_def := pg_get_functiondef('public.checkout_cart(uuid,jsonb,numeric,text,text)'::regprocedure);
  v_new := replace(v_def, E'''city'', da.city,\n      ''latitude'', da.latitude,',
                          E'''city'', da.city,\n      ''region'', da.region,\n      ''province'', da.province,\n      ''sector'', da.sector,\n      ''latitude'', da.latitude,');
  if v_new = v_def then raise exception 'checkout_cart_pattern_not_found'; end if;
  execute v_new;
end $m$;

-- 2) Index manquant sur une clé étrangère.
create index if not exists idx_delivery_incidents_handled_by on public.delivery_incidents(handled_by);

-- 3) Géographie : une seule politique de lecture par action (l'administrateur n'écrit que).
do $p$
declare t text;
begin
  foreach t in array array['bf_regions','bf_provinces','bf_communes','bf_sectors'] loop
    execute format('drop policy if exists %I on public.%I', t || '_admin', t);
    execute format('create policy %I on public.%I for insert to authenticated with check ((select private.is_admin()))', t || '_admin_insert', t);
    execute format('create policy %I on public.%I for update to authenticated using ((select private.is_admin())) with check ((select private.is_admin()))', t || '_admin_update', t);
    execute format('create policy %I on public.%I for delete to authenticated using ((select private.is_admin()))', t || '_admin_delete', t);
  end loop;
end $p$;
