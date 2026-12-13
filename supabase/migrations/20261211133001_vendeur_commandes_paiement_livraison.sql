create function public.seller_cod_order_states() returns jsonb
language plpgsql stable security definer set search_path to 'pg_catalog','public' as $f$
declare v_user uuid := (select auth.uid()); v_seller uuid;
begin
  perform private.require_active_account();
  v_seller := private.owned_seller_id(v_user);
  if v_seller is null then
    select m.seller_id into v_seller from private.agent_membership(v_user) m where m.role_code in ('MANAGER','PREPARATEUR','VENDEUR') and private.agent_day_open(v_user);
  end if;
  if v_seller is null then raise exception 'seller_required'; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('order_id', x.order_id, 'confirmed', not private.cod_unconfirmed(x.order_id)))
    from (select distinct og.order_id
          from public.order_groups og
          join public.shops sh on sh.id = og.shop_id and sh.seller_id = v_seller
          join public.payments pa on pa.order_id = og.order_id and pa.provider = 'CASH_ON_DELIVERY' and pa.status = 'PROCESSING') x
  ), '[]'::jsonb);
end $f$;
revoke all on function public.seller_cod_order_states() from public, anon;
grant execute on function public.seller_cod_order_states() to authenticated;
