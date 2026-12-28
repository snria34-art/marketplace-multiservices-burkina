-- Lot 1 : l'argent (28 déc. 2026)
-- 1. Promotions : 90 % de réduction au plus, quel que soit le type
--    (pourcentage, flash ou montant fixe). Une promotion ne rend plus
--    jamais un article gratuit.
-- 2. Caisse : une même vente envoyée deux fois (double appui, réseau qui
--    coupe puis revient) n'est enregistrée qu'une fois (record_counter_sale_once).
-- 3. Livreur : changer le numéro qui reçoit ses gains demande son code
--    personnel. Le premier numéro s'enregistre sans code.
-- 4. Administration : « livreur payé » et « espèces reçues » demandent le
--    code personnel, contrôlé par le serveur (les versements vendeurs
--    l'exigeaient déjà, par un déclencheur sur seller_payouts).

-- Chaque changement de fonction existante remplace un passage précis et
-- s'arrête si le passage n'est pas trouvé (rien n'est changé à moitié).
-- Rien n'est supprimé : aucune fonction, aucune table, aucun droit.

-- 1 ------------------------------------------------------------------------
do $patch$
declare v_def text := pg_get_functiondef('public.create_seller_promotion(uuid,text,text,numeric,timestamp with time zone,timestamp with time zone)'::regprocedure);
begin
  if position($o$  if v_type='PERCENT' and p_value > 100 then raise exception 'percent_too_high'; end if;$o$ in v_def) = 0 then
    raise exception 'lot1: passage introuvable dans %', 'public.create_seller_promotion(uuid,text,text,numeric,timestamp with time zone,timestamp with time zone)';
  end if;
  execute replace(v_def, $o$  if v_type='PERCENT' and p_value > 100 then raise exception 'percent_too_high'; end if;$o$, $n$  if v_type in ('PERCENT','FLASH') and p_value > 90 then raise exception 'percent_too_high'; end if;$n$);
end $patch$;

-- Le prix promo ne descend jamais sous 10 % du prix (90 % de réduction au plus).
create or replace function private.promotion_unit_price(p_product_id uuid, p_price numeric)
returns numeric
language sql
stable security definer
set search_path to 'pg_catalog', 'public'
as $function$
  select greatest(round(greatest(coalesce(p_price, 0), 0) * 0.1), round(least(
    coalesce(p_price, 0),
    coalesce((
      select min(case pr.promotion_type
                   when 'FIXED' then p_price - pr.value
                   else p_price * (1 - least(pr.value, 90) / 100)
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
$function$;

-- 2 ------------------------------------------------------------------------
alter table public.counter_sales add column if not exists client_ref text;
create unique index if not exists counter_sales_shop_client_ref_key
  on public.counter_sales(shop_id, client_ref) where client_ref is not null;

-- Nouvelle fonction à côté de l'ancienne (gardée telle quelle pour les
-- anciennes versions de l'App) : rien n'est supprimé.
create or replace function public.record_counter_sale_once(
  p_shop_id uuid,
  p_items jsonb,
  p_payment_method text,
  p_amount_received numeric default null::numeric,
  p_customer_phone text default null::text,
  p_note text default null::text,
  p_client_ref text default null::text
)
returns jsonb
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_user uuid := (select auth.uid());
  v_seller uuid;
  v_method text := upper(trim(coalesce(p_payment_method,'')));
  v_ref text := nullif(trim(coalesce(p_client_ref,'')), '');
  v_existing uuid;
  v_session uuid;
  v_sale uuid;
  v_number bigint;
  v_total numeric := 0;
  v_item jsonb;
  v_qty integer;
  v_product record;
  v_variant record;
  v_price numeric;
  v_name text;
  v_avail integer;
begin
  perform private.require_active_account();
  select a.seller_id into v_seller from private.counter_actor() a;
  if not exists (select 1 from public.shops where id = p_shop_id and seller_id = v_seller) then
    raise exception 'shop_not_owned';
  end if;

  -- Même vente renvoyée : on rend le ticket déjà fait, sans rien recompter.
  if v_ref is not null then
    if length(v_ref) > 80 then raise exception 'client_ref_invalid'; end if;
    perform pg_advisory_xact_lock(hashtextextended(p_shop_id::text || ':' || v_ref, 0));
    select id into v_existing from public.counter_sales
     where shop_id = p_shop_id and client_ref = v_ref;
    if v_existing is not null then
      return public.counter_sale_receipt(v_existing) || jsonb_build_object('already_recorded', true);
    end if;
  end if;

  if v_method not in ('CASH','MOBILE_MONEY','OTHER') then raise exception 'payment_method_invalid'; end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0
     or jsonb_array_length(p_items) > 100 then
    raise exception 'items_required';
  end if;

  select id into v_session from public.cash_sessions where user_id = v_user and status = 'OPEN';
  if v_session is null and v_method = 'CASH' then raise exception 'cash_session_not_open'; end if;

  insert into public.counter_sales(seller_id, shop_id, cash_session_id, sold_by, payment_method, total,
                                   customer_phone, note, client_ref)
  values (v_seller, p_shop_id, v_session, v_user, v_method, 0,
          nullif(regexp_replace(coalesce(p_customer_phone,''), '[^0-9+]', '', 'g'), ''),
          nullif(trim(coalesce(p_note,'')), ''), v_ref)
  returning id, sale_number into v_sale, v_number;

  for v_item in select value from jsonb_array_elements(p_items) loop
    v_qty := coalesce((v_item->>'quantity')::integer, 0);
    if v_qty <= 0 or v_qty > 100000 then raise exception 'invalid_quantity'; end if;

    select p.id, p.name, p.price, p.status into v_product
    from public.products p where p.id = (v_item->>'product_id')::uuid and p.shop_id = p_shop_id;
    if v_product.id is null then raise exception 'product_not_in_shop'; end if;
    if v_product.status::text = 'ARCHIVED' then raise exception 'product_unavailable'; end if;
    v_name := v_product.name;
    v_price := v_product.price;

    if nullif(v_item->>'variant_id','') is not null then
      select v.id, v.name, v.price into v_variant from public.product_variants v
      where v.id = (v_item->>'variant_id')::uuid and v.product_id = v_product.id;
      if v_variant.id is null then raise exception 'invalid_variant'; end if;
      v_price := coalesce(v_variant.price, v_product.price);
      v_name := v_product.name || ' — ' || v_variant.name;
      select quantity - reserved_quantity into v_avail from public.product_variant_inventory
      where variant_id = v_variant.id for update;
      if coalesce(v_avail, 0) < v_qty then raise exception 'insufficient_stock' using hint = v_name; end if;
      update public.product_variant_inventory set quantity = quantity - v_qty, updated_at = now()
      where variant_id = v_variant.id;
    else
      if exists (select 1 from public.product_variant_inventory where product_id = v_product.id) then
        raise exception 'variant_required' using hint = v_name;
      end if;
      select quantity - reserved_quantity into v_avail from public.inventory
      where product_id = v_product.id for update;
      if coalesce(v_avail, 0) < v_qty then raise exception 'insufficient_stock' using hint = v_name; end if;
      update public.inventory set quantity = quantity - v_qty, updated_at = now() where product_id = v_product.id;
    end if;

    insert into public.counter_sale_items(sale_id, product_id, variant_id, product_name, quantity, unit_price, total)
    values (v_sale, v_product.id, nullif(v_item->>'variant_id','')::uuid, v_name, v_qty, v_price, v_price * v_qty);
    insert into public.inventory_movements(product_id, variant_id, quantity_delta, reason, reference_id, created_by, note)
    values (v_product.id, nullif(v_item->>'variant_id','')::uuid, -v_qty, 'COUNTER_SALE', v_sale, v_user,
            public.counter_ref(v_number));
    v_total := v_total + v_price * v_qty;
  end loop;

  if v_method = 'CASH' and p_amount_received is not null and p_amount_received < v_total then
    raise exception 'amount_received_too_low';
  end if;
  update public.counter_sales set total = v_total,
    amount_received = case when v_method = 'CASH' then coalesce(p_amount_received, v_total) end,
    change_given = case when v_method = 'CASH' then coalesce(p_amount_received, v_total) - v_total end
  where id = v_sale;

  return public.counter_sale_receipt(v_sale);
end;
$function$;

revoke execute on function public.record_counter_sale_once(uuid, jsonb, text, numeric, text, text, text) from public, anon;
grant execute on function public.record_counter_sale_once(uuid, jsonb, text, numeric, text, text, text) to authenticated, service_role;

-- 3 ------------------------------------------------------------------------
do $patch$
declare v_def text := pg_get_functiondef('public.courier_set_payout(text,text)'::regprocedure);
begin
  if position($o$  update public.courier_applications
     set payout_provider = v_provider, payout_phone = v_phone, updated_at = now()$o$ in v_def) = 0 then
    raise exception 'lot1: passage introuvable dans %', 'public.courier_set_payout(text,text)';
  end if;
  execute replace(v_def, $o$  update public.courier_applications
     set payout_provider = v_provider, payout_phone = v_phone, updated_at = now()$o$, $n$  -- Remplacer un numéro déjà enregistré : code personnel exigé.
  if exists (select 1 from public.courier_applications a
              where a.user_id = v_user
                and nullif(a.payout_phone, '') is not null
                and (a.payout_phone <> v_phone or coalesce(a.payout_provider, '') <> v_provider)) then
    perform private.require_recent_code();
  end if;
  update public.courier_applications
     set payout_provider = v_provider, payout_phone = v_phone, updated_at = now()$n$);
end $patch$;

-- 4 ------------------------------------------------------------------------
do $patch$
declare v_def text := pg_get_functiondef('public.admin_mark_courier_earnings_paid(uuid)'::regprocedure);
begin
  if position($o$  if not coalesce(private.is_owner(), false) then raise exception 'admin_required' using errcode = '42501'; end if;$o$ in v_def) = 0 then
    raise exception 'lot1: passage introuvable dans %', 'public.admin_mark_courier_earnings_paid(uuid)';
  end if;
  execute replace(v_def, $o$  if not coalesce(private.is_owner(), false) then raise exception 'admin_required' using errcode = '42501'; end if;$o$, $n$  if not coalesce(private.is_owner(), false) then raise exception 'admin_required' using errcode = '42501'; end if;
  perform private.require_recent_code();$n$);
end $patch$;

do $patch$
declare v_def text := pg_get_functiondef('public.admin_mark_cod_remitted(text)'::regprocedure);
begin
  if position($o$  if not coalesce(private.is_owner(), false) then raise exception 'admin_required' using errcode = '42501'; end if;$o$ in v_def) = 0 then
    raise exception 'lot1: passage introuvable dans %', 'public.admin_mark_cod_remitted(text)';
  end if;
  execute replace(v_def, $o$  if not coalesce(private.is_owner(), false) then raise exception 'admin_required' using errcode = '42501'; end if;$o$, $n$  if not coalesce(private.is_owner(), false) then raise exception 'admin_required' using errcode = '42501'; end if;
  perform private.require_recent_code();$n$);
end $patch$;

