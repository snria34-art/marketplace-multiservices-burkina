-- Coupons complets et délai d'expédition :
--  1. La remise d'un coupon est répartie sur les sous-commandes et comptabilisée
--     (avant : la remise n'entrait pas dans le grand livre -> fonds client négatifs).
--     Coupon vendeur : la remise est à la charge du vendeur (retenue sur son solde).
--     Coupon plateforme : la remise est à la charge de la plateforme (charge).
--  2. Remise en % arrondie au franc.
--  3. Aperçu du coupon avant paiement (preview_coupon).
--  4. Coupons visibles sur la fiche produit (product_coupons).
--  5. Coupons plateforme créés par l'admin (code personnel exigé).
--  6. Délai d'expédition par boutique (handling_hours) affiché aux clients.

-- 1. Colonnes ------------------------------------------------------------------
alter table public.order_groups
  add column if not exists discount_amount numeric(14,2) not null default 0,
  add column if not exists discount_funded_by text;
alter table public.order_groups drop constraint if exists order_groups_discount_valid;
alter table public.order_groups add constraint order_groups_discount_valid
  check (discount_amount >= 0 and discount_amount <= subtotal
         and (discount_funded_by is null or discount_funded_by in ('SELLER','PLATFORM')));

alter table public.shops
  add column if not exists handling_hours integer not null default 48;
alter table public.shops drop constraint if exists shops_handling_hours_valid;
alter table public.shops add constraint shops_handling_hours_valid
  check (handling_hours between 1 and 168);

alter table public.seller_ledger drop constraint if exists seller_ledger_entry_type_check;
alter table public.seller_ledger add constraint seller_ledger_entry_type_check
  check (entry_type in ('SALE','COMMISSION','REFUND','PAYOUT','ADJUSTMENT','COMMISSION_REVERSAL',
                        'SALE_REVERSAL','PAYOUT_REVERSAL','COUPON'));

-- 2. Répartition de la remise sur les sous-commandes -----------------------------
create or replace function private.allocate_order_discount(p_order_id uuid, p_coupon_id uuid, p_discount numeric)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_coupon public.coupons%rowtype;
  v_base numeric;
  v_left numeric := p_discount;
  v_part numeric;
  v_n integer;
  v_i integer := 0;
  g record;
begin
  if p_discount is null or p_discount <= 0 then return; end if;
  select * into v_coupon from public.coupons where id = p_coupon_id;

  select coalesce(sum(og.subtotal),0), count(*) into v_base, v_n
  from public.order_groups og join public.shops sh on sh.id = og.shop_id
  where og.order_id = p_order_id
    and (v_coupon.seller_id is null or sh.seller_id = v_coupon.seller_id);
  if v_base <= 0 then return; end if;

  for g in
    select og.id, og.subtotal
    from public.order_groups og join public.shops sh on sh.id = og.shop_id
    where og.order_id = p_order_id
      and (v_coupon.seller_id is null or sh.seller_id = v_coupon.seller_id)
    order by og.subtotal, og.id
  loop
    v_i := v_i + 1;
    v_part := case when v_i = v_n then v_left
                   else least(round(p_discount * g.subtotal / v_base, 0), v_left) end;
    v_part := least(v_part, g.subtotal);
    update public.order_groups
       set discount_amount = v_part,
           discount_funded_by = case when v_coupon.seller_id is null then 'PLATFORM' else 'SELLER' end
     where id = g.id;
    v_left := v_left - v_part;
  end loop;
end;
$$;
revoke all on function private.allocate_order_discount(uuid, uuid, numeric) from public, anon, authenticated;

-- 3. checkout_cart : arrondi au franc + répartition (modification ciblée) --------
do $patch$
declare
  v_def text := pg_get_functiondef('public.checkout_cart(uuid,jsonb,numeric,text,text)'::regprocedure);
begin
  if strpos(v_def, 'private.allocate_order_discount') > 0 then
    return;
  end if;
  if strpos(v_def, E'v_coupon_base * v_coupon.discount_value / 100,\n        2\n') = 0 then
    raise exception 'checkout_cart_percent_pattern_not_found';
  end if;
  v_def := replace(v_def, E'v_coupon_base * v_coupon.discount_value / 100,\n        2\n',
                          E'v_coupon_base * v_coupon.discount_value / 100,\n        0\n');
  if strpos(v_def, E'  if v_coupon_id is not null then\n    insert into public.coupon_usage(') = 0 then
    raise exception 'checkout_cart_usage_pattern_not_found';
  end if;
  v_def := replace(v_def, E'  if v_coupon_id is not null then\n    insert into public.coupon_usage(',
    E'  if v_coupon_id is not null then\n    perform private.allocate_order_discount(v_order, v_coupon_id, v_discount);\n    insert into public.coupon_usage(');
  execute v_def;
end
$patch$;

-- 4. Grand livre : remise vendeur et remise plateforme ------------------------------
create or replace function private.ledger_on_seller_entry()
returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare
  v_abs numeric := abs(new.amount);
  v_other text;
  v_order uuid;
begin
  v_other := case new.entry_type
    when 'SALE' then 'CUSTOMER_FUNDS_HELD'
    when 'SALE_REVERSAL' then 'CUSTOMER_FUNDS_HELD'
    when 'REFUND' then 'CUSTOMER_FUNDS_HELD'
    when 'COUPON' then 'CUSTOMER_FUNDS_HELD'
    when 'COMMISSION' then 'PLATFORM_COMMISSION'
    when 'COMMISSION_REVERSAL' then 'PLATFORM_COMMISSION'
    when 'PAYOUT' then 'PAYOUTS_IN_TRANSIT'
    when 'PAYOUT_REVERSAL' then 'PAYOUTS_IN_TRANSIT'
    else 'PLATFORM_ADJUSTMENTS' end;

  select og.order_id into v_order from public.order_groups og where og.id = new.order_group_id;

  perform private.post_journal('SELLER_' || new.entry_type, 'seller_ledger', new.id::text,
    case when new.amount > 0 then jsonb_build_array(
        jsonb_build_object('account', v_other, 'debit', v_abs),
        jsonb_build_object('account','SELLER_PAYABLE','credit', v_abs, 'seller_id', new.seller_id))
    else jsonb_build_array(
        jsonb_build_object('account','SELLER_PAYABLE','debit', v_abs, 'seller_id', new.seller_id),
        jsonb_build_object('account', v_other, 'credit', v_abs)) end,
    v_order, new.order_group_id, new.seller_id, new.entry_type);
  return null;
end $$;

create or replace function private.settle_order(p_order_id uuid)
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_order public.orders%rowtype;
  v_group record;
  v_count integer := 0;
begin
  select * into v_order from public.orders where id = p_order_id for update;
  if not found or v_order.completed_at is null then
    return 0;
  end if;

  for v_group in
    select og.id, og.discount_amount, og.discount_funded_by, sh.seller_id
    from public.order_groups og join public.shops sh on sh.id = og.shop_id
    where og.order_id = p_order_id and og.status = 'DELIVERED'
      and not exists (select 1 from public.commissions c where c.order_group_id = og.id)
  loop
    if private.finalize_group_with_rules(v_group.id) and v_group.discount_amount > 0 then
      if v_group.discount_funded_by = 'SELLER' then
        -- Coupon du vendeur : la remise est retenue sur sa vente.
        insert into public.seller_ledger(seller_id, order_group_id, entry_type, amount, currency, reference_id)
        values (v_group.seller_id, v_group.id, 'COUPON', -v_group.discount_amount, 'XOF', v_group.id);
      else
        -- Coupon plateforme : la plateforme paie la remise.
        perform private.post_journal('PLATFORM_COUPON', 'order_groups', v_group.id::text,
          jsonb_build_array(
            jsonb_build_object('account','PLATFORM_ADJUSTMENTS','debit', v_group.discount_amount),
            jsonb_build_object('account','CUSTOMER_FUNDS_HELD','credit', v_group.discount_amount)),
          p_order_id, v_group.id, null, 'Coupon plateforme');
      end if;
    end if;
    v_count := v_count + 1;
  end loop;

  if coalesce(v_order.delivery_fee, 0) > 0 then
    perform private.post_journal('DELIVERY_FEE_EARNED', 'orders', p_order_id::text,
      jsonb_build_array(
        jsonb_build_object('account','CUSTOMER_FUNDS_HELD','debit', v_order.delivery_fee),
        jsonb_build_object('account','DELIVERY_FEES','credit', v_order.delivery_fee)),
      p_order_id, null, null, 'Frais de livraison');
  end if;
  return v_count;
end;
$$;
revoke all on function private.settle_order(uuid) from public, anon, authenticated;

-- Remboursement d'une sous-commande refusée : le client récupère ce qu'il a payé
-- pour elle, donc sous-total moins la remise qui lui a été accordée.
do $patch$
declare
  v_def text := pg_get_functiondef('private.queue_seller_refusal_refund(uuid,text)'::regprocedure);
begin
  if strpos(v_def, 'discount_amount') > 0 then return; end if;
  if strpos(v_def, '  v_amount := v_group.subtotal') = 0 then
    raise exception 'refusal_refund_pattern_not_found';
  end if;
  v_def := replace(v_def, '  v_amount := v_group.subtotal',
                   '  v_amount := v_group.subtotal - coalesce(v_group.discount_amount, 0)');
  execute v_def;
end
$patch$;

-- Solde vendeur « en attente » : net de ses coupons.
do $patch$
declare
  v_def text := pg_get_functiondef('public.my_seller_balance()'::regprocedure);
begin
  if strpos(v_def, 'discount_funded_by') > 0 then return; end if;
  if strpos(v_def, 'coalesce(sum(og.subtotal),0)') = 0 then
    raise exception 'seller_balance_pattern_not_found';
  end if;
  v_def := replace(v_def, 'coalesce(sum(og.subtotal),0)',
    'coalesce(sum(og.subtotal - case when og.discount_funded_by = ''SELLER'' then og.discount_amount else 0 end),0)');
  v_def := replace(v_def, $s$where seller_id = v_seller and entry_type = 'REFUND'),$s$,
    $s$where seller_id = v_seller and entry_type = 'REFUND'),
    'coupons', (select coalesce(-sum(amount),0) from public.seller_ledger
                where seller_id = v_seller and entry_type = 'COUPON'),$s$);
  execute v_def;
