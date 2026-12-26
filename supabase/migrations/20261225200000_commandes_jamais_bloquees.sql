-- Commandes jamais bloquées (25 déc. 2026).
-- 1. Une boutique qui refuse ne bloque plus la commande des autres boutiques :
--    les groupes et colis annulés ne comptent plus pour passer « Livrée ».
-- 2. Le client peut annuler une commande payée à la livraison tant que rien
--    n'est parti.
-- 3. Une commande jamais acceptée par la boutique : rappel après 24 h,
--    annulation (stock rendu, remboursement si payé) après 48 h. L'équipe
--    peut aussi annuler une boutique d'une commande qui n'est pas partie.
-- 4. Colis rapporté à la boutique : l'équipe peut clore le retour
--    (commande annulée, stock remis, remboursement si payé).
-- 5. Remboursement d'une commande payée à la livraison : clôture manuelle
--    « remboursé en espèces ou Mobile Money » avec une référence.

-- ---------------------------------------------------------------------------
-- Colonnes de suivi
-- ---------------------------------------------------------------------------
-- Heure du dernier changement de statut d'une boutique dans une commande.
-- Les lignes déjà là prennent l'heure de la migration : les commandes en
-- attente aujourd'hui gardent donc 48 h complètes avant toute annulation.
alter table public.order_groups
  add column if not exists status_changed_at timestamptz not null default now(),
  add column if not exists seller_reminded_at timestamptz;

alter table public.order_packages
  add column if not exists return_closed_at timestamptz,
  add column if not exists return_closed_by uuid,
  add column if not exists return_decision text;

create or replace function private.touch_order_group_status_changed_at()
returns trigger
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
begin
  if new.status is distinct from old.status then
    new.status_changed_at := now();
    new.seller_reminded_at := null;
  end if;
  return new;
end;
$function$;
revoke all on function private.touch_order_group_status_changed_at() from public, anon, authenticated;

drop trigger if exists trg_touch_order_group_status_changed_at on public.order_groups;
create trigger trg_touch_order_group_status_changed_at
  before update of status on public.order_groups
  for each row execute function private.touch_order_group_status_changed_at();

-- ---------------------------------------------------------------------------
-- 1. Les groupes et colis annulés ne comptent plus
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.sync_order_after_package_change()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
 v_order_id uuid;
 v_total integer;
 v_delivered integer;
 v_in_transit integer;
begin
 select og.order_id into v_order_id
 from public.order_groups og
 where og.id=new.order_group_id;

 -- Les colis annulés ne comptent pas : la boutique a livré tout le reste.
 select count(*) filter (where op.status<>'CANCELLED')::int,
        count(*) filter (where op.status='DELIVERED')::int,
        count(*) filter (where op.status in ('PICKED_UP','IN_TRANSIT'))::int
 into v_total,v_delivered,v_in_transit
 from public.order_packages op
 where op.order_group_id=new.order_group_id;

 if v_total > 0 and v_delivered = v_total then
   update public.order_groups
   set status='DELIVERED'
   where id=new.order_group_id
     and status <> 'DELIVERED';
 elsif v_in_transit > 0 then
   update public.order_groups
   set status='IN_TRANSIT'
   where id=new.order_group_id
     and status not in ('DELIVERED','CANCELLED');
 end if;

 -- Une boutique qui a refusé (groupe annulé) ne bloque pas les autres.
 select count(*) filter (where og.status<>'CANCELLED')::int,
        count(*) filter (where og.status='DELIVERED')::int
 into v_total,v_delivered
 from public.order_groups og
 where og.order_id=v_order_id;

 if v_total > 0 and v_delivered=v_total then
   update public.orders
   set status='DELIVERED',updated_at=now()
   where id=v_order_id and status not in ('CANCELLED','REFUNDED','DISPUTED');
 elsif exists (
   select 1 from public.order_groups og
   where og.order_id=v_order_id and og.status='IN_TRANSIT'
 ) then
   update public.orders
   set status='IN_TRANSIT',updated_at=now()
   where id=v_order_id and status not in ('DELIVERED','CANCELLED','REFUNDED','DISPUTED');
 end if;

 return new;
end $function$;

CREATE OR REPLACE FUNCTION private.set_order_review_deadline_after_delivery()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_order_id uuid; v_total integer; v_delivered integer; v_latest_delivery timestamptz;
begin
  if new.status::text <> 'DELIVERED'
     or (tg_op='UPDATE' and old.status is not distinct from new.status) then return new; end if;
  select og.order_id into v_order_id from public.order_groups og where og.id=new.order_group_id;
  if v_order_id is null then return new; end if;
  -- Colis annulés et boutiques qui ont refusé : hors du compte.
  select count(*),count(*) filter(where op.status::text='DELIVERED'),max(op.delivered_at)
    into v_total,v_delivered,v_latest_delivery
  from public.order_packages op join public.order_groups og on og.id=op.order_group_id
  where og.order_id=v_order_id
    and op.status::text<>'CANCELLED'
    and og.status::text<>'CANCELLED';
  if v_total>0 and v_total=v_delivered and v_latest_delivery is not null then
    update public.orders set review_deadline_at=v_latest_delivery + interval '7 days',
      completed_at=null,updated_at=now() where id=v_order_id;
  end if;
  return new;
end;
$function$;

CREATE OR REPLACE FUNCTION public.sync_parent_order_status(p_order_id uuid)
 RETURNS order_status
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
 v_status public.order_status;
 v_total int;
 v_paid int;
 v_confirmed int;
 v_preparing int;
 v_ready int;
 v_transit int;
 v_delivered int;
