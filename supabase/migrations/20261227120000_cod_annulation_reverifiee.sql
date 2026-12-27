-- Annulation des commandes à la livraison non confirmées (48 h) :
-- revérifie la confirmation du client, sous verrou, juste avant d'annuler
-- (relecture Codex de la PR #62).
create or replace function private.cancel_stale_unconfirmed_cod_orders()
returns integer
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  r record;
  v_group record;
  v_count integer := 0;
  v_ref text;
  v_reason constant text := 'commande payée à la livraison non confirmée par le client dans les 48 h';
begin
  for r in
    select o.id, o.customer_id, o.order_number
    from public.orders o
    cross join lateral (
      select min(pa.created_at) as chosen_at from public.payments pa
      where pa.order_id = o.id and pa.provider = 'CASH_ON_DELIVERY'
        and pa.status = 'PROCESSING' and pa.metadata->>'confirmed_at' is null) cod
    left join lateral (
      select g.status, g.closed_at from public.group_buy_members m
      join public.group_buys g on g.id = m.group_buy_id
      where m.order_id = o.id limit 1) gb on true
    where o.status in ('PAID','CONFIRMED','PREPARING','READY_FOR_PICKUP')
      and cod.chosen_at is not null
      -- Achat groupé : seulement une fois le groupe complet.
      and (gb.status is null or gb.status = 'SUCCESS')
      and greatest(cod.chosen_at, coalesce(gb.closed_at, cod.chosen_at)) < now() - interval '48 hours'
      and private.cod_unconfirmed(o.id)
    order by cod.chosen_at
    limit 200
  loop
    begin
      -- Le client a pu confirmer entre la sélection et ici : on verrouille la
      -- commande et son paiement, puis on revérifie avant d'annuler.
      perform 1 from public.orders where id = r.id for update;
      perform 1 from public.payments
       where order_id = r.id and provider = 'CASH_ON_DELIVERY' for update;
      if not private.cod_unconfirmed(r.id)
         or not exists (select 1 from public.orders
                         where id = r.id
                           and status in ('PAID','CONFIRMED','PREPARING','READY_FOR_PICKUP')) then
        continue;
      end if;
      v_ref := public.order_ref(r.order_number);
      for v_group in
        select og.id, og.shop_id from public.order_groups og
         where og.order_id = r.id and og.status <> 'CANCELLED'
         order by og.id
      loop
        -- Source CUSTOMER : le client n'est pas prévenu d'un « refus de la boutique ».
        perform private.cancel_order_group_internal(v_group.id, v_reason, null, 'CUSTOMER');
        perform private.notify_shop_team(v_group.shop_id, 'order_auto_cancelled',
          'Commande annulée automatiquement',
          'Commande ' || v_ref || ' · le client n’a pas confirmé sa commande payée à la livraison '
            || 'dans les 48 h. Elle est annulée et les articles sont remis en stock : ne préparez rien.',
          jsonb_build_object('order_id', r.id, 'order_group_id', v_group.id));
      end loop;

      update public.payments
         set status = 'CANCELLED', updated_at = now()
       where order_id = r.id and status in ('PENDING','PROCESSING');

      update public.orders set status = 'CANCELLED', updated_at = now()
       where id = r.id and status <> 'CANCELLED';

      insert into public.notifications(user_id, type, title, body, data)
      values (r.customer_id, 'order_cod_not_confirmed', 'Commande annulée : non confirmée',
              'Commande ' || v_ref || ' · vous ne l’avez pas confirmée dans les 48 h. '
                || 'Vous n’avez rien à payer. Vous pouvez la repasser quand vous voulez.',
              jsonb_build_object('order_id', r.id, 'type', 'order_cod_not_confirmed'));

      insert into public.order_events(order_id, actor_id, status, metadata)
      values (r.id, null, 'CANCELLED',
              jsonb_build_object('source', 'cancel_stale_unconfirmed_cod_orders', 'reason', v_reason,
                                 'cash_on_delivery', true, 'actor_type', 'AUTO'));
      v_count := v_count + 1;
    exception when others then
      raise warning 'cancel_stale_unconfirmed_cod_orders: commande % non annulée (%)', r.id, sqlerrm;
    end;
  end loop;
  return v_count;
end;
$function$;
revoke all on function private.cancel_stale_unconfirmed_cod_orders() from public, anon, authenticated;
