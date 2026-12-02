-- Vendeurs (CDC §263, §327, §1348) :
--  * acceptation / refus MOTIVÉ d'une sous-commande ;
--  * un refus après paiement crée automatiquement la demande de remboursement
--    du client (jusqu'ici aucun remboursement n'était créé) et le prévient ;
--  * les agents du fournisseur agissent selon leur rôle, journée ouverte :
--      MANAGER     : accepter, préparer, prête, refuser
--      VENDEUR     : accepter, refuser
--      PREPARATEUR : préparer, prête
--  * refuser exige le code personnel (action sensible).

create or replace function private.agent_can_transition(
  p_user uuid, p_seller_id uuid, p_next public.order_status)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select exists (
    select 1 from private.agent_membership(p_user) m
    where m.seller_id = p_seller_id
      and private.agent_day_open(p_user)
      and case m.role_code
            when 'MANAGER' then p_next in ('CONFIRMED','PREPARING','READY_FOR_PICKUP','CANCELLED')
            when 'VENDEUR' then p_next in ('CONFIRMED','CANCELLED')
            when 'PREPARATEUR' then p_next in ('PREPARING','READY_FOR_PICKUP')
            else false end);
$$;
revoke all on function private.agent_can_transition(uuid, uuid, public.order_status) from public, anon, authenticated;

create or replace function public.transition_order_group_status(
  p_order_group_id uuid, p_next_status public.order_status, p_note text default null)
returns public.order_status
language plpgsql
security definer
set search_path = pg_catalog, public
as $function$
declare
 v_group public.order_groups%rowtype;
 v_order_id uuid;
 v_shop_owner uuid;
 v_seller_id uuid;
 v_user uuid := (select auth.uid());
 v_current public.order_status;
 v_item record;
 v_parent_status public.order_status;
 v_is_agent boolean := false;
begin
 perform private.require_active_account();
 if v_user is null then raise exception 'not_authenticated'; end if;
 if p_order_group_id is null or p_next_status is null then
   raise exception 'order_group_transition_invalid';
 end if;

 select og.order_id into v_order_id
 from public.order_groups og
 where og.id=p_order_group_id;
 if v_order_id is null then raise exception 'order_group_not_found'; end if;

 perform 1 from public.orders o where o.id=v_order_id for update;
 if not found then raise exception 'order_not_found'; end if;

 select * into v_group
 from public.order_groups
 where id=p_order_group_id
 for update;
 if not found then raise exception 'order_group_not_found'; end if;
 v_current := v_group.status;

 select s.user_id, s.id into v_shop_owner, v_seller_id
 from public.shops sh
 join public.sellers s on s.id=sh.seller_id
 where sh.id=v_group.shop_id;

 if not (private.is_admin() or v_shop_owner=v_user) then
   v_is_agent := private.agent_can_transition(v_user, v_seller_id, p_next_status);
   if not v_is_agent then
     raise exception 'not_authorized' using errcode='42501';
   end if;
 end if;

 if p_next_status='CONFIRMED' and v_current<>'PAID' then raise exception 'invalid_group_transition'; end if;
 if p_next_status='PREPARING' and v_current<>'CONFIRMED' then raise exception 'invalid_group_transition'; end if;
 if p_next_status='READY_FOR_PICKUP' and v_current<>'PREPARING' then raise exception 'invalid_group_transition'; end if;
 if p_next_status='CANCELLED' and v_current not in ('PAID','CONFIRMED','PREPARING') then raise exception 'invalid_group_transition'; end if;
 if p_next_status not in ('CONFIRMED','PREPARING','READY_FOR_PICKUP','CANCELLED') then raise exception 'unsupported_seller_transition'; end if;

 if p_next_status='CANCELLED' then
   -- Refus motivé + code personnel (sauf administrateur, déjà soumis à ses propres contrôles).
   if p_note is null or length(trim(p_note)) < 5 then
     raise exception 'refusal_reason_required';
   end if;
   if not private.is_admin() then
     perform private.require_recent_code();
   end if;

   if exists (
     select 1 from public.order_packages op
     where op.order_group_id=p_order_group_id
       and op.status in ('PICKED_UP','IN_TRANSIT','DELIVERED','RETURNED','DAMAGED','LOST')
   ) then
     raise exception 'group_cancellation_after_dispatch_not_allowed';
   end if;

   if exists (
     select 1
     from public.order_packages op
     join public.package_inventory_consumptions pic on pic.package_id=op.id
     where op.order_group_id=p_order_group_id
   ) then
     raise exception 'group_inventory_already_consumed';
   end if;

   for v_item in
     select oi.product_id, oi.variant_id, sum(oi.quantity)::integer as quantity
     from public.order_items oi
     where oi.order_group_id=p_order_group_id
     group by oi.product_id, oi.variant_id
   loop
     if not public.release_variant_inventory(v_item.product_id,v_item.variant_id,v_item.quantity) then
       raise exception 'reserved_inventory_release_failed';
     end if;
   end loop;
 end if;

 update public.order_groups
 set status=p_next_status
 where id=p_order_group_id;

 if p_next_status='CANCELLED' then
   with cancelled_assignments as (
     update public.delivery_assignments da
     set status='CANCELLED'
     where da.package_id in (
       select op.id from public.order_packages op
       where op.order_group_id=p_order_group_id
     )
       and da.status in ('CREATED','ASSIGNED','ACCEPTED','READY_FOR_PICKUP')
     returning da.id
   )
   insert into public.delivery_assignment_events(assignment_id,actor_id,event_type,metadata)
   select id,v_user,'CANCELLED_BY_SELLER',
          jsonb_build_object('order_group_id',p_order_group_id,'reason',p_note)
   from cancelled_assignments;

   update public.order_packages
   set status='CANCELLED',updated_at=now()
   where order_group_id=p_order_group_id
     and status in ('CREATED','READY_FOR_PICKUP','ASSIGNED','ACCEPTED');

   if not exists (
     select 1 from public.order_groups og
     where og.order_id=v_group.order_id and og.status<>'CANCELLED'
   ) then
     v_parent_status := 'CANCELLED';
   else
     v_parent_status := 'PARTIALLY_FULFILLED';
   end if;

   update public.orders
   set status=v_parent_status,updated_at=now()
   where id=v_group.order_id;

   -- Le client a payé : son remboursement est demandé automatiquement.
   perform private.queue_seller_refusal_refund(p_order_group_id, trim(p_note));
 end if;

 insert into public.order_events(order_id,actor_id,status,metadata)
 values(v_group.order_id,v_user,p_next_status,
   jsonb_build_object('scope','order_group','order_group_id',p_order_group_id,
                      'note',p_note,'by_agent',v_is_agent));

 return p_next_status;
