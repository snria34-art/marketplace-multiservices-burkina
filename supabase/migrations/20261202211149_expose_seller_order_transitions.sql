-- L'App vendeur doit pouvoir accepter, préparer, marquer prête ou refuser une sous-commande.
-- La fonction contrôle elle-même : compte actif, propriétaire / agent autorisé / admin,
-- transitions permises, motif + code personnel pour un refus.
revoke all on function public.transition_order_group_status(uuid, public.order_status, text) from public, anon;
grant execute on function public.transition_order_group_status(uuid, public.order_status, text) to authenticated, service_role;
