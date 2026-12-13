-- Heure de livraison souhaitée visible par le vendeur / l'agent / l'admin
-- (mêmes droits que order_refs).
create or replace function public.order_delivery_times(p_order_ids uuid[])
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := (select auth.uid());
  v_seller uuid;
  v_admin boolean;
begin
  perform private.require_active_account();
  if p_order_ids is null or cardinality(p_order_ids) > 500 then raise exception 'too_many_orders'; end if;
  v_seller := coalesce(private.owned_seller_id(v_user),
                       (select m.seller_id from private.agent_membership(v_user) m));
  v_admin := coalesce(private.is_admin(), false);
  return coalesce((select jsonb_object_agg(o.id::text, o.requested_delivery_at)
    from public.orders o
    where o.id = any(p_order_ids) and o.requested_delivery_at is not null
      and (v_admin or o.customer_id = v_user
           or (v_seller is not null and exists (
                 select 1 from public.order_groups og join public.shops sh on sh.id = og.shop_id
                 where og.order_id = o.id and sh.seller_id = v_seller)))), '{}'::jsonb);
end;
$$;
revoke all on function public.order_delivery_times(uuid[]) from public, anon;
grant execute on function public.order_delivery_times(uuid[]) to authenticated;
