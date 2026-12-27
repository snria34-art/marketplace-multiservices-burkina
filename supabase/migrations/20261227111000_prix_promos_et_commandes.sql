-- Prix, promotions et commandes (27 déc. 2026).
--
-- 1. Les promotions des boutiques baissent vraiment le prix payé : la meilleure
--    promotion en cours de la boutique (pourcentage, vente flash ou montant fixe
--    par article) s'applique après le prix de gros, dans tiered_unit_price.
--    L'aperçu (checkout_preview) et la commande (checkout_cart) restent égaux.
-- 2. Achat groupé : taille ou option obligatoire quand le produit en a
--    (variant_required) ; la variante doit être active et du produit.
-- 3. Paiement à la livraison non confirmé par le client : le colis n'apparaît
--    plus à affecter, et la commande est annulée après 48 h (stock rendu,
--    boutique et client prévenus).
-- 4. Course d'entreprise rapportée : « Colis rapporté » exige le code de remise
--    que voit l'entreprise.
-- 5. Famille de la boutique : une ancienne catégorie cochée sans article en
--    ligne est retirée sans erreur.
-- 6. Un article archivé peut changer de catégorie (pour revenir dans la famille).
-- 7. admin_is_owner() : l'App sait si la personne est le propriétaire.
begin;

-- =============================================================================
-- 1. Promotions appliquées au prix
-- =============================================================================
-- Types créés par le vendeur (create_seller_promotion) et affichés par l'App :
--   PERCENT et FLASH : réduction en % ; FIXED : montant en FCFA retiré par
--   article ; BUNDLE (« Lot ») : pas de prix unitaire, non appliqué ici.
-- Une promotion vaut pour toute la boutique (promotions.shop_id).
create or replace function private.promotion_unit_price(p_product_id uuid, p_price numeric)
returns numeric
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select greatest(0, round(least(
    coalesce(p_price, 0),
    coalesce((
      select min(case pr.promotion_type
                   when 'FIXED' then p_price - pr.value
                   else p_price * (1 - least(pr.value, 100) / 100)
                 end)
      from public.products p
      join public.promotions pr on pr.shop_id = p.shop_id
      where p.id = p_product_id
        and pr.active
        and pr.promotion_type in ('PERCENT', 'FLASH', 'FIXED')
        and (pr.starts_at is null or pr.starts_at <= now())
        and (pr.ends_at is null or pr.ends_at >= now())
    ), coalesce(p_price, 0))
  ), 0));
$$;
revoke all on function private.promotion_unit_price(uuid, numeric) from public, anon, authenticated;

-- Prix unitaire : palier de quantité, puis promotion de la boutique, arrondi au FCFA.
create or replace function private.tiered_unit_price(p_product_id uuid, p_base numeric, p_cart_id uuid)
returns numeric
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select private.promotion_unit_price(p_product_id,
           p_base * (1 - private.tier_discount_for(p_product_id,
             (select coalesce(sum(ci.quantity),0)::integer from public.cart_items ci
              where ci.cart_id = p_cart_id and ci.product_id = p_product_id)) / 100));
$$;
revoke all on function private.tiered_unit_price(uuid, numeric, uuid) from public, anon, authenticated;

-- =============================================================================
-- 2. Achat groupé : taille ou option obligatoire
-- =============================================================================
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

  if p_variant_id is null then
    -- Produit avec tailles ou options au prix groupé : il faut en choisir une.
    if exists (select 1 from public.product_variants pv
               where pv.product_id = p_product_id and pv.active
                 and (pv.price is null or pv.price = v_product.price)) then
      raise exception 'variant_required';
    end if;
  else
    select pv.product_id, pv.price, pv.active into v_variant
    from public.product_variants pv where pv.id = p_variant_id;
    if not found or v_variant.product_id <> p_product_id or not v_variant.active then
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
revoke all on function public.checkout_group_buy(uuid, jsonb, text, uuid, integer, uuid) from public, anon;
grant execute on function public.checkout_group_buy(uuid, jsonb, text, uuid, integer, uuid) to authenticated;

