-- Fonctions appelées par l'application mais absentes de la base en ligne :
-- suivi de livraison, confirmation de réception, annulation avant
-- ramassage (paiement à la livraison compris), réglages de la plateforme,
-- état d'un achat groupé. Réécrites pour le schéma actuel (décembre) :
-- l'achat groupé passe par group_buy_members et son déclencheur sur
-- orders, plus par group_buy_orders.

-- 1. Suivi de livraison d'une commande ---------------------------------------
CREATE OR REPLACE FUNCTION private.get_customer_order_delivery_assignments(
  p_order_id uuid
)
RETURNS TABLE (
  package_id uuid,
  order_group_id uuid,
  shop_id uuid,
  shop_name text,
  package_status text,
  picked_up_at timestamptz,
  delivered_at timestamptz,
  package_updated_at timestamptz,
  assignment_id uuid,
  assignment_status text,
  assigned_at timestamptz,
  accepted_at timestamptz,
  assignment_completed_at timestamptz,
  courier_id uuid,
  courier_latitude double precision,
  courier_longitude double precision,
  courier_accuracy_m numeric,
  courier_recorded_at timestamptz
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_user_id uuid := (SELECT auth.uid());
BEGIN
  PERFORM private.require_active_account();

  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'not_authenticated' USING errcode = '42501';
  END IF;

  IF p_order_id IS NULL OR NOT EXISTS (
    SELECT 1
    FROM public.orders o
    WHERE o.id = p_order_id
      AND o.customer_id = v_user_id
  ) THEN
    RAISE EXCEPTION 'order_not_found_or_not_owned' USING errcode = '42501';
  END IF;

  RETURN QUERY
  SELECT
    op.id,
    og.id,
    og.shop_id,
    sh.name,
    op.status::text,
    op.picked_up_at,
    op.delivered_at,
    op.updated_at,
    da.id,
    da.status::text,
    da.assigned_at,
    da.accepted_at,
    da.completed_at,
    CASE
      WHEN da.status::text IN ('ASSIGNED', 'ACCEPTED', 'PICKED_UP', 'IN_TRANSIT')
       AND op.status::text IN ('READY_FOR_PICKUP', 'PICKED_UP', 'IN_TRANSIT')
      THEN da.courier_id
      ELSE NULL
    END,
    loc.latitude,
    loc.longitude,
    loc.accuracy_m,
    loc.recorded_at
  FROM public.orders o
  JOIN public.order_groups og
    ON og.order_id = o.id
  JOIN public.order_packages op
    ON op.order_group_id = og.id
  LEFT JOIN public.shops sh
    ON sh.id = og.shop_id
  LEFT JOIN LATERAL (
    SELECT da0.*
    FROM public.delivery_assignments da0
    WHERE da0.package_id = op.id
    ORDER BY
      CASE
        WHEN da0.status::text IN ('ASSIGNED', 'ACCEPTED', 'PICKED_UP', 'IN_TRANSIT')
        THEN 0
        ELSE 1
      END,
      da0.assigned_at DESC NULLS LAST,
      da0.id DESC
    LIMIT 1
  ) da ON TRUE
  LEFT JOIN LATERAL (
    SELECT
      public.st_y(cl.location::public.geometry)::double precision AS latitude,
      public.st_x(cl.location::public.geometry)::double precision AS longitude,
      cl.accuracy_m,
      cl.recorded_at
    FROM public.courier_locations cl
    WHERE cl.courier_id = da.courier_id
      AND da.status::text IN ('ASSIGNED', 'ACCEPTED', 'PICKED_UP', 'IN_TRANSIT')
      AND op.status::text IN ('READY_FOR_PICKUP', 'PICKED_UP', 'IN_TRANSIT')
      AND og.status::text <> 'CANCELLED'
      AND o.status::text NOT IN ('CANCELLED', 'REFUNDED')
    ORDER BY cl.recorded_at DESC, cl.id DESC
    LIMIT 1
  ) loc ON TRUE
  WHERE o.id = p_order_id
    AND o.customer_id = v_user_id
  ORDER BY op.created_at, op.id;
END;
$function$;

REVOKE ALL ON FUNCTION private.get_customer_order_delivery_assignments(uuid)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.get_customer_order_delivery_assignments(uuid)
  TO authenticated;

COMMENT ON FUNCTION private.get_customer_order_delivery_assignments(uuid) IS
  'Returns delivery assignment and only the latest active courier location for an order owned by the authenticated customer.';

CREATE OR REPLACE FUNCTION public.get_customer_order_delivery_assignments(
  p_order_id uuid
)
RETURNS TABLE (
  package_id uuid,
  order_group_id uuid,
  shop_id uuid,
  shop_name text,
  package_status text,
  picked_up_at timestamptz,
  delivered_at timestamptz,
  package_updated_at timestamptz,
  assignment_id uuid,
  assignment_status text,
  assigned_at timestamptz,
  accepted_at timestamptz,
  assignment_completed_at timestamptz,
  courier_id uuid,
  courier_latitude double precision,
  courier_longitude double precision,
  courier_accuracy_m numeric,
  courier_recorded_at timestamptz
)
LANGUAGE sql
SECURITY INVOKER
SET search_path = ''
AS $function$
  SELECT *
  FROM private.get_customer_order_delivery_assignments(p_order_id);
$function$;

REVOKE ALL ON FUNCTION public.get_customer_order_delivery_assignments(uuid)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_customer_order_delivery_assignments(uuid)
  TO authenticated;

COMMENT ON FUNCTION public.get_customer_order_delivery_assignments(uuid) IS
  'Customer-scoped delivery tracking RPC; ownership and courier-location visibility are enforced by a private helper.';

-- 2. Confirmation de réception -------------------------------------------------
CREATE OR REPLACE FUNCTION private.confirm_customer_order_received(
  p_order_id uuid
)
RETURNS timestamptz
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_user_id uuid := (SELECT auth.uid());
  v_order public.orders%ROWTYPE;
  v_confirmed_at timestamptz;
BEGIN
  PERFORM private.require_active_account();

  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'not_authenticated' USING errcode = '42501';
  END IF;

  SELECT *
  INTO v_order
  FROM public.orders
  WHERE id = p_order_id
    AND customer_id = v_user_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'order_not_found_or_not_owned' USING errcode = '42501';
  END IF;

  IF v_order.status <> 'DELIVERED' THEN
    RAISE EXCEPTION 'order_not_delivered';
  END IF;

  IF v_order.review_deadline_at IS NULL
     OR now() > v_order.review_deadline_at THEN
    RAISE EXCEPTION 'receipt_confirmation_window_expired';
  END IF;

  -- Idempotent: a repeated tap returns the existing confirmation timestamp.
  IF v_order.completed_at IS NOT NULL THEN
    RETURN v_order.completed_at;
  END IF;

  v_confirmed_at := now();

  UPDATE public.orders
  SET completed_at = v_confirmed_at,
      updated_at = v_confirmed_at
  WHERE id = p_order_id
    AND customer_id = v_user_id
    AND completed_at IS NULL;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'order_receipt_confirmation_conflict';
  END IF;

  INSERT INTO public.order_events(order_id, actor_id, status, metadata)
  VALUES (
    p_order_id,
    v_user_id,
    'DELIVERED',
    jsonb_build_object(
      'source', 'customer_app',
      'action', 'CUSTOMER_CONFIRMED_RECEIPT',
      'confirmed_at', v_confirmed_at
    )
  );

  RETURN v_confirmed_at;
END;
$function$;

REVOKE ALL ON FUNCTION private.confirm_customer_order_received(uuid)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.confirm_customer_order_received(uuid)
  TO authenticated;

COMMENT ON FUNCTION private.confirm_customer_order_received(uuid) IS
  'Allows only the owning active customer to confirm receipt of a delivered order during the existing review window. The review deadline is never extended.';

CREATE OR REPLACE FUNCTION public.confirm_customer_order_received(
  p_order_id uuid
)
RETURNS timestamptz
LANGUAGE sql
SECURITY INVOKER
SET search_path = ''
AS $function$
  SELECT private.confirm_customer_order_received(p_order_id);
$function$;

REVOKE ALL ON FUNCTION public.confirm_customer_order_received(uuid)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.confirm_customer_order_received(uuid)
  TO authenticated;

-- 3. Réglages non financiers de la plateforme ---------------------------------
insert into public.platform_settings(key, value)
values
  (
    'platform_profile',
    jsonb_build_object(
      'name', 'Marketplace Multiservices Burkina',
      'country_code', 'BF',
      'currency', 'XOF',
      'locale', 'fr',
      'timezone', 'Africa/Ouagadougou'
    )
  ),
  (
    'support_contacts',
    jsonb_build_object('phone', '', 'whatsapp', '', 'email', '')
  ),
  (
    'public_announcement',
    jsonb_build_object(
      'enabled', false,
      'title', '',
      'message', '',
      'severity', 'info'
    )
  )
on conflict (key) do nothing;

create or replace function public.admin_upsert_marketplace_setting(
  p_key text,
  p_value jsonb
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid := (select auth.uid());
  v_key text := nullif(pg_catalog.btrim(p_key), '');
  v_value jsonb;
  v_name text;
  v_phone text;
  v_whatsapp text;
  v_email text;
  v_enabled boolean;
  v_title text;
  v_message text;
  v_severity text;
begin
  if v_user is null then
    raise exception 'not_authenticated' using errcode = '28000';
  end if;

  if not (select private.is_admin()) then
    raise exception 'admin_access_required' using errcode = '42501';
  end if;

  if v_key is null or p_value is null or pg_catalog.jsonb_typeof(p_value) <> 'object' then
    raise exception 'invalid_setting_payload' using errcode = '22023';
  end if;

  case v_key
    when 'platform_profile' then
      v_name := nullif(pg_catalog.btrim(p_value ->> 'name'), '');
      if v_name is null or pg_catalog.char_length(v_name) > 80 then
        raise exception 'invalid_platform_name' using errcode = '22023';
      end if;

      -- Burkina Faso-specific identity is deliberately fixed in this first version.
      v_value := pg_catalog.jsonb_build_object(
        'name', v_name,
        'country_code', 'BF',
        'currency', 'XOF',
        'locale', 'fr',
        'timezone', 'Africa/Ouagadougou'
      );

    when 'support_contacts' then
      v_phone := nullif(pg_catalog.btrim(p_value ->> 'phone'), '');
      v_whatsapp := nullif(pg_catalog.btrim(p_value ->> 'whatsapp'), '');
      v_email := nullif(pg_catalog.btrim(p_value ->> 'email'), '');

      if (v_phone is not null and
          (pg_catalog.char_length(v_phone) > 30 or v_phone !~ '^[+0-9][0-9 ()-]{5,28}$'))
         or (v_whatsapp is not null and
          (pg_catalog.char_length(v_whatsapp) > 30 or v_whatsapp !~ '^[+0-9][0-9 ()-]{5,28}$'))
         or (v_email is not null and
          (pg_catalog.char_length(v_email) > 254 or v_email !~* '^[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}$')) then
        raise exception 'invalid_support_contact' using errcode = '22023';
      end if;

      v_value := pg_catalog.jsonb_build_object(
        'phone', coalesce(v_phone, ''),
        'whatsapp', coalesce(v_whatsapp, ''),
        'email', coalesce(v_email, '')
      );

    when 'public_announcement' then
      if pg_catalog.jsonb_typeof(p_value -> 'enabled') is distinct from 'boolean' then
        raise exception 'invalid_announcement_enabled' using errcode = '22023';
      end if;

      v_enabled := (p_value ->> 'enabled')::boolean;
      v_title := coalesce(pg_catalog.btrim(p_value ->> 'title'), '');
      v_message := coalesce(pg_catalog.btrim(p_value ->> 'message'), '');
      v_severity := coalesce(p_value ->> 'severity', 'info');

      if pg_catalog.char_length(v_title) > 120
         or pg_catalog.char_length(v_message) > 600
         or v_severity not in ('info', 'warning', 'success')
         or (v_enabled and (v_title = '' or v_message = '')) then
        raise exception 'invalid_public_announcement' using errcode = '22023';
      end if;

      v_value := pg_catalog.jsonb_build_object(
        'enabled', v_enabled,
        'title', v_title,
        'message', v_message,
        'severity', v_severity
      );

    else
      -- Financial settings and all payment-related keys
      -- cannot be changed through this operational settings endpoint.
      raise exception 'setting_not_editable' using errcode = '22023';
  end case;

  insert into public.platform_settings(key, value, updated_by, updated_at)
  values (v_key, v_value, v_user, pg_catalog.now())
  on conflict (key) do update
    set value = excluded.value,
        updated_by = excluded.updated_by,
        updated_at = excluded.updated_at;

  insert into public.audit_logs(actor_id, action, entity_type, entity_id, metadata)
  values (
    v_user,
    'ADMIN_PLATFORM_SETTING_UPDATED',
    'platform_setting',
    null,
    pg_catalog.jsonb_build_object('key', v_key)
  );

  return true;
end;
$function$;

revoke all on function public.admin_upsert_marketplace_setting(text, jsonb)
  from public, anon;
grant execute on function public.admin_upsert_marketplace_setting(text, jsonb)
  to authenticated;

-- 4. Annulation par le client avant ramassage ---------------------------------
-- Possible tant qu'aucun livreur n'a récupéré un colis. Un paiement à la
-- livraison pas encore encaissé est simplement annulé ; un paiement en ligne
-- réussi donne une demande de remboursement suivie par l'administration.

create or replace function public.get_my_order_cancel_eligibility(p_order_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select exists (
    select 1
    from public.orders o
    where o.id = p_order_id
      and o.customer_id = (select auth.uid())
      and o.status::text in (
        'PENDING_PAYMENT','PAID','CONFIRMED','PREPARING','READY_FOR_PICKUP'
      )
      and not exists (
        select 1
        from public.order_groups og
        join public.order_packages op on op.order_group_id = og.id
        where og.order_id = o.id
          and op.status::text in (
            'PICKED_UP','IN_TRANSIT','DELIVERED','RETURNED','DAMAGED','LOST'
          )
      )
      and not exists (
        select 1
        from public.delivery_assignments da
        join public.order_packages op on op.id = da.package_id
        join public.order_groups og on og.id = op.order_group_id
        where og.order_id = o.id
          and da.status::text in (
            'PICKED_UP','IN_TRANSIT','DELIVERED','RETURNED','DAMAGED','LOST'
          )
      )
      and not exists (
        select 1
        from public.order_groups og
        join public.order_packages op on op.order_group_id = og.id
        join public.package_inventory_consumptions pic on pic.package_id = op.id
        where og.order_id = o.id
      )
  );
$function$;

revoke all on function public.get_my_order_cancel_eligibility(uuid)
  from public, anon;
grant execute on function public.get_my_order_cancel_eligibility(uuid)
  to authenticated;

create or replace function public.cancel_customer_order_before_pickup(
  p_order_id uuid,
  p_reason text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid := (select auth.uid());
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
  v_order public.orders%rowtype;
  v_item record;
  v_payment record;
  v_refunded numeric;
  v_refund_inflight boolean;
  v_refund_remaining numeric;
  v_refund_queued boolean := false;
begin
  perform private.require_active_account();

  if v_user is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  if p_order_id is null or v_reason is null or char_length(v_reason) > 500 then
    raise exception 'cancellation_reason_required' using errcode = '22023';
  end if;

  if not exists (
    select 1 from public.orders
    where id = p_order_id and customer_id = v_user
  ) then
    raise exception 'order_not_found_or_not_owned' using errcode = '42501';
  end if;

  -- Même ordre de verrouillage que les retours de paiement et le ramassage :
  -- paiement, affectation, colis, commande.
  perform 1 from public.payments p
  where p.order_id = p_order_id
  order by p.id
  for update;

  perform 1
  from public.delivery_assignments da
  join public.order_packages op on op.id = da.package_id
  join public.order_groups og on og.id = op.order_group_id
  where og.order_id = p_order_id
  order by da.id
  for update of da;

  perform 1
  from public.order_packages op
  join public.order_groups og on og.id = op.order_group_id
  where og.order_id = p_order_id
  order by op.id
  for update of op;

  select * into v_order
  from public.orders
  where id = p_order_id and customer_id = v_user
  for update;

  if v_order.status::text = 'CANCELLED' then
    return true;
  end if;

  if v_order.status::text = 'PENDING_PAYMENT' then
    return public.cancel_unpaid_order(p_order_id);
  end if;

  if v_order.status::text not in ('PAID','CONFIRMED','PREPARING','READY_FOR_PICKUP') then
    raise exception 'order_not_cancellable_at_current_status' using errcode = '22023';
  end if;

  if exists (
    select 1
    from public.order_groups og
    join public.order_packages op on op.order_group_id = og.id
    where og.order_id = p_order_id
      and op.status::text in ('PICKED_UP','IN_TRANSIT','DELIVERED','RETURNED','DAMAGED','LOST')
  ) or exists (
    select 1
    from public.delivery_assignments da
    join public.order_packages op on op.id = da.package_id
    join public.order_groups og on og.id = op.order_group_id
    where og.order_id = p_order_id
      and da.status::text in ('PICKED_UP','IN_TRANSIT','DELIVERED','RETURNED','DAMAGED','LOST')
  ) then
    raise exception 'order_already_picked_up_cannot_cancel' using errcode = '22023';
  end if;

  if exists (
    select 1
    from public.order_groups og
    join public.order_packages op on op.order_group_id = og.id
    join public.package_inventory_consumptions pic on pic.package_id = op.id
    where og.order_id = p_order_id
  ) then
    raise exception 'order_inventory_already_consumed_cannot_cancel' using errcode = '22023';
  end if;

  -- Il faut soit un paiement en ligne réussi, soit un paiement à la
  -- livraison pas encore encaissé.
  if not exists (
    select 1 from public.payments p
    where p.order_id = p_order_id
      and (p.status::text in ('SUCCEEDED','PARTIALLY_REFUNDED')
           or (p.provider::text = 'CASH_ON_DELIVERY'
               and p.status::text in ('PENDING','PROCESSING')))
  ) then
    raise exception 'successful_payment_not_found' using errcode = '22023';
  end if;

  for v_item in
    select oi.product_id, oi.variant_id, sum(oi.quantity)::integer as qty
    from public.order_items oi
    join public.order_groups og on og.id = oi.order_group_id
    where og.order_id = p_order_id
      and oi.product_id is not null
    group by oi.product_id, oi.variant_id
  loop
    if not public.release_variant_inventory(v_item.product_id, v_item.variant_id, v_item.qty) then
      raise exception 'reserved_inventory_release_failed';
    end if;
  end loop;

  with cancelled_assignments as (
    update public.delivery_assignments da
    set status = 'CANCELLED'
    where da.package_id in (
      select op.id
      from public.order_packages op
      join public.order_groups og on og.id = op.order_group_id
      where og.order_id = p_order_id
    )
      and da.status::text in ('CREATED','ASSIGNED','ACCEPTED','READY_FOR_PICKUP')
    returning da.id
  )
  insert into public.delivery_assignment_events(assignment_id, actor_id, event_type, metadata)
  select id, v_user, 'CANCELLED_BY_ORDER',
         jsonb_build_object('order_id', p_order_id, 'reason', v_reason, 'actor_type', 'CUSTOMER')
  from cancelled_assignments;

  update public.order_packages op
  set status = 'CANCELLED', updated_at = now()
  from public.order_groups og
  where og.id = op.order_group_id
    and og.order_id = p_order_id
    and op.status::text in ('CREATED','READY_FOR_PICKUP','ASSIGNED','ACCEPTED');

  update public.order_groups
  set status = 'CANCELLED'
  where order_id = p_order_id
    and status::text <> 'CANCELLED';

  with released_coupon_usage as (
    delete from public.coupon_usage
    where order_id = p_order_id
    returning coupon_id
  ),
  released_coupon_counts as (
    select coupon_id, count(*)::integer as usage_count
    from released_coupon_usage
    group by coupon_id
  )
  update public.coupons c
  set used_count = greatest(0, c.used_count - rc.usage_count)
  from released_coupon_counts rc
  where c.id = rc.coupon_id;

  -- Paiement à la livraison pas encore encaissé : rien à rembourser.
  update public.payments p
  set status = 'CANCELLED', updated_at = now()
  where p.order_id = p_order_id
    and p.provider::text = 'CASH_ON_DELIVERY'
    and p.status::text in ('PENDING','PROCESSING');

  -- Paiement en ligne réussi : demande de remboursement dans le registre.
  for v_payment in
    select p.id, p.amount, p.currency
    from public.payments p
    where p.order_id = p_order_id
      and p.status::text in ('SUCCEEDED','PARTIALLY_REFUNDED')
  loop
    select
      coalesce(sum(r.amount) filter (where r.status = 'COMPLETED'), 0),
      coalesce(bool_or(r.status in ('REQUESTED','APPROVED','PENDING','PROCESSING')), false)
    into v_refunded, v_refund_inflight
    from public.refunds r
    where r.payment_id = v_payment.id
      and r.status not in ('REJECTED','CANCELLED');

    v_refund_remaining := greatest(0, v_payment.amount - v_refunded);
    if not v_refund_inflight and v_refund_remaining > 0 then
      insert into public.refunds(payment_id, order_id, amount, currency, reason, status)
      values (v_payment.id, p_order_id, v_refund_remaining, v_payment.currency,
              'Annulation par le client avant ramassage : ' || v_reason, 'REQUESTED');
      v_refund_queued := true;
    end if;
  end loop;

  -- Le déclencheur sur orders met à jour l'achat groupé éventuel.
  update public.orders
  set status = 'CANCELLED', updated_at = now()
  where id = p_order_id;

  insert into public.order_events(order_id, actor_id, status, metadata)
  values (p_order_id, v_user, 'CANCELLED', jsonb_build_object(
    'source', 'customer_cancel_before_pickup',
    'reason', v_reason,
    'refund_state', case when v_refund_queued then 'REQUESTED' else 'NONE' end));

  return true;
end;
$function$;

revoke all on function public.cancel_customer_order_before_pickup(uuid, text)
  from public, anon;
grant execute on function public.cancel_customer_order_before_pickup(uuid, text)
  to authenticated;

-- 5. État d'un achat groupé vu depuis la commande ----------------------------
drop function if exists public.get_my_group_buy_order_status(uuid);

create function public.get_my_group_buy_order_status(p_order_id uuid)
returns table (
  group_buy_id uuid,
  product_id uuid,
  group_title text,
  group_price numeric,
  group_status text,
  order_status text,
  member_status text,
  paid_buyers integer,
  minimum_buyers integer,
  group_deadline_at timestamptz,
  activity jsonb
)
language sql
stable
security definer
set search_path = ''
as $function$
  select g.id, g.product_id, coalesce(g.title, p.name), g.group_price,
         g.status, o.status::text, m.status,
         coalesce(g.current_quantity, 0), coalesce(g.target_quantity, 2),
         g.ends_at, '[]'::jsonb
  from public.group_buy_members m
  join public.group_buys g on g.id = m.group_buy_id
  join public.orders o on o.id = m.order_id
  left join public.products p on p.id = g.product_id
  where m.order_id = p_order_id
    and m.user_id = (select auth.uid())
    and o.customer_id = (select auth.uid())
  limit 1;
$function$;

revoke all on function public.get_my_group_buy_order_status(uuid) from public, anon;
grant execute on function public.get_my_group_buy_order_status(uuid) to authenticated;
