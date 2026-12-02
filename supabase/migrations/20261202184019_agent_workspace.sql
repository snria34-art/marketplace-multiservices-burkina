-- =============================================================================
-- Espace agent : ce que chaque agent d'un fournisseur peut voir, selon son rôle.
-- Lecture seule, filtrée côté serveur. L'agent doit avoir ouvert sa journée
-- avec son code personnel (et ne pas l'avoir terminée) pour voir les données.
--
--   Rôle          Commandes (statuts)                 Montants  Adresses  Stock
--   MANAGER       toutes                               oui       oui       oui
--   VENDEUR       toutes                               oui       non       oui
--   CAISSIER      toutes                               oui       non       oui
--   PREPARATEUR   payées → prêtes à enlever            non       non       oui
--   LIVREUR       prêtes à enlever → en livraison      non       oui       non
-- Dépend de 20261202184003_shop_staff_and_work_policy.sql
-- =============================================================================

create or replace function private.agent_membership(p_user uuid)
returns table (seller_id uuid, role_code text)
language sql stable security definer set search_path = '' as $$
  select st.seller_id, st.role_code from public.seller_staff st
   where st.user_id = p_user and st.status = 'ACTIVE'
   limit 1
$$;

create or replace function private.agent_day_open(p_user uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.work_sessions ws
     where ws.user_id = p_user
       and ws.work_date = (now() at time zone 'Africa/Ouagadougou')::date
       and ws.ended_at is null)
$$;

create or replace function public.agent_context()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_seller uuid; v_role text; v_name text;
begin
  select m.seller_id, m.role_code into v_seller, v_role from private.agent_membership(auth.uid()) m;
  if v_seller is null then return null; end if;
  select coalesce(s.business_name, 'Fournisseur') into v_name from public.sellers s where s.id = v_seller;
  return jsonb_build_object(
    'role', v_role,
    'seller_name', v_name,
    'day_open', private.agent_day_open(auth.uid()),
    'can_see_amounts', v_role in ('MANAGER','VENDEUR','CAISSIER'),
    'can_see_addresses', v_role in ('MANAGER','LIVREUR'),
    'can_see_stock', v_role <> 'LIVREUR');
end $$;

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
       where v_statuses is null or og.status::text = any(v_statuses)
       order by og.created_at desc
       limit 200
    ) x
  ), '[]'::jsonb);
end $$;

create or replace function public.agent_stock()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_seller uuid; v_role text;
begin
  select m.seller_id, m.role_code into v_seller, v_role from private.agent_membership(auth.uid()) m;
  if v_seller is null then raise exception 'agent_required'; end if;
  if v_role = 'LIVREUR' then raise exception 'forbidden'; end if;
  if not private.agent_day_open(auth.uid()) then raise exception 'agent_day_not_open'; end if;

  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', p.id, 'name', p.name, 'status', p.status::text,
             'price', p.price, 'shop_name', sh.name,
             'quantity', coalesce(i.quantity, 0),
             'reserved', coalesce(i.reserved_quantity, 0),
             'available', coalesce(i.quantity, 0) - coalesce(i.reserved_quantity, 0))
           order by coalesce(i.quantity, 0) - coalesce(i.reserved_quantity, 0), p.name)
      from public.products p
      join public.shops sh on sh.id = p.shop_id and sh.seller_id = v_seller
      left join public.inventory i on i.product_id = p.id
     where p.status::text <> 'ARCHIVED'
  ), '[]'::jsonb);
end $$;

revoke all on function private.agent_membership(uuid), private.agent_day_open(uuid) from public, anon, authenticated;
revoke all on function public.agent_context(), public.agent_orders(), public.agent_stock() from public, anon;
grant execute on function public.agent_context(), public.agent_orders(), public.agent_stock() to authenticated;