begin
 if not exists (select 1 from public.order_groups where order_id=p_order_id) then return null; end if;
 -- Les boutiques qui ont refusé (groupes annulés) ne comptent pas.
 select count(*) into v_total from public.order_groups where order_id=p_order_id and status<>'CANCELLED';
 if v_total=0 then
   -- Tout est annulé : on ne force rien, la commande garde son statut.
   select status into v_status from public.orders where id=p_order_id;
   return v_status;
 end if;
 select count(*) into v_paid from public.order_groups where order_id=p_order_id and status='PAID';
 select count(*) into v_confirmed from public.order_groups where order_id=p_order_id and status='CONFIRMED';
 select count(*) into v_preparing from public.order_groups where order_id=p_order_id and status='PREPARING';
 select count(*) into v_ready from public.order_groups where order_id=p_order_id and status='READY_FOR_PICKUP';
 select count(*) into v_transit from public.order_groups where order_id=p_order_id and status in ('IN_TRANSIT','DELIVERED');
 select count(*) into v_delivered from public.order_groups where order_id=p_order_id and status='DELIVERED';

 if v_delivered=v_total then v_status='DELIVERED';
 elsif v_transit>0 then v_status='IN_TRANSIT';
 elsif v_ready=v_total then v_status='READY_FOR_PICKUP';
 elsif v_ready>0 or v_preparing>0 then v_status='PREPARING';
 elsif v_confirmed>0 then v_status='CONFIRMED';
 elsif v_paid=v_total then v_status='PAID';
 else
   v_status='PAID';
 end if;

 update public.orders set status=v_status,updated_at=now() where id=p_order_id;
 return v_status;
end;
$function$;

-- Après l'annulation d'une boutique : statut de la commande.
-- Tout annulé → CANCELLED ; le reste déjà livré → DELIVERED (avis et
-- règlement des autres vendeurs) ; sinon PARTIALLY_FULFILLED comme avant.
create or replace function private.order_status_after_group_cancel(p_order_id uuid)
returns public.order_status
language plpgsql
stable
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_total integer;
  v_delivered integer;
begin
  select count(*) filter (where og.status <> 'CANCELLED')::int,
         count(*) filter (where og.status = 'DELIVERED')::int
    into v_total, v_delivered
  from public.order_groups og where og.order_id = p_order_id;
  if v_total = 0 then return 'CANCELLED'; end if;
  if v_delivered = v_total then return 'DELIVERED'; end if;
  return 'PARTIALLY_FULFILLED';
end;
$function$;
revoke all on function private.order_status_after_group_cancel(uuid) from public, anon, authenticated;

-- Délai des avis quand tout ce qui reste est livré.
create or replace function private.refresh_order_review_deadline(p_order_id uuid)
returns void
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare v_total integer; v_delivered integer; v_latest timestamptz;
begin
  select count(*), count(*) filter (where op.status = 'DELIVERED'), max(op.delivered_at)
    into v_total, v_delivered, v_latest
  from public.order_packages op join public.order_groups og on og.id = op.order_group_id
  where og.order_id = p_order_id and op.status <> 'CANCELLED' and og.status <> 'CANCELLED';
  if v_total > 0 and v_total = v_delivered and v_latest is not null then
    update public.orders
       set review_deadline_at = coalesce(review_deadline_at, v_latest + interval '7 days'), updated_at = now()
     where id = p_order_id and completed_at is null;
  end if;
end;
$function$;
revoke all on function private.refresh_order_review_deadline(uuid) from public, anon, authenticated;

-- Refus vendeur : même calcul du statut de la commande (le reste déjà livré
-- passe « Livrée »). Le reste de la fonction ne change pas.
CREATE OR REPLACE FUNCTION public.transition_order_group_status(p_order_group_id uuid, p_next_status order_status, p_note text DEFAULT NULL::text)
 RETURNS order_status
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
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

   v_parent_status := private.order_status_after_group_cancel(v_group.order_id);

   update public.orders
   set status=v_parent_status,updated_at=now()
   where id=v_group.order_id;

   if v_parent_status='DELIVERED' then
     perform private.refresh_order_review_deadline(v_group.order_id);
   end if;

   perform private.queue_seller_refusal_refund(p_order_group_id, trim(p_note));
 end if;

 insert into public.order_events(order_id,actor_id,status,metadata)
 values(v_group.order_id,v_user,p_next_status,
   jsonb_build_object('scope','order_group','order_group_id',p_order_group_id,
                      'note',p_note,'by_agent',v_is_agent));

 return p_next_status;
end;
$function$;

-- Commandes déjà bloquées : tout ce qui reste est livré mais la commande ne
-- l'était pas. (Aucune en ligne au 25 déc. 2026 ; sans effet sinon.)
do $$
declare r record;
begin
  for r in
    select o.id
    from public.orders o
    where o.status not in ('DELIVERED','CANCELLED','REFUNDED','DISPUTED','PENDING_PAYMENT')
      and exists (select 1 from public.order_groups og where og.order_id = o.id and og.status = 'CANCELLED')
      and exists (select 1 from public.order_groups og where og.order_id = o.id and og.status <> 'CANCELLED')
      and not exists (select 1 from public.order_groups og
                      where og.order_id = o.id and og.status not in ('CANCELLED','DELIVERED'))
  loop
    update public.orders set status = 'DELIVERED', updated_at = now() where id = r.id;
    perform private.refresh_order_review_deadline(r.id);
  end loop;