-- =============================================================================
-- 3. Paiement à la livraison non confirmé
-- =============================================================================
-- 3a. Colis à affecter : sans ceux qu'un livreur ne peut pas prendre
--     (assign_package_to_courier refuse avec cod_not_confirmed).
create or replace function public.admin_unassigned_packages()
returns table (package_id uuid, order_ref text, shop_name text, shop_address text,
               city text, ready_since timestamptz)
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'not_authorized' using errcode = '42501'; end if;
  return query
    select op.id, upper(left(og.order_id::text, 8)), sh.name, sh.address,
           o.delivery_address->>'city', op.updated_at
    from public.order_packages op
    join public.order_groups og on og.id = op.order_group_id and og.status = 'READY_FOR_PICKUP'
    join public.orders o on o.id = og.order_id
    join public.shops sh on sh.id = og.shop_id
    where op.status in ('CREATED','READY_FOR_PICKUP')
      and not private.cod_unconfirmed(o.id)
      and not exists (select 1 from public.delivery_assignments da
                      where da.package_id = op.id and da.status not in ('CANCELLED','DELIVERED'))
    order by op.updated_at
    limit 200;
end;
$$;
revoke all on function public.admin_unassigned_packages() from public, anon;
grant execute on function public.admin_unassigned_packages() to authenticated;

-- 3b. Annulation après 48 h sans confirmation du client : même chemin que
--     l'annulation par le client (stock rendu, colis et missions annulés).
create or replace function private.cancel_stale_unconfirmed_cod_orders()
returns integer
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  r record;
  v_group record;
  v_count integer := 0;
  v_ref text;
  v_reason constant text := 'commande payée à la livraison non confirmée par le client dans les 48 h';
begin
  for r in
    select o.id, o.customer_id, o.order_number
    from public.orders o
    cross join lateral (
      select min(pa.created_at) as chosen_at from public.payments pa
      where pa.order_id = o.id and pa.provider = 'CASH_ON_DELIVERY'
        and pa.status = 'PROCESSING' and pa.metadata->>'confirmed_at' is null) cod
    left join lateral (
      select g.status, g.closed_at from public.group_buy_members m
      join public.group_buys g on g.id = m.group_buy_id
      where m.order_id = o.id limit 1) gb on true
    where o.status in ('PAID','CONFIRMED','PREPARING','READY_FOR_PICKUP')
      and cod.chosen_at is not null
      -- Achat groupé : seulement une fois le groupe complet.
      and (gb.status is null or gb.status = 'SUCCESS')
      and greatest(cod.chosen_at, coalesce(gb.closed_at, cod.chosen_at)) < now() - interval '48 hours'
      and private.cod_unconfirmed(o.id)
    order by cod.chosen_at
    limit 200
  loop
    begin
      v_ref := public.order_ref(r.order_number);
      for v_group in
        select og.id, og.shop_id from public.order_groups og
         where og.order_id = r.id and og.status <> 'CANCELLED'
         order by og.id
      loop
        -- Source CUSTOMER : le client n'est pas prévenu d'un « refus de la boutique ».
        perform private.cancel_order_group_internal(v_group.id, v_reason, null, 'CUSTOMER');
        perform private.notify_shop_team(v_group.shop_id, 'order_auto_cancelled',
          'Commande annulée automatiquement',
          'Commande ' || v_ref || ' · le client n’a pas confirmé sa commande payée à la livraison '
            || 'dans les 48 h. Elle est annulée et les articles sont remis en stock : ne préparez rien.',
          jsonb_build_object('order_id', r.id, 'order_group_id', v_group.id));
      end loop;

      update public.payments
         set status = 'CANCELLED', updated_at = now()
       where order_id = r.id and status in ('PENDING','PROCESSING');

      update public.orders set status = 'CANCELLED', updated_at = now()
       where id = r.id and status <> 'CANCELLED';

      insert into public.notifications(user_id, type, title, body, data)
      values (r.customer_id, 'order_cod_not_confirmed', 'Commande annulée : non confirmée',
              'Commande ' || v_ref || ' · vous ne l’avez pas confirmée dans les 48 h. '
                || 'Vous n’avez rien à payer. Vous pouvez la repasser quand vous voulez.',
              jsonb_build_object('order_id', r.id, 'type', 'order_cod_not_confirmed'));

      insert into public.order_events(order_id, actor_id, status, metadata)
      values (r.id, null, 'CANCELLED',
              jsonb_build_object('source', 'cancel_stale_unconfirmed_cod_orders', 'reason', v_reason,
                                 'cash_on_delivery', true, 'actor_type', 'AUTO'));
      v_count := v_count + 1;
    exception when others then
      raise warning 'cancel_stale_unconfirmed_cod_orders: commande % non annulée (%)', r.id, sqlerrm;
    end;
  end loop;
  return v_count;
