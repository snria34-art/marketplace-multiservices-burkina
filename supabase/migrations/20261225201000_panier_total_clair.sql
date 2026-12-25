-- Panier et page de commande : le client voit le vrai total avant de commander.
--
-- 1) public.checkout_preview : calcule, sans rien écrire, exactement ce que
--    checkout_cart facturera pour ce panier et cette adresse :
--    articles (prix actuels, prix de gros compris), suppléments des plats
--    (ajoutés à la commande par le déclencheur
--    apply_restaurant_customization_totals), frais de livraison, réduction du
--    coupon et total à payer. Un coupon refusé ne lève pas d'erreur : son motif
--    est renvoyé dans coupon_error.
-- 2) public.checkout_cart : un coupon qui ne concerne aucun article du panier
--    (coupon d'une autre boutique) est refusé (« coupon_not_applicable ») au
--    lieu d'être consommé pour 0 F.

-- 1) Aperçu du total ---------------------------------------------------------
create or replace function public.checkout_preview(
  p_cart_id uuid,
  p_address_id uuid,
  p_coupon_code text default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $function$
declare
  v_user uuid := (select auth.uid());
  v_address public.delivery_addresses%rowtype;
  v_coupon public.coupons%rowtype;
  v_use_coupon boolean := false;
  v_coupon_error text;
  v_item record;
  v_line numeric := 0;
  v_items_total numeric := 0;
  v_extras_total numeric := 0;
  v_coupon_base numeric := 0;
  v_discount numeric := 0;
  v_fee numeric := 0;
begin
  perform private.require_active_account();
  if v_user is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  if p_cart_id is null then
    raise exception 'cart_required';
  end if;
  if not exists (
    select 1 from public.carts
    where id = p_cart_id and customer_id = v_user and status = 'ACTIVE'
  ) then
    raise exception 'cart_not_active_or_not_owned';
  end if;
  if p_address_id is null then
    raise exception 'delivery_address_id_required';
  end if;
  select * into v_address
  from public.delivery_addresses
  where id = p_address_id and customer_id = v_user;
  if not found then
    raise exception 'delivery_address_not_owned';
  end if;
  if not exists (select 1 from public.cart_items where cart_id = p_cart_id) then
    raise exception 'cart_empty';
  end if;

  -- Coupon : mêmes règles que checkout_cart, mais le motif est renvoyé.
  if p_coupon_code is not null and length(trim(p_coupon_code)) > 0 then
    v_use_coupon := true;
    select * into v_coupon
    from public.coupons
    where code = trim(p_coupon_code)::citext
      and active = true;

    if not found then
      v_coupon_error := 'coupon_invalid';
    elsif v_coupon.starts_at is not null and now() < v_coupon.starts_at then
      v_coupon_error := 'coupon_not_started';
    elsif v_coupon.ends_at is not null and now() >= v_coupon.ends_at then
      v_coupon_error := 'coupon_expired';
    elsif v_coupon.max_uses is not null and v_coupon.used_count >= v_coupon.max_uses then
      v_coupon_error := 'coupon_exhausted';
    elsif exists (
      select 1 from public.coupon_usage
      where coupon_id = v_coupon.id and user_id = v_user
    ) then
      v_coupon_error := 'coupon_already_used';
    end if;

    if v_coupon_error is null then
      begin
        perform private.assert_coupon_eligible(v_coupon.id, v_user);
      exception when raise_exception then
        v_coupon_error := sqlerrm;
      end;
    end if;
  end if;

  for v_item in
    select
      ci.product_id,
      ci.variant_id,
      ci.quantity,
      ci.restaurant_menu_item_id,
      ci.restaurant_selections,
      p.price,
      p.shop_id,
      p.status,
      p.is_expirable,
      p.expiry_date,
      pv.price as variant_price,
      pv.product_id as variant_product_id
    from public.cart_items ci
    join public.products p on p.id = ci.product_id
    left join public.product_variants pv on pv.id = ci.variant_id
    where ci.cart_id = p_cart_id
  loop
    if v_item.quantity <= 0 then
      raise exception 'invalid_quantity';
    end if;
    if v_item.status <> 'ACTIVE' then
      raise exception 'product_unavailable';
    end if;
    if v_item.is_expirable
       and (v_item.expiry_date is null or v_item.expiry_date < current_date) then
      raise exception 'product_expired';
    end if;
    if v_item.variant_id is not null
       and v_item.variant_product_id is distinct from v_item.product_id then
      raise exception 'invalid_variant';
    end if;

    v_line := private.tiered_unit_price(
      v_item.product_id, coalesce(v_item.variant_price, v_item.price), p_cart_id
    ) * v_item.quantity;
    v_items_total := v_items_total + v_line;

    if v_use_coupon and v_coupon_error is null
       and (
         v_coupon.seller_id is null
         or v_coupon.seller_id = (
           select s.id
           from public.sellers s
           join public.shops sh on sh.seller_id = s.id
           where sh.id = v_item.shop_id
         )
       ) then
      v_coupon_base := v_coupon_base + v_line;
    end if;

    -- Suppléments des plats : mêmes options que celles recopiées sur la
    -- commande (groupes et options actifs), multipliées par la quantité.
    if v_item.restaurant_menu_item_id is not null then
      v_extras_total := v_extras_total + v_item.quantity * coalesce((
        select sum(op.price_delta)
        from jsonb_each(
               case when jsonb_typeof(v_item.restaurant_selections) = 'object'
                    then v_item.restaurant_selections else '{}'::jsonb end
             ) as selected(group_id, option_ids)
        join public.restaurant_menu_item_option_groups g
          on g.id::text = selected.group_id
         and g.menu_item_id = v_item.restaurant_menu_item_id
         and g.active = true
        cross join lateral jsonb_array_elements_text(
               case when jsonb_typeof(selected.option_ids) = 'array'
                    then selected.option_ids else '[]'::jsonb end
             ) as chosen(option_id)
        join public.restaurant_menu_item_options op
          on op.id::text = chosen.option_id
         and op.option_group_id = g.id
         and op.active = true
      ), 0);
    end if;
  end loop;

  if v_use_coupon and v_coupon_error is null then
    if v_coupon_base <= 0 then
      v_coupon_error := 'coupon_not_applicable';
    elsif v_coupon_base < v_coupon.min_order_amount then
      v_coupon_error := 'coupon_minimum_not_reached';
    elsif v_coupon.discount_type = 'PERCENT' then
      v_discount := round(v_coupon_base * v_coupon.discount_value / 100, 0);
    elsif v_coupon.discount_type = 'FIXED' then
      v_discount := least(v_coupon.discount_value, v_coupon_base);
    else
      v_coupon_error := 'coupon_type_invalid';
    end if;
    v_discount := least(v_discount, v_items_total);
  end if;
  if v_coupon_error is not null then
    v_discount := 0;
  end if;

  v_fee := coalesce((public.calculate_delivery_fee(
    p_cart_id,
    jsonb_build_object(
      'latitude', v_address.latitude::text,
      'longitude', v_address.longitude::text
    )
  ) ->> 'customer_fee')::numeric, 0);

  return jsonb_build_object(
    'items_total', v_items_total,
    'extras_total', v_extras_total,
    'delivery_fee', v_fee,
    'discount', v_discount,
    'total', v_items_total + v_extras_total + v_fee - v_discount,
    'coupon_error', v_coupon_error,
    'coupon_code', case when v_use_coupon and v_coupon_error is null then v_coupon.code::text end,
    'coupon_scope', case when v_use_coupon and v_coupon_error is null
                         then case when v_coupon.seller_id is null then 'PLATFORM' else 'SHOP' end end,
    'coupon_min_amount', case when v_coupon_error = 'coupon_minimum_not_reached'
                              then v_coupon.min_order_amount end
  );
end;
$function$;

revoke all on function public.checkout_preview(uuid, uuid, text) from public, anon;
grant execute on function public.checkout_preview(uuid, uuid, text) to authenticated;

-- 2) checkout_cart : coupon sans article concerné refusé ---------------------
-- Définition en ligne reprise telle quelle ; seul ajout : le contrôle
-- « v_coupon_base <= 0 → coupon_not_applicable » avant le minimum d'achat.
create or replace function public.checkout_cart(
  p_cart_id uuid,
  p_delivery_address jsonb,
  p_delivery_fee numeric default 0,
  p_coupon_code text default null::text,
  p_idempotency_key text default null::text
)
returns uuid
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_user uuid := (select auth.uid());
  v_existing uuid;
  v_order uuid;
  v_coupon public.coupons%rowtype;
  v_coupon_id uuid;
  v_subtotal numeric := 0;
  v_discount numeric := 0;
  v_total numeric := 0;
  v_coupon_base numeric := 0;
  v_coupon_discount numeric := 0;
  v_item record;
  v_group_id uuid;
  v_package_id uuid;
  v_reserved boolean;
  v_reserved_count integer := 0;
  v_address_id uuid;
  v_delivery_address jsonb;
  v_delivery_fee_server numeric := 0;
