-- Règle du propriétaire : aucun vendeur (ni son personnel) ne voit le numéro
-- des acheteurs, et il n'y a pas de contact WhatsApp direct vendeur ↔ client.
-- Les échanges passent par la messagerie de l'application.

-- 1. WhatsApp des boutiques : désactivé (les colonnes restent, vides).
revoke execute on function public.shop_whatsapp(uuid) from anon, authenticated;
revoke execute on function public.seller_set_shop_whatsapp(uuid, text, text) from anon, authenticated;
update public.shops set whatsapp_phone = null, whatsapp_channel_url = null
 where whatsapp_phone is not null or whatsapp_channel_url is not null;

-- 2. Commandes vues par le personnel de la boutique : adresse sans téléphone
--    ni identifiant du client.
do $$
declare
  v_def text;
  v_new text;
begin
  v_def := pg_get_functiondef('public.agent_orders'::regproc);
  if position($p$o.delivery_address - 'phone'$p$ in v_def) = 0 then
    v_new := replace(v_def,
      $a$'delivery_address', case when v_address then o.delivery_address end$a$,
      $b$'delivery_address', case when v_address then o.delivery_address - 'phone' - 'customer_id' end$b$);
    if v_new = v_def then raise exception 'patch agent_orders: motif introuvable'; end if;
    execute v_new;
  end if;
end;
$$;