end $$;

-- ---------------------------------------------------------------------------
-- Messages au client quand une boutique est annulée
-- ---------------------------------------------------------------------------
-- La fonction qui annule indique d'où vient l'annulation
-- (app.order_group_cancel_source) : le client n'est plus prévenu d'un
-- « refus de la boutique » quand c'est lui qui a annulé, et « vous serez
-- remboursé(e) » n'apparaît que si la commande a été payée en ligne.
CREATE OR REPLACE FUNCTION private.notify_order_group_status()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_order public.orders%rowtype;
  v_shop text;
  v_seller uuid;
  v_owner uuid;
  v_ref text;
  v_items integer;
  v_title text;
  v_body text;
  v_source text := coalesce(nullif(current_setting('app.order_group_cancel_source', true), ''), 'SELLER');
  v_paid boolean;
begin
  if old.status is not distinct from new.status then return new; end if;
  select * into v_order from public.orders where id = new.order_id;
  select sh.name, sh.seller_id, se.user_id into v_shop, v_seller, v_owner
    from public.shops sh join public.sellers se on se.id = sh.seller_id where sh.id = new.shop_id;
  v_ref := public.order_ref(v_order.order_number);

  if new.status = 'PAID' then
    select coalesce(sum(quantity), 0) into v_items from public.order_items where order_group_id = new.id;
    insert into public.notifications(user_id, type, title, body, data)
    select u, 'new_order', 'Nouvelle commande à préparer',
           'Commande ' || v_ref || ' · ' || v_items || ' article(s) · '
             || replace(to_char(new.subtotal, 'FM999,999,999'), ',', ' ') || ' FCFA'
             || case when v_order.requested_delivery_at is not null
                     then ' · à livrer vers ' || to_char(v_order.requested_delivery_at at time zone 'Africa/Ouagadougou', 'DD/MM HH24"h"MI')
                     else '' end,
           jsonb_build_object('order_id', new.order_id, 'order_group_id', new.id, 'seller', true)
    from (select v_owner as u
          union
          select st.user_id from public.seller_staff st
           where st.seller_id = v_seller and st.status = 'ACTIVE'
             and st.role_code in ('MANAGER', 'VENDEUR', 'PREPARATEUR')) recipients
    where u is not null;
  end if;

  -- Le client a annulé lui-même, ou la commande n'a jamais été payée
  -- (annulation avant paiement, délai dépassé) : le message de la commande suffit.
  if new.status = 'CANCELLED' and (v_source = 'CUSTOMER' or v_order.status = 'PENDING_PAYMENT') then
    return new;
  end if;

  v_title := case new.status::text
    when 'CONFIRMED' then 'Commande confirmée par la boutique'
    when 'PREPARING' then 'Commande en préparation'
    when 'READY_FOR_PICKUP' then 'Commande prête, en attente du livreur'
    when 'CANCELLED' then case v_source
        when 'AUTO' then 'Commande annulée : la boutique n’a pas répondu'
        when 'ADMIN' then 'Commande annulée par le service client'
        when 'RETURN' then 'Commande annulée : colis non livré'
        else 'Commande annulée par la boutique' end
    else null end;
  if v_title is not null then
    v_paid := exists (select 1 from public.payments p
                      where p.order_id = new.order_id and p.status in ('SUCCEEDED', 'PARTIALLY_REFUNDED'));
    v_body := v_shop || ' · commande ' || v_ref
      || case when new.status = 'CANCELLED' and v_paid then ' · vous serez remboursé(e).'
              when new.status = 'CANCELLED' then ' · vous n’avez rien à payer pour cette boutique.'
              else '' end;
    insert into public.notifications(user_id, type, title, body, data)
    values (v_order.customer_id, 'order_group_' || lower(new.status::text), v_title, v_body,
            jsonb_build_object('order_id', new.order_id, 'order_group_id', new.id));
  end if;
  return new;
exception when others then
  return new;
end;
$function$;

-- Prévenir une boutique : propriétaire et équipe qui traite les commandes.
create or replace function private.notify_shop_team(p_shop_id uuid, p_type text, p_title text, p_body text, p_data jsonb)
returns void
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare v_seller uuid; v_owner uuid;
begin
  select sh.seller_id, se.user_id into v_seller, v_owner
    from public.shops sh join public.sellers se on se.id = sh.seller_id where sh.id = p_shop_id;
  insert into public.notifications(user_id, type, title, body, data)
  select u, p_type, p_title, p_body, coalesce(p_data, '{}'::jsonb) || jsonb_build_object('seller', true)
  from (select v_owner as u
        union
        select st.user_id from public.seller_staff st
         where st.seller_id = v_seller and st.status = 'ACTIVE'
           and st.role_code in ('MANAGER', 'VENDEUR', 'PREPARATEUR')) recipients
  where u is not null;
end;
$function$;
revoke all on function private.notify_shop_team(uuid,text,text,text,jsonb) from public, anon, authenticated;

-- Le remboursement mis en file par le refus vendeur porte un texte
-- « refusée par le vendeur » : on le remplace quand la cause est autre.
create or replace function private.relabel_group_refund(p_refund_id uuid, p_reason text, p_title text)
returns void
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare v_amount numeric;
begin
  if p_refund_id is null then return; end if;
  update public.refunds set reason = left(p_reason, 400) where id = p_refund_id
  returning amount into v_amount;
  update public.notifications
     set type = 'order_cancelled_refund', title = p_title,
         body = 'Motif : ' || left(p_reason, 200) || '. Votre remboursement de '
                || v_amount::text || ' FCFA est en cours de validation.'
   where type = 'order_refused_by_seller' and data ->> 'refund_id' = p_refund_id::text;
