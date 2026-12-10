-- Espace propriétaire : compteurs des vérifications et décisions en attente.
-- Réservé au propriétaire ; ne renvoie aucun nom, téléphone ni montant.
create or replace function public.owner_overview()
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  if not private.is_owner() then raise exception 'owner_only' using errcode = '42501'; end if;
  return jsonb_build_object(
    'sellers_pending',  (select count(*) from public.sellers where verification_status = 'PENDING'),
    'couriers_pending', (select count(*) from public.courier_applications where status = 'PENDING'),
    'kyc_pending',      (select count(*) from public.kyc_submissions where status = 'PENDING'),
    'disputes_open',    (select count(*) from public.disputes where status in ('OPEN','UNDER_REVIEW')),
    'refunds_pending',  (select count(*) from public.refunds where status in ('PENDING','REQUESTED')),
    'ifu_pending',      (select count(*) from public.sellers where ifu_status = 'FORMAT_OK')
  );
end;
$$;
revoke all on function public.owner_overview() from public, anon;
grant execute on function public.owner_overview() to authenticated;