end
$patch$;

-- 5. Aperçu du coupon (même calcul que le paiement) ---------------------------------
create or replace function public.preview_coupon(p_cart_id uuid, p_code text)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user uuid := (select auth.uid());
  v_coupon public.coupons%rowtype;
  v_base numeric := 0;
  v_subtotal numeric := 0;
  v_discount numeric;
  v_item record;
begin
  perform private.require_active_account();
  if not exists (select 1 from public.carts where id = p_cart_id and customer_id = v_user and status = 'ACTIVE') then
    raise exception 'cart_not_active_or_not_owned';
  end if;
  select * into v_coupon from public.coupons
  where code = upper(trim(coalesce(p_code,'')))::citext and active;
  if not found then raise exception 'coupon_invalid'; end if;
  if now() < v_coupon.starts_at then raise exception 'coupon_not_started'; end if;
  if v_coupon.ends_at is not null and now() >= v_coupon.ends_at then raise exception 'coupon_expired'; end if;
  if v_coupon.max_uses is not null and v_coupon.used_count >= v_coupon.max_uses then
    raise exception 'coupon_exhausted';
  end if;
  if exists (select 1 from public.coupon_usage where coupon_id = v_coupon.id and user_id = v_user) then
    raise exception 'coupon_already_used';
  end if;

  for v_item in
    select ci.product_id, ci.quantity, coalesce(pv.price, p.price) base, sh.seller_id
    from public.cart_items ci
    join public.products p on p.id = ci.product_id
    join public.shops sh on sh.id = p.shop_id
    left join public.product_variants pv on pv.id = ci.variant_id
    where ci.cart_id = p_cart_id
  loop
    v_subtotal := v_subtotal + private.tiered_unit_price(v_item.product_id, v_item.base, p_cart_id) * v_item.quantity;
    if v_coupon.seller_id is null or v_coupon.seller_id = v_item.seller_id then
      v_base := v_base + private.tiered_unit_price(v_item.product_id, v_item.base, p_cart_id) * v_item.quantity;
    end if;
  end loop;

  if v_base = 0 then raise exception 'coupon_not_applicable'; end if;
  if v_base < v_coupon.min_order_amount then
    raise exception 'coupon_minimum_not_reached'
      using hint = 'Minimum ' || v_coupon.min_order_amount || ' FCFA d''achat.';
  end if;
  v_discount := case v_coupon.discount_type
    when 'PERCENT' then round(v_base * v_coupon.discount_value / 100, 0)
    else least(v_coupon.discount_value, v_base) end;
  v_discount := least(v_discount, v_subtotal);

  return jsonb_build_object('code', v_coupon.code, 'discount', v_discount,
    'scope', case when v_coupon.seller_id is null then 'PLATFORM' else 'SHOP' end,
    'eligible_amount', v_base, 'subtotal', v_subtotal);