end;
$function$;
revoke all on function private.relabel_group_refund(uuid,text,text) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Annuler une boutique d'une commande qui n'est pas partie (cœur commun)
-- ---------------------------------------------------------------------------
-- Même nettoyage que le refus vendeur : stock rendu, missions annulées,
-- colis annulés, statut de la commande, remboursement mis en file si la
-- commande a été payée en ligne. p_source : CUSTOMER, ADMIN ou AUTO.
create or replace function private.cancel_order_group_internal(
  p_group_id uuid, p_reason text, p_actor uuid, p_source text)
returns uuid
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_group public.order_groups%rowtype;
  v_order_id uuid;
  v_item record;
  v_parent public.order_status;
  v_refund uuid;
begin
  select og.order_id into v_order_id from public.order_groups og where og.id = p_group_id;
  if v_order_id is null then raise exception 'order_group_not_found'; end if;
  perform 1 from public.orders o where o.id = v_order_id for update;
  select * into v_group from public.order_groups where id = p_group_id for update;

  if v_group.status not in ('PAID','CONFIRMED','PREPARING','READY_FOR_PICKUP') then
    raise exception 'invalid_group_transition';
  end if;
  if exists (select 1 from public.order_packages op
             where op.order_group_id = p_group_id
               and op.status in ('PICKED_UP','IN_TRANSIT','DELIVERED','RETURNED','DAMAGED','LOST'))
     or exists (select 1 from public.delivery_assignments da
                join public.order_packages op on op.id = da.package_id
                where op.order_group_id = p_group_id
                  and da.status in ('PICKED_UP','IN_TRANSIT','DELIVERED','RETURNED','DAMAGED','LOST')) then
    raise exception 'group_cancellation_after_dispatch_not_allowed';
  end if;
  if exists (select 1 from public.order_packages op
             join public.package_inventory_consumptions pic on pic.package_id = op.id
             where op.order_group_id = p_group_id) then
    raise exception 'group_inventory_already_consumed';
  end if;

  for v_item in
    select oi.product_id, oi.variant_id, sum(oi.quantity)::integer as quantity
    from public.order_items oi
    where oi.order_group_id = p_group_id
    group by oi.product_id, oi.variant_id
  loop
    if not public.release_variant_inventory(v_item.product_id, v_item.variant_id, v_item.quantity) then
      raise exception 'reserved_inventory_release_failed';
    end if;
  end loop;

  perform set_config('app.order_group_cancel_source', p_source, true);
  update public.order_groups set status = 'CANCELLED' where id = p_group_id;
  perform set_config('app.order_group_cancel_source', '', true);

  with cancelled_assignments as (
    update public.delivery_assignments da
       set status = 'CANCELLED'
     where da.package_id in (select op.id from public.order_packages op where op.order_group_id = p_group_id)
       and da.status in ('CREATED','ASSIGNED','ACCEPTED','READY_FOR_PICKUP')
    returning da.id
  )
  insert into public.delivery_assignment_events(assignment_id, actor_id, event_type, metadata)
  select id, p_actor, 'CANCELLED_BY_ORDER',
         jsonb_build_object('order_group_id', p_group_id, 'reason', p_reason, 'actor_type', p_source)
  from cancelled_assignments;

  update public.order_packages
     set status = 'CANCELLED', updated_at = now()
   where order_group_id = p_group_id
     and status in ('CREATED','READY_FOR_PICKUP','ASSIGNED','ACCEPTED');

  v_parent := private.order_status_after_group_cancel(v_order_id);
  update public.orders set status = v_parent, updated_at = now() where id = v_order_id;

  if v_parent = 'CANCELLED' then
    -- Toute la commande est annulée : le coupon redevient utilisable.
    with released_coupon_usage as (
      delete from public.coupon_usage where order_id = v_order_id returning coupon_id
    ),
    released_coupon_counts as (
      select coupon_id, count(*)::integer as usage_count from released_coupon_usage group by coupon_id
    )
    update public.coupons c
       set used_count = greatest(0, c.used_count - rc.usage_count)
      from released_coupon_counts rc
     where c.id = rc.coupon_id;
  elsif v_parent = 'DELIVERED' then
    perform private.refresh_order_review_deadline(v_order_id);
  end if;

  v_refund := private.queue_seller_refusal_refund(p_group_id, left(trim(p_reason), 300));

  insert into public.order_events(order_id, actor_id, status, metadata)
  values (v_order_id, p_actor, 'CANCELLED',
          jsonb_build_object('scope', 'order_group', 'order_group_id', p_group_id,
                             'source', 'cancel_order_group', 'reason', p_reason,
                             'actor_type', p_source, 'refund_id', v_refund));
  return v_refund;
end;
$function$;
revoke all on function private.cancel_order_group_internal(uuid,text,uuid,text) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2. Le client annule une commande payée à la livraison
-- ---------------------------------------------------------------------------
create or replace function public.customer_cancel_order(p_order_id uuid, p_reason text)
returns boolean
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_user uuid := (select auth.uid());
  v_order public.orders%rowtype;
  v_reason text := left(trim(coalesce(p_reason, '')), 300);
  v_group record;
  v_ref text;