end;
$function$;
revoke all on function private.cancel_stale_unconfirmed_cod_orders() from public, anon, authenticated;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    if exists (select 1 from cron.job where jobname = 'cancel-unconfirmed-cod-orders') then
      perform cron.unschedule('cancel-unconfirmed-cod-orders');
    end if;
    perform cron.schedule('cancel-unconfirmed-cod-orders', '*/30 * * * *',
      'select private.cancel_stale_unconfirmed_cod_orders();');
  end if;
end $$;

-- =============================================================================
-- 4. Course d'entreprise : « Colis rapporté » avec le code de l'entreprise
-- =============================================================================
create or replace function public.courier_company_order_step(p_order_id uuid, p_step text, p_code text default null)
returns text language plpgsql security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare o public.company_delivery_orders; v_new text; v_owner uuid;
begin
  perform private.require_active_account();
  if not private.has_role('COURIER'::public.user_role) then raise exception 'courier_role_required' using errcode = '42501'; end if;
  select * into o from public.company_delivery_orders
   where id = p_order_id and courier_id = (select auth.uid()) for update;
  if o.id is null then raise exception 'order_not_found'; end if;
  if p_step = 'accept' and o.status = 'ASSIGNED' then
    v_new := 'ACCEPTED';
    update public.company_delivery_orders set status = v_new, accepted_at = now(), updated_at = now() where id = o.id;
  elsif p_step = 'pickup' and o.status = 'ACCEPTED' then
    v_new := 'PICKED_UP';
    update public.company_delivery_orders set status = v_new, picked_up_at = now(), updated_at = now() where id = o.id;
  elsif p_step = 'deliver' and o.status = 'PICKED_UP' then
    if not private.check_handover_code('COMPANY_ORDER', o.id, p_code) then
      return null;
    end if;
    v_new := 'DELIVERED';
    update public.company_delivery_orders set status = v_new, delivered_at = now(), updated_at = now() where id = o.id;
  elsif p_step = 'return' and o.status = 'RETURNING' then
    -- L'entreprise donne son code en récupérant le colis : le livreur seul
    -- ne peut pas clore le retour.
    if not private.check_handover_code('COMPANY_ORDER', o.id, p_code) then
      return null;
    end if;
    v_new := 'CANCELLED';
    update public.company_delivery_orders set status = v_new, updated_at = now() where id = o.id;
  else
    raise exception 'invalid_step';
  end if;
  select owner_id into v_owner from public.delivery_companies where id = o.company_id;
  perform private.company_notify(v_owner, 'company_order_update', 'Course ' || o.tracking_code,
    case v_new when 'ACCEPTED' then 'Le livreur a accepté la course.'
               when 'PICKED_UP' then 'Le colis a été récupéré.'
               when 'CANCELLED' then 'Le livreur a rapporté le colis.'
               else 'Le colis a été livré.' end,
    jsonb_build_object('order_id', o.id::text, 'status', v_new));
  return v_new;
end $function$;

-- L'entreprise voit aussi son code pendant le retour du colis.
create or replace function public.my_handover_code(p_type text, p_id uuid)
 returns text
 language plpgsql
 security definer
 set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_user uuid := (select auth.uid());
  v_type text := upper(trim(coalesce(p_type, '')));
  v_ok boolean;
  v_code text;