end;
$$;
revoke all on function public.preview_coupon(uuid, text) from public, anon;
grant execute on function public.preview_coupon(uuid, text) to authenticated;

-- 6. Coupons visibles sur une fiche produit (boutique + plateforme) ------------------
create or replace function public.product_coupons(p_product_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'code', c.code, 'discount_type', c.discount_type, 'discount_value', c.discount_value,
           'min_order_amount', c.min_order_amount, 'ends_at', c.ends_at,
           'scope', case when c.seller_id is null then 'PLATFORM' else 'SHOP' end)
         order by (c.seller_id is null) desc, c.min_order_amount), '[]'::jsonb)
  from public.products p
  join public.shops sh on sh.id = p.shop_id
  join public.coupons c on (c.seller_id = sh.seller_id or c.seller_id is null)
  where p.id = p_product_id and p.status = 'ACTIVE'
    and c.active and now() >= c.starts_at and (c.ends_at is null or now() < c.ends_at)
    and (c.max_uses is null or c.used_count < c.max_uses);
$$;
revoke all on function public.product_coupons(uuid) from public;
grant execute on function public.product_coupons(uuid) to anon, authenticated;

-- 7. Coupons plateforme (admin) ------------------------------------------------------
create or replace function public.admin_create_platform_coupon(
  p_code text, p_discount_type text, p_discount_value numeric,
  p_min_order_amount numeric default 0, p_max_uses integer default null,
  p_starts_at timestamptz default now(), p_ends_at timestamptz default null)
