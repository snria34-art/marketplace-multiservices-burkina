-- Achat groupé : le choix de qui paie la livraison (client, fournisseur ou
-- gratuite) vaut aussi pour les commandes groupées.

-- Devis de livraison pour une seule boutique, selon le réglage.
create or replace function private.single_shop_delivery_quote(p_shop_id uuid, p_lat double precision,
                                                              p_lon double precision)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_mode text;
  v_cost numeric := 0;
begin
  v_mode := coalesce((select s.value ->> 'mode' from public.platform_settings s
                      where s.key = 'delivery_fee_mode'), 'FREE');
  if v_mode not in ('FREE', 'RULES', 'SELLER') then
    v_mode := 'FREE';
  end if;

  begin
    v_cost := private.single_shop_delivery_fee(p_shop_id, p_lat, p_lon);
  exception when others then
    -- Le client ne peut pas payer un prix qui n'existe pas ; sinon le livreur gagne 0.
    if v_mode = 'RULES' or sqlerrm <> 'delivery_pricing_not_configured' then
      raise;
    end if;
    v_cost := 0;
  end;

  return jsonb_build_object(
    'customer_fee', case when v_mode = 'RULES' then v_cost else 0 end,
    'delivery_cost', v_cost,
    'paid_by', case v_mode when 'RULES' then 'CUSTOMER' when 'SELLER' then 'SELLER' else 'PLATFORM' end);
end;
$function$;

revoke all on function private.single_shop_delivery_quote(uuid, double precision, double precision)
  from public, anon, authenticated;

create or replace function public.quote_group_buy(p_product_id uuid, p_delivery_address jsonb, p_quantity integer default 1)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_product record;
  v_address jsonb;
  v_quote jsonb;
  v_fee numeric;
begin
  perform private.require_active_account();
  if (select auth.uid()) is null then raise exception 'not_authenticated'; end if;
  if p_quantity is null or p_quantity < 1 or p_quantity > 100 then
    raise exception 'invalid_quantity';
  end if;

  select p.id, p.shop_id, p.price, p.group_price, p.status
    into v_product
  from public.products p where p.id = p_product_id;
  if not found or v_product.status <> 'ACTIVE' then
    raise exception 'product_unavailable';
  end if;
  if v_product.group_price is null then
    raise exception 'group_buy_not_offered';
  end if;

  v_address := private.my_delivery_address(p_delivery_address);
  v_quote := private.single_shop_delivery_quote(
    v_product.shop_id,
    nullif(v_address ->> 'latitude','')::double precision,
    nullif(v_address ->> 'longitude','')::double precision);
  v_fee := (v_quote ->> 'customer_fee')::numeric;

  return jsonb_build_object(
    'unit_price', v_product.group_price,
    'regular_price', v_product.price,
    'quantity', p_quantity,
    'subtotal', v_product.group_price * p_quantity,
    'customer_fee', v_fee,
    'delivery_cost', (v_quote ->> 'delivery_cost')::numeric,
    'paid_by', v_quote ->> 'paid_by',
    'total', v_product.group_price * p_quantity + v_fee,
    'currency', 'XOF');
end;
$function$;