begin
  perform private.require_active_account();
  if v_user is null then raise exception 'not_authenticated'; end if;
  if length(v_reason) < 3 then raise exception 'cancel_reason_required'; end if;

  select * into v_order from public.orders
   where id = p_order_id and customer_id = v_user
   for update;
  if not found then raise exception 'order_not_found_or_not_authorized'; end if;

  if v_order.status not in ('PAID','CONFIRMED','PREPARING','READY_FOR_PICKUP') then
    raise exception 'order_not_cancellable';
  end if;
  if exists (select 1 from public.payments p
             where p.order_id = p_order_id
               and p.status in ('SUCCEEDED','PARTIALLY_REFUNDED','REFUNDED')) then
    raise exception 'order_payment_already_settled';
  end if;
  if not exists (select 1 from public.payments p
                 where p.order_id = p_order_id and p.provider = 'CASH_ON_DELIVERY'
                   and p.status = 'PROCESSING') then
    raise exception 'only_cash_on_delivery_cancellable';
  end if;
  if exists (select 1 from public.group_buy_members m where m.order_id = p_order_id) then
    raise exception 'group_buy_order_not_cancellable';
  end if;
  if exists (select 1 from public.order_groups og
             where og.order_id = p_order_id
               and og.status not in ('PAID','CONFIRMED','PREPARING','READY_FOR_PICKUP','CANCELLED')) then
    raise exception 'order_already_shipped';
  end if;

  v_ref := public.order_ref(v_order.order_number);
  for v_group in
    select og.id, og.shop_id from public.order_groups og
     where og.order_id = p_order_id and og.status <> 'CANCELLED'
     order by og.id
  loop
    perform private.cancel_order_group_internal(v_group.id, v_reason, v_user, 'CUSTOMER');
    perform private.notify_shop_team(v_group.shop_id, 'order_cancelled_by_customer',
      'Commande annulée par le client',
      'Commande ' || v_ref || ' · le client a annulé avant l’envoi. Motif : ' || left(v_reason, 200)
        || '. Les articles sont remis en stock, ne préparez rien.',
      jsonb_build_object('order_id', p_order_id, 'order_group_id', v_group.id));
  end loop;

  -- Paiement à la livraison : plus rien à encaisser.
  update public.payments
     set status = 'CANCELLED', updated_at = now()
   where order_id = p_order_id and status in ('PENDING','PROCESSING');

  update public.orders set status = 'CANCELLED', updated_at = now()
   where id = p_order_id and status <> 'CANCELLED';

  insert into public.order_events(order_id, actor_id, status, metadata)
  values (p_order_id, v_user, 'CANCELLED',
          jsonb_build_object('source', 'customer_cancel_order', 'reason', v_reason,
                             'cash_on_delivery', true, 'actor_type', 'CUSTOMER'));
  return true;
end;
$function$;
revoke all on function public.customer_cancel_order(uuid,text) from public, anon;
grant execute on function public.customer_cancel_order(uuid,text) to authenticated;

-- ---------------------------------------------------------------------------
-- 3. Commandes jamais acceptées par la boutique
-- ---------------------------------------------------------------------------
-- Rappel à la boutique après 24 h (une seule fois), annulation après 48 h.
-- L'achat groupé pas encore complet n'est pas concerné (la boutique attend).
create or replace function private.process_unconfirmed_order_groups()
returns integer
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  r record;
  v_count integer := 0;
  v_refund uuid;
  v_reason constant text := 'la boutique n’a pas confirmé la commande dans les 48 h';
begin
  -- Annulations d'abord : seulement après un rappel déjà envoyé.
  for r in
    select og.id, og.shop_id, o.order_number
    from public.order_groups og
    join public.orders o on o.id = og.order_id
    left join lateral (
      select g.status, g.closed_at from public.group_buy_members m
      join public.group_buys g on g.id = m.group_buy_id
      where m.order_id = o.id limit 1) gb on true
    where og.status = 'PAID'
      and o.status not in ('PENDING_PAYMENT','CANCELLED','REFUNDED','DISPUTED')
      and og.seller_reminded_at is not null
      and (gb.status is null or gb.status = 'SUCCESS')
      and greatest(og.status_changed_at, coalesce(gb.closed_at, og.status_changed_at)) < now() - interval '48 hours'
    order by og.status_changed_at
    limit 200
  loop
    begin
      v_refund := private.cancel_order_group_internal(r.id, v_reason, null, 'AUTO');
      perform private.relabel_group_refund(v_refund,
        'Commande annulée : ' || v_reason, 'Commande annulée : la boutique n’a pas répondu');
      perform private.notify_shop_team(r.shop_id, 'order_auto_cancelled',
        'Commande annulée automatiquement',
        'Commande ' || public.order_ref(r.order_number)
          || ' · vous ne l’avez pas confirmée dans les 48 h. Elle est annulée et les articles sont remis en stock.',
        jsonb_build_object('order_group_id', r.id));
      v_count := v_count + 1;
    exception when others then
      raise warning 'process_unconfirmed_order_groups: groupe % non annulé (%)', r.id, sqlerrm;
    end;
  end loop;

  -- Rappels : une fois, 24 h après le paiement.
  for r in
    select og.id, og.shop_id, og.order_id, o.order_number
    from public.order_groups og
    join public.orders o on o.id = og.order_id
    left join lateral (
      select g.status, g.closed_at from public.group_buy_members m
      join public.group_buys g on g.id = m.group_buy_id
      where m.order_id = o.id limit 1) gb on true
    where og.status = 'PAID'
      and o.status not in ('PENDING_PAYMENT','CANCELLED','REFUNDED','DISPUTED')
      and og.seller_reminded_at is null
      and (gb.status is null or gb.status = 'SUCCESS')
      and greatest(og.status_changed_at, coalesce(gb.closed_at, og.status_changed_at)) < now() - interval '24 hours'
    limit 500
  loop
    perform private.notify_shop_team(r.shop_id, 'order_confirm_reminder',
      'Commande en attente de votre réponse',
      'Commande ' || public.order_ref(r.order_number)
        || ' · confirmez-la ou refusez-la. Sans réponse, elle sera annulée automatiquement 48 h après le paiement.',
      jsonb_build_object('order_id', r.order_id, 'order_group_id', r.id));
    update public.order_groups set seller_reminded_at = now() where id = r.id;
  end loop;

  return v_count;
