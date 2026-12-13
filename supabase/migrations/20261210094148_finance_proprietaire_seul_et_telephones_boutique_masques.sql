-- Finance : lecture reservee au proprietaire ; telephone et WhatsApp des boutiques masques au public.
drop policy if exists commission_rules_admin_read on public.commission_rules;
create policy commission_rules_owner_read on public.commission_rules for select to authenticated using ((select private.is_owner()));
drop policy if exists ledger_journals_admin_read on public.ledger_journals;
create policy ledger_journals_owner_read on public.ledger_journals for select to authenticated using ((select private.is_owner()));

do $f$
declare r record; d text;
begin
  for r in select p.oid from pg_proc p where p.pronamespace='public'::regnamespace and p.proname in ('admin_monthly_report','admin_run_reconciliation') loop
    d := replace(pg_get_functiondef(r.oid), 'private.is_admin()', 'private.is_owner()');
    execute d;
  end loop;
end $f$;

-- Attention : toute nouvelle colonne de public.shops doit recevoir un GRANT SELECT (colonne) pour anon/authenticated.
do $g$
declare cols_anon text; cols_auth text;
begin
  select string_agg(quote_ident(column_name), ',' order by ordinal_position) into cols_anon from information_schema.columns where table_schema='public' and table_name='shops' and column_name not in ('phone','whatsapp_phone','whatsapp_channel_url');
  select string_agg(quote_ident(column_name), ',' order by ordinal_position) into cols_auth from information_schema.columns where table_schema='public' and table_name='shops' and column_name not in ('whatsapp_phone','whatsapp_channel_url');
  revoke select on public.shops from anon, authenticated;
  execute 'grant select ('||cols_anon||') on public.shops to anon';
  execute 'grant select ('||cols_auth||') on public.shops to authenticated';
end $g$;
