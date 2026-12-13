-- Espace agent : l'achat groupé incomplet est masqué au préparateur et au livreur,
-- et chaque commande indique l'état de son achat groupé (group_buy_status).
create or replace function public.agent_orders()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_seller   uuid;
  v_role     text;
  v_statuses text[];
  v_amounts  boolean;
  v_address  boolean;
begin
  select m.seller_id, m.role_code into v_seller, v_role from private.agent_membership(auth.uid()) m;
  if v_seller is null then raise exception 'agent_required'; end if;
  if not private.agent_day_open(auth.uid()) then raise exception 'agent_day_not_open'; end if;

  v_statuses := case v_role
    when 'PREPARATEUR' then array['PAID','CONFIRMED','PREPARING','READY_FOR_PICKUP']
    when 'LIVREUR'     then array['READY_FOR_PICKUP','IN_TRANSIT','PARTIALLY_FULFILLED']
    else null end;
  v_amounts := v_role in ('MANAGER','VENDEUR','CAISSIER');
  v_address := v_role in ('MANAGER','LIVREUR');

  return coalesce((
    select jsonb_agg(row order by created_at desc)
    from (
      select og.created_at,
             jsonb_build_object(
               'id', og.id,
               'order_ref', upper(left(og.order_id::text, 8)),
               'status', og.status::text,
               'created_at', og.created_at,
               'shop_name', sh.name,
               'subtotal', case when v_amounts then og.subtotal end,
               'group_buy_status', gb.status,
               'delivery_address', case when v_address then o.delivery_address end,
               'items', coalesce((
                 select jsonb_agg(jsonb_build_object(
                          'name', oi.product_name,
                          'quantity', oi.quantity,
                          'total', case when v_amounts then oi.total_price end))
                   from public.order_items oi where oi.order_group_id = og.id), '[]'::jsonb)
             ) as row
        from public.order_groups og
        join public.shops sh on sh.id = og.shop_id and sh.seller_id = v_seller
        join public.orders o on o.id = og.order_id
        left join lateral (
          select g.status
            from public.group_buy_members m
            join public.group_buys g on g.id = m.group_buy_id
           where m.order_id = og.order_id
           limit 1) gb on true
       where (v_statuses is null or og.status::text = any(v_statuses))
         -- Préparateur et livreur ne voient pas un achat groupé incomplet.
         and (v_role not in ('PREPARATEUR','LIVREUR')
              or gb.status is null or gb.status = 'SUCCESS')
       order by og.created_at desc
       limit 200
    ) x
  ), '[]'::jsonb);
end $$;
