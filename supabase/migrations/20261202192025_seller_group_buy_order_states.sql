-- État d'achat groupé des commandes d'un fournisseur (propriétaire ou agent actif).
-- Ne révèle aucun acheteur : seulement l'état du groupe et le nombre de payés.
create or replace function public.seller_group_buy_order_states()
returns table (
  order_id uuid,
  group_buy_id uuid,
  group_status text,
  ends_at timestamptz,
  paid_count integer,
  target integer
)
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select m.order_id, g.id, g.status, g.ends_at, g.current_quantity, g.target_quantity
  from public.group_buys g
  join public.group_buy_members m on m.group_buy_id = g.id
  where m.order_id is not null
    and m.status in ('PAID','REFUND_PENDING')
    and g.seller_id = coalesce(private.owned_seller_id((select auth.uid())),
                               private.employer_seller_id((select auth.uid())))
  order by g.ends_at desc
  limit 500;
$$;

revoke all on function public.seller_group_buy_order_states() from public, anon;
grant execute on function public.seller_group_buy_order_states() to authenticated;