end;
$function$;
revoke all on function private.process_unconfirmed_order_groups() from public, anon, authenticated;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    if exists (select 1 from cron.job where jobname = 'cancel-unconfirmed-order-groups') then
      perform cron.unschedule('cancel-unconfirmed-order-groups');
    end if;
    perform cron.schedule('cancel-unconfirmed-order-groups', '*/30 * * * *',
      'select private.process_unconfirmed_order_groups();');
  end if;
end $$;

-- L'équipe annule une boutique d'une commande qui n'est pas partie
-- (refus vendeur possible jusqu'à « Prête »). Action d'argent : code exigé.
create or replace function public.admin_cancel_order_group(p_group_id uuid, p_reason text)
returns uuid
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_user uuid := (select auth.uid());
  v_reason text := left(trim(coalesce(p_reason, '')), 300);
  v_shop uuid;
  v_order uuid;
  v_number bigint;
  v_refund uuid;
begin
  perform private.require_active_account();
  if v_user is null then raise exception 'not_authenticated'; end if;
  if not private.is_admin() then raise exception 'admin_required' using errcode = '42501'; end if;
  perform private.require_recent_code();
  if length(v_reason) < 5 then raise exception 'cancel_reason_required'; end if;

  select og.shop_id, og.order_id, o.order_number into v_shop, v_order, v_number
    from public.order_groups og join public.orders o on o.id = og.order_id
   where og.id = p_group_id;
  if v_shop is null then raise exception 'order_group_not_found'; end if;

  v_refund := private.cancel_order_group_internal(p_group_id, v_reason, v_user, 'ADMIN');
  perform private.relabel_group_refund(v_refund,
    'Commande annulée par le service client : ' || v_reason, 'Commande annulée par le service client');
  perform private.notify_shop_team(v_shop, 'order_cancelled_by_admin',
    'Commande annulée par le service client',
    'Commande ' || public.order_ref(v_number) || ' · motif : ' || left(v_reason, 200)
      || '. Les articles sont remis en stock, ne préparez rien.',
    jsonb_build_object('order_id', v_order, 'order_group_id', p_group_id));
  return v_refund;
end;
$function$;
revoke all on function public.admin_cancel_order_group(uuid,text) from public, anon;
grant execute on function public.admin_cancel_order_group(uuid,text) to authenticated;

-- Liste des commandes (équipe) : on ajoute les boutiques de chaque commande
-- avec leur identifiant, pour pouvoir en annuler une. Le reste ne change pas.
CREATE OR REPLACE FUNCTION public.admin_orders(p_query text DEFAULT NULL::text, p_status text DEFAULT NULL::text, p_limit integer DEFAULT 50, p_offset integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_q text := nullif(trim(coalesce(p_query, '')), '');
begin
  perform private.require_active_account();
  if not coalesce(private.is_admin(), false) then raise exception 'admin_required' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(x order by (x->>'created_at') desc) from (
    select jsonb_build_object(
      'id', o.id, 'ref', public.order_ref(o.order_number), 'status', o.status, 'total', o.total,
      'created_at', o.created_at, 'requested_delivery_at', o.requested_delivery_at,
      'city', o.delivery_address ->> 'city',
      'customer', coalesce(nullif(pr.display_name, ''), trim(coalesce(pr.first_name, '') || ' ' || coalesce(pr.last_name, ''))),
      'shops', (select string_agg(sh.name || ' (' || og.status || ')', ', ') from public.order_groups og
                join public.shops sh on sh.id = og.shop_id where og.order_id = o.id),
      'groups', (select coalesce(jsonb_agg(jsonb_build_object(
                    'id', og.id, 'shop', sh.name, 'status', og.status,
                    'cancellable', og.status in ('PAID','CONFIRMED','PREPARING','READY_FOR_PICKUP')
                      and not exists (select 1 from public.order_packages op
                                      where op.order_group_id = og.id
                                        and op.status in ('PICKED_UP','IN_TRANSIT','DELIVERED','RETURNED','DAMAGED','LOST'))
                      and not exists (select 1 from public.order_packages op
                                      join public.package_inventory_consumptions pic on pic.package_id = op.id
                                      where op.order_group_id = og.id))
                  order by sh.name), '[]'::jsonb)
                 from public.order_groups og join public.shops sh on sh.id = og.shop_id
                 where og.order_id = o.id),
      'paid', exists (select 1 from public.payments pa where pa.order_id = o.id and pa.status = 'SUCCEEDED')) x
    from public.orders o
    left join public.profiles pr on pr.id = o.customer_id
    where (p_status is null or p_status = '' or o.status::text = p_status)
      and (v_q is null
           or public.order_ref(o.order_number) ilike '%' || v_q || '%'
           or o.id::text = v_q
           or pr.display_name ilike '%' || v_q || '%'
           or exists (select 1 from public.order_groups og join public.shops sh on sh.id = og.shop_id
                      where og.order_id = o.id and sh.name ilike '%' || v_q || '%'))
    order by o.created_at desc
    limit least(greatest(coalesce(p_limit, 50), 1), 200) offset greatest(coalesce(p_offset, 0), 0)) s), '[]'::jsonb);
