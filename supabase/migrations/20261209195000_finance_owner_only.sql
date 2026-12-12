-- La finance est réservée au propriétaire (rôle « Propriétaire »), pas à tout administrateur.
do $m$
declare r record; v_def text; v_new text;
begin
  for r in
    select p.oid, p.proname
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.proname in ('admin_ledger_balances','admin_mark_seller_payout_failed','admin_mark_seller_payout_paid',
         'admin_set_commission_rule','admin_approve_refund','admin_begin_refund','admin_complete_manual_refund',
         'admin_reject_refund','admin_reconcile_wave_refund','admin_cod_cash','admin_mark_cod_remitted',
         'get_admin_refunds','reconcile_refund_accounting','record_provider_refund_confirmation','admin_daily_stats')
  loop
    v_def := pg_get_functiondef(r.oid);
    v_new := replace(v_def, 'private.is_admin()', 'private.is_owner()');
    if v_new <> v_def then execute v_new; end if;
  end loop;

  -- Faux positif de l'agent QA : table système PostGIS.
  v_def := pg_get_functiondef('private.agent_eval(text)'::regprocedure);
  v_new := replace(v_def, 'where schemaname = ''public'' and not rowsecurity', 'where schemaname = ''public'' and not rowsecurity and tablename <> ''spatial_ref_sys''');
  if v_new <> v_def then execute v_new; end if;
end $m$;

alter policy ledger_accounts_admin_read on public.ledger_accounts using ((select private.is_owner()));
alter policy ledger_entries_admin_read on public.ledger_entries using ((select private.is_owner()));
alter policy seller_payouts_owner_or_admin_read on public.seller_payouts
  using ((select private.is_owner()) or seller_id in (select s.id from public.sellers s where s.user_id = (select auth.uid())));

-- Les politiques de lecture appellent cette fonction avec les droits de l'appelant.
grant execute on function private.is_owner() to authenticated;