begin
  perform private.require_active_account();
  if v_user is null then
    raise exception 'not_authenticated';
  end if;
  if p_cart_id is null then
    raise exception 'cart_required';
  end if;
  if p_idempotency_key is null or length(trim(p_idempotency_key)) < 8 then
    raise exception 'idempotency_key_required';
  end if;
  if p_delivery_fee < 0 then
    raise exception 'invalid_delivery_fee';
  end if;
  if p_delivery_address is null or jsonb_typeof(p_delivery_address) <> 'object' then
    raise exception 'delivery_address_required';
  end if;

  select order_id into v_existing
  from public.checkout_requests
  where user_id = v_user
    and idempotency_key = p_idempotency_key
  for update;

  if v_existing is not null then
    return v_existing;
  end if;

  perform 1
  from public.carts
  where id = p_cart_id
    and customer_id = v_user
    and status = 'ACTIVE'
  for update;
  if not found then
    raise exception 'cart_not_active_or_not_owned';
  end if;

  select nullif(trim(p_delivery_address ->> 'id'), '')::uuid
    into v_address_id;

  if v_address_id is null then
    raise exception 'delivery_address_id_required';
  end if;

  select jsonb_build_object(
      'id', da.id,
      'customer_id', da.customer_id,
      'label', da.label,
      'recipient_name', da.recipient_name,
      'phone', da.phone,
      'address_line', da.address_line,
      'city', da.city,
      'region', da.region,
      'province', da.province,
      'sector', da.sector,
      'latitude', da.latitude,
      'longitude', da.longitude,
      'is_default', da.is_default
    )
    into v_delivery_address
  from public.delivery_addresses da
  where da.id = v_address_id
    and da.customer_id = v_user;

  if v_delivery_address is null then
    raise exception 'delivery_address_not_owned';
  end if;

  if not exists (
    select 1
    from public.cart_items
    where cart_id = p_cart_id
  ) then
    raise exception 'cart_empty';
  end if;

  if p_coupon_code is not null and length(trim(p_coupon_code)) > 0 then
    select * into v_coupon
    from public.coupons
    where code = trim(p_coupon_code)::citext
      and active = true
    for update;

    if not found then raise exception 'coupon_invalid'; end if;
    if v_coupon.starts_at is not null and now() < v_coupon.starts_at then
      raise exception 'coupon_not_started';
    end if;
    if v_coupon.ends_at is not null and now() >= v_coupon.ends_at then
      raise exception 'coupon_expired';
    end if;
    if v_coupon.max_uses is not null
       and v_coupon.used_count >= v_coupon.max_uses then
      raise exception 'coupon_exhausted';
    end if;
    if exists (
      select 1
      from public.coupon_usage
      where coupon_id = v_coupon.id
        and user_id = v_user
    ) then
      raise exception 'coupon_already_used';
    end if;
    perform private.assert_coupon_eligible(v_coupon.id, v_user);
    v_coupon_id := v_coupon.id;
  end if;

  for v_item in
    select
      ci.id,
      ci.product_id,
      ci.variant_id,
      ci.quantity,
      p.name,
      p.price,
      p.shop_id,
      p.status,
      p.is_expirable,
      p.expiry_date,
      pv.price as variant_price,
      pv.product_id as variant_product_id
    from public.cart_items ci
    join public.products p on p.id = ci.product_id
    left join public.product_variants pv on pv.id = ci.variant_id
    where ci.cart_id = p_cart_id
    for update of p, ci
  loop
    if v_item.quantity <= 0 then
      raise exception 'invalid_quantity';
    end if;
    if v_item.status <> 'ACTIVE' then
      raise exception 'product_unavailable';
    end if;
    if v_item.is_expirable
       and (v_item.expiry_date is null or v_item.expiry_date < current_date) then
      raise exception 'product_expired';
    end if;
    if v_item.variant_id is not null
       and v_item.variant_product_id is distinct from v_item.product_id then
      raise exception 'invalid_variant';
    end if;

    v_subtotal := v_subtotal
      + private.tiered_unit_price(v_item.product_id, coalesce(v_item.variant_price, v_item.price), p_cart_id) * v_item.quantity;

    if v_coupon_id is not null
       and (
         v_coupon.seller_id is null
         or v_coupon.seller_id = (
           select s.id
           from public.sellers s
           join public.shops sh on sh.seller_id = s.id
           where sh.id = v_item.shop_id
         )
       ) then
      v_coupon_base := v_coupon_base
        + private.tiered_unit_price(v_item.product_id, coalesce(v_item.variant_price, v_item.price), p_cart_id) * v_item.quantity;
    end if;
  end loop;

  if v_coupon_id is not null then
    -- Coupon d'une autre boutique : aucun article concerné, il n'est pas
    -- consommé pour une réduction de 0 F.
    if v_coupon_base <= 0 then
      raise exception 'coupon_not_applicable';
    end if;

    if v_coupon_base < v_coupon.min_order_amount then
      raise exception 'coupon_minimum_not_reached';
    end if;

    if v_coupon.discount_type = 'PERCENT' then
      v_coupon_discount := round(
        v_coupon_base * v_coupon.discount_value / 100,
        0
      );
    elsif v_coupon.discount_type = 'FIXED' then
      v_coupon_discount := least(
        v_coupon.discount_value,
        v_coupon_base
      );
    else
      raise exception 'coupon_type_invalid';
    end if;

    v_discount := least(v_coupon_discount, v_subtotal);
  end if;

  perform private.assert_cart_min_orders(p_cart_id);

  select (public.calculate_delivery_fee(
    p_cart_id,
    jsonb_build_object(
      'latitude', v_delivery_address ->> 'latitude',
      'longitude', v_delivery_address ->> 'longitude'
    )
  ) ->> 'customer_fee')::numeric
    into v_delivery_fee_server;

  v_total := v_subtotal + v_delivery_fee_server - v_discount;
  if v_total < 0 then
    raise exception 'invalid_order_total';
  end if;

  insert into public.orders(
    customer_id,
    status,
    subtotal,
    delivery_fee,
    discount_total,
    total,
    currency,
    delivery_address
  )
  values(
    v_user,
    'PENDING_PAYMENT',
    v_subtotal,
    v_delivery_fee_server,
    v_discount,
    v_total,
    'XOF',
    v_delivery_address
  )
  returning id into v_order;

  for v_item in
    select
      ci.product_id,
      ci.variant_id,
      ci.quantity,
      p.name,
      p.shop_id,
      p.price,
      pv.price as variant_price
    from public.cart_items ci
    join public.products p on p.id = ci.product_id
    left join public.product_variants pv on pv.id = ci.variant_id
    where ci.cart_id = p_cart_id
    order by p.shop_id
  loop
    select id into v_group_id
    from public.order_groups
    where order_id = v_order
      and shop_id = v_item.shop_id;

    if v_group_id is null then
      insert into public.order_groups(
        order_id,
        shop_id,
        status,
        subtotal
      )
      values(
        v_order,
        v_item.shop_id,
        'PENDING_PAYMENT',
        0
      )
      returning id into v_group_id;

      insert into public.order_packages(
        order_group_id,
        status
      )
      values(
        v_group_id,
        'CREATED'
      )
      returning id into v_package_id;
    end if;

    insert into public.order_items(
      order_group_id,
      product_id,
      variant_id,
      product_name,
      quantity,
      unit_price,
      total_price
    )
    values(
      v_group_id,
      v_item.product_id,
      v_item.variant_id,
      v_item.name,
      v_item.quantity,
      private.tiered_unit_price(v_item.product_id, coalesce(v_item.variant_price, v_item.price), p_cart_id),
      private.tiered_unit_price(v_item.product_id, coalesce(v_item.variant_price, v_item.price), p_cart_id) * v_item.quantity
    );

    update public.order_groups
    set subtotal =
      subtotal
      + private.tiered_unit_price(v_item.product_id, coalesce(v_item.variant_price, v_item.price), p_cart_id) * v_item.quantity
    where id = v_group_id;

    select public.reserve_variant_inventory(
      v_item.product_id,
      v_item.variant_id,
      v_item.quantity
    ) into v_reserved;

    if not v_reserved then
      raise exception 'insufficient_inventory';
    end if;

    v_reserved_count := v_reserved_count + 1;
  end loop;

  if v_coupon_id is not null then
    perform private.allocate_order_discount(v_order, v_coupon_id, v_discount);
    insert into public.coupon_usage(
      coupon_id,
      user_id,
      order_id
    )
    values(
      v_coupon_id,
      v_user,
      v_order
    );

    update public.coupons
    set used_count = used_count + 1
    where id = v_coupon_id;
  end if;

  update public.carts
  set status = 'CHECKED_OUT',
      updated_at = now()
  where id = p_cart_id;

  insert into public.order_events(
    order_id,
    actor_id,
    status,
    metadata
  )
  values(
    v_order,
    v_user,
    'PENDING_PAYMENT',
    jsonb_build_object(
      'source', 'checkout',
      'cart_id', p_cart_id,
      'coupon_id', v_coupon_id
    )
  );

  insert into public.checkout_requests(
    user_id,
    idempotency_key,
    order_id
  )
  values(
    v_user,
    p_idempotency_key,
    v_order
  );

  return v_order;
end;
$function$;

revoke all on function public.checkout_cart(uuid, jsonb, numeric, text, text) from public, anon;
grant execute on function public.checkout_cart(uuid, jsonb, numeric, text, text) to authenticated, service_role;