begin
  perform private.require_active_account();
  if v_user is null then raise exception 'not_authenticated' using errcode = '42501'; end if;
  if v_type = 'PARCEL' then
    select true into v_ok from public.parcels
     where id = p_id and sender_id = v_user and status in ('READY', 'PICKED_UP', 'IN_TRANSIT');
  elsif v_type = 'MARKET_ERRAND' then
    select true into v_ok from public.market_errands
     where id = p_id and customer_id = v_user and status in ('ACCEPTED', 'BOUGHT', 'PICKED_UP');
  elsif v_type = 'COMPANY_ORDER' then
    select true into v_ok from public.company_delivery_orders o
      join public.delivery_companies c on c.id = o.company_id
     where o.id = p_id and c.owner_id = v_user and c.status = 'APPROVED'
       and o.status in ('ASSIGNED', 'ACCEPTED', 'PICKED_UP', 'RETURNING');
  else
    raise exception 'kind_invalid';
  end if;
  if not coalesce(v_ok, false) then return null; end if;
  perform private.issue_handover_code(v_type, p_id);
  select code into v_code from private.handover_codes where source_type = v_type and source_id = p_id;
  return v_code;
end $function$;
revoke all on function public.my_handover_code(text, uuid) from public, anon;
grant execute on function public.my_handover_code(text, uuid) to authenticated, service_role;

-- =============================================================================
-- 5. Famille de la boutique : anciennes catégories vides retirées sans erreur
-- =============================================================================
create or replace function public.seller_set_shop_family(
  p_shop_id uuid,
  p_family_id uuid,
  p_category_ids uuid[]
)
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public
as $function$
declare
  v_user uuid := (select auth.uid());
  v_ids uuid[];
  v_count integer;