end;
$function$;

-- ---------------------------------------------------------------------------
-- 4. Colis rapporté à la boutique : l'équipe clôt le retour
-- ---------------------------------------------------------------------------
create or replace function public.admin_returned_packages()
returns table(package_id uuid, order_id uuid, order_ref text, order_group_id uuid, shop_name text,
              amount numeric, returned_at timestamptz, return_received_at timestamptz, paid_online boolean)
language plpgsql
stable
security definer
set search_path to 'pg_catalog', 'public'
as $function$
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'admin_required' using errcode = '42501'; end if;
  return query
    select op.id, o.id, public.order_ref(o.order_number), og.id, sh.name,
           (og.subtotal - coalesce(og.discount_amount, 0))::numeric,
           op.updated_at, op.return_received_at,
           exists (select 1 from public.payments p where p.order_id = o.id
                   and p.status in ('SUCCEEDED','PARTIALLY_REFUNDED'))
    from public.order_packages op
    join public.order_groups og on og.id = op.order_group_id
    join public.orders o on o.id = og.order_id
    join public.shops sh on sh.id = og.shop_id
    where op.status = 'RETURNED' and op.return_closed_at is null
    order by op.updated_at desc
    limit 100;
end;
$function$;
revoke all on function public.admin_returned_packages() from public, anon;
grant execute on function public.admin_returned_packages() to authenticated;

-- Décision « REFUND » : la boutique est annulée dans la commande, l'article
-- revient en stock, un remboursement est demandé si la commande a été payée
-- en ligne. « REDELIVER » n'est pas proposé : un colis rapporté a déjà
-- servi son code de livraison et sa mission ; il faut repasser une commande.
create or replace function public.admin_close_returned_package(p_package_id uuid, p_decision text)
returns uuid
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_user uuid := (select auth.uid());
  v_decision text := upper(trim(coalesce(p_decision, '')));
  v_order_id uuid;
  v_pkg public.order_packages%rowtype;
  v_group public.order_groups%rowtype;
  v_order public.orders%rowtype;
  v_item record;
  v_consumed boolean;
  v_parent public.order_status;
  v_refund uuid;
  v_reason constant text := 'colis non livré, rapporté à la boutique';
begin
  perform private.require_active_account();
  if v_user is null then raise exception 'not_authenticated'; end if;
  if not private.is_admin() then raise exception 'admin_required' using errcode = '42501'; end if;
  perform private.require_recent_code();
  if v_decision = 'REDELIVER' then raise exception 'redeliver_not_available'; end if;
  if v_decision <> 'REFUND' then raise exception 'invalid_decision'; end if;

  select og.order_id into v_order_id
    from public.order_packages op join public.order_groups og on og.id = op.order_group_id
   where op.id = p_package_id;
  if v_order_id is null then raise exception 'package_not_found'; end if;
  select * into v_order from public.orders where id = v_order_id for update;

  select * into v_pkg from public.order_packages where id = p_package_id for update;
  if v_pkg.status <> 'RETURNED' or v_pkg.return_closed_at is not null then
    raise exception 'return_not_open';
  end if;
  select * into v_group from public.order_groups where id = v_pkg.order_group_id for update;
  if v_group.status in ('CANCELLED','REFUNDED') then raise exception 'return_not_open'; end if;
  if v_order.status in ('CANCELLED','REFUNDED') then raise exception 'return_not_open'; end if;

  -- Stock : l'article est revenu. S'il avait été sorti du stock au départ du
  -- livreur, on le remet ; sinon on libère seulement la réservation.
  v_consumed := exists (select 1 from public.package_inventory_consumptions pic where pic.package_id = p_package_id);
  for v_item in
    select oi.product_id, oi.variant_id, sum(oi.quantity)::integer as quantity
    from public.order_items oi where oi.order_group_id = v_group.id
    group by oi.product_id, oi.variant_id
  loop
    if v_consumed then
      if v_item.variant_id is not null
         and exists (select 1 from public.product_variant_inventory vi where vi.variant_id = v_item.variant_id) then
        update public.product_variant_inventory
           set quantity = quantity + v_item.quantity, updated_at = now()
         where variant_id = v_item.variant_id;
      else
        update public.inventory
           set quantity = quantity + v_item.quantity, updated_at = now()
         where product_id = v_item.product_id;
      end if;
      insert into public.inventory_movements(product_id, variant_id, quantity_delta, reason, reference_id, created_by, note)
      values (v_item.product_id, v_item.variant_id, v_item.quantity, 'ORDER_RETURNED', p_package_id, v_user,
              'Colis rapporté à la boutique, retour clos par l’équipe');
    else
      perform public.release_variant_inventory(v_item.product_id, v_item.variant_id, v_item.quantity);
    end if;
  end loop;

  -- Les autres colis de cette boutique qui ne sont pas partis sont annulés.
  with cancelled_assignments as (
    update public.delivery_assignments da
       set status = 'CANCELLED'
     where da.package_id in (select op.id from public.order_packages op where op.order_group_id = v_group.id)
       and da.status in ('CREATED','ASSIGNED','ACCEPTED','READY_FOR_PICKUP')
    returning da.id
  )
  insert into public.delivery_assignment_events(assignment_id, actor_id, event_type, metadata)
  select id, v_user, 'CANCELLED_BY_ORDER',
         jsonb_build_object('order_group_id', v_group.id, 'reason', v_reason, 'actor_type', 'ADMIN')
  from cancelled_assignments;
  update public.order_packages
     set status = 'CANCELLED', updated_at = now()
   where order_group_id = v_group.id
     and status in ('CREATED','READY_FOR_PICKUP','ASSIGNED','ACCEPTED');

  update public.order_packages
     set return_closed_at = now(), return_closed_by = v_user, return_decision = 'REFUND', updated_at = now()
   where id = p_package_id;

  perform set_config('app.order_group_cancel_source', 'RETURN', true);
  update public.order_groups set status = 'CANCELLED' where id = v_group.id;
  perform set_config('app.order_group_cancel_source', '', true);

  v_parent := private.order_status_after_group_cancel(v_order.id);
  update public.orders set status = v_parent, updated_at = now() where id = v_order.id;
  if v_parent = 'DELIVERED' then
    perform private.refresh_order_review_deadline(v_order.id);
  end if;

  v_refund := private.queue_seller_refusal_refund(v_group.id, v_reason);
  perform private.relabel_group_refund(v_refund, 'Commande annulée : ' || v_reason,
    'Commande annulée : colis non livré');

  insert into public.delivery_events(package_id, actor_id, status, metadata)
  values (p_package_id, v_user, 'RETURNED',
          jsonb_build_object('return_closed', true, 'decision', 'REFUND', 'refund_id', v_refund));
  insert into public.order_events(order_id, actor_id, status, metadata)
  values (v_order.id, v_user, 'CANCELLED',
          jsonb_build_object('scope', 'order_group', 'order_group_id', v_group.id,
                             'source', 'admin_close_returned_package', 'reason', v_reason,
                             'actor_type', 'ADMIN', 'refund_id', v_refund));

  perform private.notify_shop_team(v_group.shop_id, 'package_return_closed',
    'Retour clos par le service client',
    'Commande ' || public.order_ref(v_order.order_number)
      || ' · le colis rapporté est remis en stock et la commande est annulée pour votre boutique.',
    jsonb_build_object('order_id', v_order.id, 'order_group_id', v_group.id, 'package_id', p_package_id));
  return v_refund;