returns uuid
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_code text := upper(trim(coalesce(p_code,'')));
  v_type text := upper(trim(coalesce(p_discount_type,'')));
  v_end timestamptz := coalesce(p_ends_at, now() + interval '30 days');
  v_id uuid;
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'admin_required'; end if;
  -- Un coupon plateforme coûte de l'argent à la plateforme : code personnel.
  perform private.require_recent_code();
  if v_code !~ '^[A-Z0-9_-]{3,32}$' then raise exception 'coupon_code_invalid'; end if;
  if v_type not in ('PERCENT','FIXED') then raise exception 'coupon_type_invalid'; end if;
  if p_discount_value is null or p_discount_value <= 0 then raise exception 'discount_value_invalid'; end if;
  if v_type = 'PERCENT' and p_discount_value > 90 then raise exception 'percent_too_high'; end if;
  if p_min_order_amount is null or p_min_order_amount < 0 then raise exception 'min_order_invalid'; end if;
  if v_type = 'FIXED' and p_min_order_amount > 0 and p_discount_value >= p_min_order_amount then
    raise exception 'discount_above_minimum';
  end if;
  if p_max_uses is not null and p_max_uses <= 0 then raise exception 'max_uses_invalid'; end if;
  if p_starts_at is null or v_end <= p_starts_at then raise exception 'coupon_dates_invalid'; end if;

  insert into public.coupons(seller_id, code, discount_type, discount_value, min_order_amount,
                             max_uses, used_count, starts_at, ends_at, active)
  values (null, v_code, v_type, p_discount_value, p_min_order_amount, p_max_uses, 0,
          p_starts_at, v_end, true)
  returning id into v_id;
  return v_id;
exception when unique_violation then
  raise exception 'coupon_code_taken';
end;
$$;
revoke all on function public.admin_create_platform_coupon(text,text,numeric,numeric,integer,timestamptz,timestamptz) from public, anon;
grant execute on function public.admin_create_platform_coupon(text,text,numeric,numeric,integer,timestamptz,timestamptz) to authenticated;

create or replace function public.admin_list_platform_coupons()
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'admin_required'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object(
      'id', c.id, 'code', c.code, 'discount_type', c.discount_type, 'discount_value', c.discount_value,
      'min_order_amount', c.min_order_amount, 'max_uses', c.max_uses, 'used_count', c.used_count,
      'starts_at', c.starts_at, 'ends_at', c.ends_at, 'active', c.active,
      'cost', (select coalesce(sum(og.discount_amount),0) from public.coupon_usage u
               join public.order_groups og on og.order_id = u.order_id and og.discount_funded_by = 'PLATFORM'
               where u.coupon_id = c.id))
    order by c.ends_at desc) from public.coupons c where c.seller_id is null), '[]'::jsonb);
end;
$$;
revoke all on function public.admin_list_platform_coupons() from public, anon;
grant execute on function public.admin_list_platform_coupons() to authenticated;

create or replace function public.admin_set_platform_coupon_active(p_coupon_id uuid, p_active boolean)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  if not private.is_admin() then raise exception 'admin_required'; end if;
  update public.coupons set active = p_active where id = p_coupon_id and seller_id is null;
  if not found then raise exception 'coupon_not_found'; end if;
end;
$$;
revoke all on function public.admin_set_platform_coupon_active(uuid, boolean) from public, anon;
grant execute on function public.admin_set_platform_coupon_active(uuid, boolean) to authenticated;

-- 8. Délai d'expédition de la boutique ---------------------------------------------
create or replace function public.seller_set_handling_hours(p_shop_id uuid, p_hours integer)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  perform private.require_active_account();
  if p_hours is null or p_hours < 1 or p_hours > 168 then raise exception 'handling_hours_invalid'; end if;
  update public.shops set handling_hours = p_hours, updated_at = now()
  where id = p_shop_id and seller_id = private.owned_seller_id((select auth.uid()));
  if not found then raise exception 'shop_not_owned'; end if;
end;
$$;
revoke all on function public.seller_set_handling_hours(uuid, integer) from public, anon;
grant execute on function public.seller_set_handling_hours(uuid, integer) to authenticated;
