-- BASE LOCALE DE CAPTURES UNIQUEMENT (jamais la base en ligne).
-- Cliente fictive : adresse, un article déjà au panier, livraison à 500 F,
-- paiement à la livraison sans pièce d'identité (réglage local).
do $$
declare
  v_user uuid := (select id from auth.users where email = 'cliente.demo@marketplace.test');
  v_cart uuid;
begin
  update public.profiles set status = 'ACTIVE'::public.account_status
  where id = v_user;
  insert into public.delivery_addresses(customer_id, label, recipient_name, phone, address_line, sector, city, is_default)
  values (v_user, 'Maison', 'Awa', '+22670000001', 'Près du marché', 'Secteur 15', 'Ouagadougou', true);

  update public.delivery_pricing_rules set active = false;
  insert into public.delivery_pricing_rules(name, min_distance_km, max_distance_km, base_fee, per_km_fee, per_stop_fee)
  values ('Démo', 0, null, 500, 0, 0);
  insert into public.platform_settings(key, value) values
    ('delivery_fee_mode', '{"mode":"RULES"}'::jsonb),
    ('cod', '{"require_kyc": false}'::jsonb)
  on conflict (key) do update set value = excluded.value;

  insert into public.carts(customer_id, status) values (v_user, 'ACTIVE') returning id into v_cart;
  insert into public.cart_items(cart_id, product_id, variant_id, quantity, unit_price)
  select v_cart, p.id, null, 2, p.price from public.products p where p.slug = 'fiche-r04';
end $$;