end;
$function$;
revoke all on function public.admin_close_returned_package(uuid,text) from public, anon;
grant execute on function public.admin_close_returned_package(uuid,text) to authenticated;

-- ---------------------------------------------------------------------------
-- 5. Remboursement d'une commande payée à la livraison
-- ---------------------------------------------------------------------------
-- Clôture manuelle aussi pour CASH_ON_DELIVERY (remboursé en espèces ou par
-- Mobile Money, référence obligatoire). Mêmes écritures que CinetPay.
CREATE OR REPLACE FUNCTION public.admin_complete_manual_refund(p_refund_id uuid, p_provider_reference text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
declare
  v_provider text;
  v_status text;
begin
  if auth.uid() is null or not private.is_owner() then
    raise exception 'ADMIN_REQUIRED' using errcode = '42501';
  end if;
  if nullif(trim(p_provider_reference),'') is null then
    raise exception 'provider_reference_required';
  end if;

  select p.provider, r.status into v_provider, v_status
  from public.refunds r join public.payments p on p.id = r.payment_id
  where r.id = p_refund_id for update of r;
  if not found then raise exception 'refund_not_found'; end if;
  if v_provider not in ('CINETPAY','CASH_ON_DELIVERY') then raise exception 'manual_completion_not_for_provider'; end if;
  if v_status not in ('APPROVED','PROCESSING','FAILED') then raise exception 'refund_not_completable'; end if;

  if not exists (
    select 1 from public.refund_allocations ra
    join public.refunds r on r.id = ra.refund_id
    where ra.refund_id = p_refund_id
    group by ra.refund_id, r.amount
    having count(*) > 0 and sum(ra.customer_amount) = r.amount
  ) then
    raise exception 'refund_allocations_required_or_unbalanced';
  end if;

  perform public.complete_refund(p_refund_id, trim(p_provider_reference));
  perform public.reconcile_refund_accounting(p_refund_id);
  return true;
end;
$function$;

-- ---------------------------------------------------------------------------
-- Raison de l'annulation montrée au client
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.my_order_cancel_reason(p_order_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare r text;
begin
  if not exists (select 1 from public.orders
                 where id = p_order_id and customer_id = (select auth.uid())) then
    return null;
  end if;
  select case
           when e.metadata ->> 'reason' = 'expired_after_24h' then 'EXPIRED'
           when e.metadata ->> 'actor_type' = 'CUSTOMER'
                and coalesce((e.metadata ->> 'cash_on_delivery')::boolean, false) then 'CUSTOMER_COD'
           when e.metadata ->> 'actor_type' = 'CUSTOMER' then 'CUSTOMER'
           when e.metadata ->> 'actor_type' = 'AUTO' then 'SHOP_NO_ANSWER'
           when e.metadata ->> 'actor_type' = 'ADMIN' then 'SUPPORT'
           else 'OTHER'
         end
    into r
  from public.order_events e
  where e.order_id = p_order_id and e.status::text = 'CANCELLED'
  order by e.created_at desc, e.id desc
  limit 1;
  return r;
end;
$function$;