begin
  perform private.require_active_account();
  if v_user is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  if not exists (
    select 1 from public.shops s
    join public.sellers se on se.id = s.seller_id
    where s.id = p_shop_id and se.user_id = v_user
  ) and not private.has_active_seller_access(p_shop_id, 'shop_profile') then
    raise exception 'shop_not_owned' using errcode = '42501';
  end if;

  if not exists (select 1 from public.category_types t where t.id = p_family_id and t.is_active) then
    raise exception 'family_invalid' using errcode = '22023';
  end if;

  select coalesce(array_agg(distinct x), '{}') into v_ids
  from unnest(coalesce(p_category_ids, '{}')) as x
  where x is not null;

  -- Une ancienne catégorie déjà cochée, hors famille (ou fermée), sans article
  -- en ligne : retirée sans erreur (l'App la coche encore par défaut).
  select coalesce(array_agg(x), '{}') into v_ids
  from unnest(v_ids) as x
  where not (
    exists (select 1 from public.shop_categories sc
            where sc.shop_id = p_shop_id and sc.category_id = x)
    and not exists (select 1 from public.categories c
                    where c.id = x and c.is_active
                      and private.family_allows(p_family_id, c.category_type_id))
    and not exists (select 1 from public.products p
                    where p.shop_id = p_shop_id and p.category_id = x
                      and p.status not in ('ARCHIVED'::public.product_status, 'REJECTED'::public.product_status))
  );

  v_count := coalesce(array_length(v_ids, 1), 0);
  if v_count = 0 then
    raise exception 'categories_required' using errcode = '22023';
  end if;
  if v_count > 120 then
    raise exception 'too_many_categories' using errcode = '22023';
  end if;

  if (select count(*) from public.categories c
      where c.id = any(v_ids) and c.is_active) <> v_count then
    raise exception 'category_invalid' using errcode = '22023';
  end if;

  -- Chaque catégorie est dans la famille (ou une famille permise avec elle),
  -- sauf une ancienne catégorie qui a encore des articles : elle reste.
  if exists (
    select 1 from public.categories c
    where c.id = any(v_ids)
      and not private.family_allows(p_family_id, c.category_type_id)
      and not (
        exists (select 1 from public.shop_categories sc
                where sc.shop_id = p_shop_id and sc.category_id = c.id)
        and exists (select 1 from public.products p
                    where p.shop_id = p_shop_id and p.category_id = c.id
                      and p.status not in ('ARCHIVED'::public.product_status, 'REJECTED'::public.product_status))
      )
  ) then
    raise exception 'category_not_in_family' using errcode = '22023';
  end if;

  -- Une catégorie qui a encore des articles ne peut pas être retirée.
  if exists (
    select 1 from public.products p
    where p.shop_id = p_shop_id
      and p.category_id is not null
      and not (p.category_id = any(v_ids))
      and p.status not in ('ARCHIVED'::public.product_status, 'REJECTED'::public.product_status)
  ) then
    raise exception 'category_in_use' using errcode = '22023';
  end if;

  update public.shops set product_family_id = p_family_id
  where id = p_shop_id and product_family_id is distinct from p_family_id;

  delete from public.shop_categories
  where shop_id = p_shop_id and not (category_id = any(v_ids));

  insert into public.shop_categories(shop_id, category_id)
  select p_shop_id, x from unnest(v_ids) as x
  on conflict do nothing;

  return v_count;
end;
$function$;
revoke all on function public.seller_set_shop_family(uuid, uuid, uuid[]) from public, anon;
grant execute on function public.seller_set_shop_family(uuid, uuid, uuid[]) to authenticated;

-- =============================================================================
-- 6. Article archivé : il peut changer de catégorie
-- =============================================================================
create or replace function public.seller_set_product_category(
  p_product_id uuid,
  p_category_id uuid,
  p_weight_grams integer default null
)
returns text
language plpgsql
security definer
set search_path = pg_catalog, public
as $function$
declare
  v_user uuid := (select auth.uid());
  v_product public.products%rowtype;
  v_status public.product_status;
begin
  perform private.require_active_account();
  if v_user is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  select * into v_product from public.products where id = p_product_id for update;
  if v_product.id is null then
    raise exception 'product_not_found' using errcode = 'P0002';
  end if;
  if not private.seller_can_edit_product(p_product_id) then
    raise exception 'product_not_owned' using errcode = '42501';
  end if;
  -- Un article archivé peut changer de catégorie : c'est ainsi qu'un ancien
  -- article hors famille revient dans la famille avant d'être remis en vente.

  if p_category_id is null then
    raise exception 'category_required' using errcode = '22023';
  end if;
  if not exists (select 1 from public.categories c
                 where c.id = p_category_id and c.is_active) then
    raise exception 'category_invalid' using errcode = '22023';
  end if;
  -- Catégorie de la boutique : vérifiée ici pour un message clair, et par le
  -- déclencheur products_enforce_shop_category.
  if not exists (select 1 from public.shop_categories sc
                 where sc.shop_id = v_product.shop_id and sc.category_id = p_category_id) then
    raise exception 'category_not_allowed_for_shop' using errcode = '42501';
  end if;
  if p_weight_grams is not null and (p_weight_grams < 1 or p_weight_grams > 2000000) then
    raise exception 'weight_invalid' using errcode = '22023';
  end if;

  if p_category_id is not distinct from v_product.category_id
     and (p_weight_grams is null or p_weight_grams is not distinct from v_product.weight_grams) then
    return v_product.status::text;
  end if;

  -- Sans poids, le déclencheur refuse une catégorie qui en demande un
  -- (weight_required) ; viande, poisson, volaille, fruits et légumes : poids exact.
  update public.products
     set category_id = p_category_id,
         weight_grams = coalesce(p_weight_grams, weight_grams),
         updated_at = now()
   where id = p_product_id;

  if p_category_id is distinct from v_product.category_id
     and not exists (select 1 from private.product_listing_restrictions r
                     where r.product_id = p_product_id and r.active) then
    select status into v_status from public.products where id = p_product_id;
    if v_status in ('INACTIVE'::public.product_status, 'ARCHIVED'::public.product_status)
       and exists (select 1 from private.seller_paused_products sp where sp.product_id = p_product_id) then
      -- Retiré ou archivé : la remise en vente repassera par l'équipe.
      update private.seller_paused_products set needs_review = true
       where product_id = p_product_id;
    elsif v_status = 'ACTIVE'::public.product_status then
      -- Nouvelle catégorie d'un article en vente : validation par l'équipe.
      delete from private.seller_paused_products where product_id = p_product_id;
      perform private.queue_product_review(p_product_id);
    end if;
  end if;

  return (select status::text from public.products where id = p_product_id);
end;
$function$;
revoke all on function public.seller_set_product_category(uuid, uuid, integer) from public, anon;
grant execute on function public.seller_set_product_category(uuid, uuid, integer) to authenticated;

-- =============================================================================
-- 7. L'App sait si la personne est le propriétaire (bouton « Retraits des vendeurs »)
-- =============================================================================
create or replace function public.admin_is_owner()
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select coalesce(private.is_owner(), false);
$$;
revoke all on function public.admin_is_owner() from public, anon;
grant execute on function public.admin_is_owner() to authenticated;

commit;
