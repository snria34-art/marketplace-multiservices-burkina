-- Achat en une étape : commander UN article depuis sa fiche, sans toucher au
-- panier du client.
--
-- Il n'y a qu'un panier actif par client (uq_carts_customer_active), et toute
-- la commande (prix, coupon, frais de livraison, stock, déclencheurs sur
-- orders) part du panier actif. Les deux fonctions ci-dessous mettent donc le
-- panier du client de côté le temps d'une transaction, créent un panier qui
-- ne contient que l'article, puis rendent le panier d'origine tel quel :
--   * buy_now_preview : même aperçu que checkout_preview, puis tout est annulé ;
--   * buy_now_checkout : même commande que checkout_cart.
-- Le client ne voit jamais l'état intermédiaire (une seule transaction).

create or replace function private.buy_now_park_cart(p_user uuid)
returns uuid
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_parked uuid;
begin
  select id into v_parked
  from public.carts
  where customer_id = p_user
    and status = 'ACTIVE'
  for update;

  if v_parked is not null then
    update public.carts set status = 'ABANDONED' where id = v_parked;
  end if;
  return v_parked;
end;
$function$;

create or replace function private.buy_now_cart(
  p_user uuid,
  p_product_id uuid,
  p_variant_id uuid,
  p_quantity integer
)
returns uuid
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_cart uuid;
begin
  -- add_to_cart vérifie produit actif, boutique ouverte, taille, stock et crée
  -- le panier (vide puisque l'autre est mis de côté).
  perform public.add_to_cart(p_product_id, p_quantity, p_variant_id);

  select id into v_cart
  from public.carts
  where customer_id = p_user
    and status = 'ACTIVE';

  if v_cart is null then
    raise exception 'cart_required';
  end if;
  return v_cart;
end;
$function$;

revoke all on function private.buy_now_park_cart(uuid) from public, anon, authenticated;
revoke all on function private.buy_now_cart(uuid, uuid, uuid, integer) from public, anon, authenticated;

create or replace function public.buy_now_preview(
  p_product_id uuid,
  p_variant_id uuid,
  p_quantity integer,
  p_address_id uuid,
  p_coupon_code text default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_user uuid := (select auth.uid());
  v_cart uuid;
  v_result jsonb;
begin
  perform private.require_active_account();
  if v_user is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;

  begin
    perform private.buy_now_park_cart(v_user);
    v_cart := private.buy_now_cart(v_user, p_product_id, p_variant_id, p_quantity);
    v_result := public.checkout_preview(v_cart, p_address_id, p_coupon_code);
    -- Annule tout ce bloc : panier d'achat direct supprimé, panier du client
    -- rendu. Seul le résultat est gardé.
    raise exception 'buy_now_preview_done' using errcode = 'P0098';
  exception
    when sqlstate 'P0098' then
      null;
  end;

  return v_result;
end;
$function$;

create or replace function public.buy_now_checkout(
  p_product_id uuid,
  p_variant_id uuid,
  p_quantity integer,
  p_address_id uuid,
  p_coupon_code text default null,
  p_idempotency_key text default null,
  p_requested_delivery_at timestamptz default null
)
returns uuid
language plpgsql
volatile
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_user uuid := (select auth.uid());
  v_existing uuid;
  v_parked uuid;
  v_cart uuid;
  v_order uuid;
begin
  perform private.require_active_account();
  if v_user is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  if p_idempotency_key is null or length(trim(p_idempotency_key)) < 8 then
    raise exception 'idempotency_key_required';
  end if;
  if p_address_id is null then
    raise exception 'delivery_address_id_required';
  end if;

  -- Même clé déjà commandée (double appui, réseau qui reprend) : même commande,
  -- sans toucher au panier.
  select order_id into v_existing
  from public.checkout_requests
  where user_id = v_user
    and idempotency_key = p_idempotency_key;
  if v_existing is not null then
    return v_existing;
  end if;

  v_parked := private.buy_now_park_cart(v_user);
  v_cart := private.buy_now_cart(v_user, p_product_id, p_variant_id, p_quantity);

  if p_requested_delivery_at is not null then
    update public.carts
    set requested_delivery_at = p_requested_delivery_at
    where id = v_cart;
  end if;

  -- Frais de livraison recalculés par checkout_cart lui-même.
  v_order := public.checkout_cart(
    v_cart,
    jsonb_build_object('id', p_address_id),
    0,
    nullif(trim(coalesce(p_coupon_code, '')), ''),
    p_idempotency_key
  );

  -- Le panier du client revient, avec ses articles.
  if v_parked is not null then
    update public.carts
    set status = 'ACTIVE'
    where id = v_parked;
  end if;

  return v_order;
end;
$function$;

revoke all on function public.buy_now_preview(uuid, uuid, integer, uuid, text) from public, anon;
grant execute on function public.buy_now_preview(uuid, uuid, integer, uuid, text) to authenticated;
revoke all on function public.buy_now_checkout(uuid, uuid, integer, uuid, text, text, timestamptz) from public, anon;
grant execute on function public.buy_now_checkout(uuid, uuid, integer, uuid, text, text, timestamptz) to authenticated;