create or replace function public.checkout_group_buy(p_product_id uuid, p_delivery_address jsonb, p_idempotency_key text,
                                                     p_group_buy_id uuid default null::uuid,
                                                     p_quantity integer default 1, p_variant_id uuid default null::uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_user uuid := (select auth.uid());
  v_existing_order uuid;
  v_product record;
  v_variant record;
  v_group public.group_buys%rowtype;
  v_member public.group_buy_members%rowtype;
  v_address jsonb;
  v_quote jsonb;
  v_fee numeric;
  v_subtotal numeric;
  v_order uuid;
  v_order_group uuid;
  v_started boolean := false;
begin
  perform private.require_active_account();
  if v_user is null then raise exception 'not_authenticated'; end if;
  if p_idempotency_key is null or length(trim(p_idempotency_key)) < 8 then
    raise exception 'idempotency_key_required';
  end if;
  if p_quantity is null or p_quantity < 1 or p_quantity > 100 then
    raise exception 'invalid_quantity';
  end if;

  select order_id into v_existing_order
  from public.checkout_requests
  where user_id = v_user and idempotency_key = p_idempotency_key
  for update;
  if v_existing_order is not null then
    select * into v_member from public.group_buy_members where order_id = v_existing_order;
    return jsonb_build_object('order_id', v_existing_order,
                              'group_buy_id', v_member.group_buy_id,
                              'started', false);
  end if;

  select p.id, p.shop_id, p.name, p.price, p.group_price, p.group_target,
         p.group_duration_hours, p.status, p.is_expirable, p.expiry_date,
         s.seller_id
    into v_product
  from public.products p
  join public.shops s on s.id = p.shop_id
  where p.id = p_product_id
  for update of p;

  if not found or v_product.status <> 'ACTIVE' then
    raise exception 'product_unavailable';
  end if;
  if v_product.is_expirable
     and (v_product.expiry_date is null or v_product.expiry_date < current_date) then
    raise exception 'product_expired';
  end if;
  if v_product.group_price is null then
    raise exception 'group_buy_not_offered';
  end if;

  if p_variant_id is not null then
    select pv.product_id, pv.price into v_variant
    from public.product_variants pv where pv.id = p_variant_id;
    if not found or v_variant.product_id <> p_product_id then
      raise exception 'invalid_variant';
    end if;
    if v_variant.price is not null and v_variant.price <> v_product.price then
      raise exception 'group_buy_variant_not_eligible';
    end if;
  end if;

  if p_group_buy_id is not null then
    select * into v_group from public.group_buys where id = p_group_buy_id for update;
    if not found
       or v_group.product_id <> p_product_id
       or v_group.status <> 'OPEN'
       or v_group.ends_at <= now() then
      raise exception 'group_buy_unavailable';
    end if;
  else
    select * into v_group
    from public.group_buys
    where product_id = p_product_id and status = 'OPEN' and ends_at > now()
      and not exists (select 1 from public.group_buy_members m
                      where m.group_buy_id = group_buys.id and m.user_id = v_user
                        and m.status in ('PENDING','PAID'))
    order by ends_at
    limit 1
    for update;

    if not found then
      insert into public.group_buys(
        product_id, seller_id, title, target_quantity, current_quantity,
        group_price, starts_at, ends_at, status, created_by, duration_hours)
      values (
        p_product_id, v_product.seller_id, v_product.name, v_product.group_target, 0,
        v_product.group_price, now(),
        now() + make_interval(hours => v_product.group_duration_hours),
        'PENDING', v_user, v_product.group_duration_hours)
      returning * into v_group;
      v_started := true;
    end if;
  end if;

  select * into v_member
  from public.group_buy_members
  where group_buy_id = v_group.id and user_id = v_user
  for update;

  if found and v_member.status = 'PAID' then
    raise exception 'group_buy_already_joined';
  end if;
  if found and v_member.status = 'PENDING' then
    raise exception 'group_buy_payment_pending';
  end if;

  v_address := private.my_delivery_address(p_delivery_address);
  v_quote := private.single_shop_delivery_quote(
    v_product.shop_id,
    nullif(v_address ->> 'latitude','')::double precision,
    nullif(v_address ->> 'longitude','')::double precision);
  v_fee := (v_quote ->> 'customer_fee')::numeric;
  v_subtotal := v_group.group_price * p_quantity;

  insert into public.orders(customer_id, status, subtotal, delivery_fee,
                            discount_total, total, currency, delivery_address)
  values (v_user, 'PENDING_PAYMENT', v_subtotal, v_fee, 0, v_subtotal + v_fee,
          'XOF', v_address)
  returning id into v_order;

  -- Le calcul du panier (déclencheur) ne vaut pas pour un achat groupé :
  -- la commande garde le devis de ce produit.
  update public.orders
     set delivery_fee = v_fee,
         total = v_subtotal + v_fee,
         courier_fee = (v_quote ->> 'delivery_cost')::numeric,
         delivery_paid_by = v_quote ->> 'paid_by'
   where id = v_order;

  insert into public.order_groups(order_id, shop_id, status, subtotal)
  values (v_order, v_product.shop_id, 'PENDING_PAYMENT', v_subtotal)
  returning id into v_order_group;

  insert into public.order_packages(order_group_id, status)
  values (v_order_group, 'CREATED');

  insert into public.order_items(order_group_id, product_id, variant_id,
                                 product_name, quantity, unit_price, total_price)
  values (v_order_group, p_product_id, p_variant_id, v_product.name, p_quantity,
          v_group.group_price, v_subtotal);

  if not public.reserve_variant_inventory(p_product_id, p_variant_id, p_quantity) then
    raise exception 'insufficient_inventory';
  end if;

  if v_member.id is not null then
    update public.group_buy_members
       set status = 'PENDING', order_id = v_order, quantity = p_quantity,
           joined_at = now(), paid_at = null
     where id = v_member.id;
  else
    insert into public.group_buy_members(group_buy_id, user_id, quantity, order_id, status)
    values (v_group.id, v_user, p_quantity, v_order, 'PENDING');
  end if;

  insert into public.order_events(order_id, actor_id, status, metadata)
  values (v_order, v_user, 'PENDING_PAYMENT',
          jsonb_build_object('source', 'group_buy',
                             'group_buy_id', v_group.id,
                             'started_group', v_started));

  insert into public.checkout_requests(user_id, idempotency_key, order_id)
  values (v_user, p_idempotency_key, v_order);

  return jsonb_build_object('order_id', v_order,
                            'group_buy_id', v_group.id,
                            'started', v_started);
end;
$function$;

revoke all on function public.quote_group_buy(uuid, jsonb, integer) from public, anon;
grant execute on function public.quote_group_buy(uuid, jsonb, integer) to authenticated;
revoke all on function public.checkout_group_buy(uuid, jsonb, text, uuid, integer, uuid) from public, anon;
grant execute on function public.checkout_group_buy(uuid, jsonb, text, uuid, integer, uuid) to authenticated;