end;
$function$;

-- Remboursement d'une sous-commande refusée : son montant, plus les frais de
-- livraison si toute la commande est désormais annulée. Plafonné à ce qui reste
-- remboursable sur le paiement.
create or replace function private.queue_seller_refusal_refund(p_order_group_id uuid, p_reason text)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_group public.order_groups%rowtype;
  v_order public.orders%rowtype;
  v_payment record;
  v_already numeric;
  v_amount numeric;
  v_id uuid;
begin
  select * into v_group from public.order_groups where id = p_order_group_id;
  select * into v_order from public.orders where id = v_group.order_id;

  select id, amount into v_payment from public.payments
  where order_id = v_group.order_id and status = 'SUCCEEDED'
  order by created_at desc limit 1;
  if not found then
    return null; -- pas encore payé : rien à rembourser
  end if;

  select coalesce(sum(amount),0) into v_already from public.refunds
  where payment_id = v_payment.id and status not in ('REJECTED','CANCELLED');

  v_amount := v_group.subtotal
    + case when v_order.status = 'CANCELLED' then coalesce(v_order.delivery_fee,0) else 0 end;
  v_amount := least(v_amount, v_payment.amount - v_already);
  if v_amount <= 0 then
    return null;
  end if;

  insert into public.refunds(payment_id, order_id, amount, currency, reason, status)
  values (v_payment.id, v_group.order_id, v_amount, 'XOF',
          'Commande refusée par le vendeur : ' || left(p_reason, 300), 'REQUESTED')
  returning id into v_id;

  insert into public.notifications(user_id, type, title, body, data)
  values (v_order.customer_id, 'order_refused_by_seller', 'Commande refusée par le vendeur',
          'Motif : ' || left(p_reason, 200) || '. Votre remboursement de '
          || v_amount::text || ' FCFA est en cours de validation.',
          jsonb_build_object('order_id', v_group.order_id, 'order_group_id', p_order_group_id,
                             'refund_id', v_id));
  return v_id;
end;
$$;
revoke all on function private.queue_seller_refusal_refund(uuid, text) from public, anon, authenticated;
