-- Paiement mobile (Orange Money, Moov Money, Wave) depuis l'App.
--
-- Une tentative refusée par l'opérateur (code faux, solde insuffisant, délai
-- dépassé, client qui refuse) ne doit PAS annuler la commande : avec
-- process_payment_event(FAILED) le stock serait rendu et le panier perdu.
-- Cette fonction remet seulement le paiement « en attente » pour que le
-- client puisse réessayer, changer d'opérateur ou payer à la livraison.
--
-- Réservée au serveur (service_role) : seule la fonction Edge
-- mobile-money-payment l'appelle, après avoir vérifié l'échec chez le
-- prestataire. Un client ne peut pas l'appeler.

create or replace function public.mobile_money_reset_attempt(
  p_payment_id uuid,
  p_reference text,
  p_reason text
)
returns boolean
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_payment public.payments%rowtype;
  v_order_status text;
  v_reason text := left(coalesce(nullif(trim(p_reason), ''), 'failed'), 60);
  v_failed integer;
begin
  if p_payment_id is null or nullif(trim(p_reference), '') is null then
    raise exception 'payment_attempt_invalid';
  end if;

  select * into v_payment
  from public.payments
  where id = p_payment_id
  for update;

  if not found then
    return false;
  end if;

  -- Seule la tentative en cours, avec la même référence, peut être remise à
  -- zéro : un paiement réussi, remboursé ou déjà relancé n'est jamais touché.
  if v_payment.status::text <> 'PROCESSING'
     or coalesce(trim(v_payment.provider_reference), '') <> trim(p_reference) then
    return false;
  end if;

  select status::text into v_order_status
  from public.orders
  where id = v_payment.order_id
  for update;

  if v_order_status is distinct from 'PENDING_PAYMENT' then
    return false;
  end if;

  v_failed := coalesce((v_payment.metadata ->> 'failed_attempts')::integer, 0) + 1;

  insert into public.payment_events(payment_id, event_type, provider_reference, payload)
  values (
    p_payment_id,
    'ATTEMPT_FAILED',
    trim(p_reference),
    jsonb_build_object('reason', v_reason)
  );

  update public.payments
  set status = 'PENDING',
      provider_reference = null,
      metadata = (coalesce(metadata, '{}'::jsonb) - 'next_action' - 'payment_url' - 'started_at')
        || jsonb_build_object(
             'last_error', v_reason,
             'last_error_at', now(),
             'last_reference', trim(p_reference),
             'failed_attempts', v_failed
           ),
      updated_at = now()
  where id = p_payment_id;

  return true;
end;
$function$;

revoke all on function public.mobile_money_reset_attempt(uuid, text, text) from public;
revoke all on function public.mobile_money_reset_attempt(uuid, text, text) from anon;
revoke all on function public.mobile_money_reset_attempt(uuid, text, text) from authenticated;
grant execute on function public.mobile_money_reset_attempt(uuid, text, text) to service_role;

comment on function public.mobile_money_reset_attempt(uuid, text, text) is
  'Remet en attente un paiement mobile dont la tentative a échoué chez l''opérateur, sans annuler la commande. Serveur uniquement.';
