-- Données de démonstration (demandées par le propriétaire le 2026-12-03).
-- 1 compte vendeur de démo (connexion impossible), 3 boutiques actives et
-- vérifiées, 24 produits actifs avec stock, conditionnements, prix de gros
-- et offres d'achat groupé. Pas de photos (les visuels s'affichent par défaut).
-- Suppression : supabase/seed/demo_catalog_remove.sql
do $seed$
declare
  v_user uuid := 'de300000-0000-4000-8000-000000000001';
  v_seller uuid := 'de300000-0000-4000-8000-000000000002';
  v_shop uuid;
  v_product uuid;
  v_variant uuid;
begin
  if exists (select 1 from auth.users where id = v_user) then
    raise notice 'Démo déjà présente'; return;
  end if;
  insert into auth.users(id, instance_id, aud, role, email, encrypted_password, email_confirmed_at,
                         raw_app_meta_data, raw_user_meta_data, created_at, updated_at, banned_until)
  values (v_user, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
          'vendeur-demo@marketplace-burkina.invalid', extensions.crypt(gen_random_uuid()::text, extensions.gen_salt('bf')),
          now(), '{"provider":"email","providers":["email"]}', '{"display_name":"Vendeur démo"}',
          now(), now(), 'infinity');
  update public.profiles set first_name = 'Vendeur', last_name = 'Démo', display_name = 'Vendeur démo' where id = v_user;
  insert into public.sellers(id, user_id, verification_status, business_name, business_phone)
  values (v_seller, v_user, 'VERIFIED', 'Démo Marketplace Burkina', '+22600000000');
  insert into public.user_roles(user_id, role) values (v_user, 'SELLER') on conflict do nothing;
  insert into public.shops(id, seller_id, name, normalized_name, description, phone, address, status, verification_status, handling_hours)
  values ('de300000-0000-4000-8000-000000000101', v_seller, 'Épicerie Démo Ouaga', 'épicerie démo ouaga', 'Épicerie et produits de grande consommation (boutique de démonstration).', '+22600000000', 'Ouagadougou, Ouaga 2000', 'ACTIVE', 'VERIFIED', 24);
  insert into public.shops(id, seller_id, name, normalized_name, description, phone, address, status, verification_status, handling_hours)
  values ('de300000-0000-4000-8000-000000000102', v_seller, 'Mode & Artisanat Démo', 'mode & artisanat démo', 'Faso Dan Fani, pagnes, cuir et karité (boutique de démonstration).', '+22600000000', 'Ouagadougou, Gounghin', 'ACTIVE', 'VERIFIED', 48);
  insert into public.shops(id, seller_id, name, normalized_name, description, phone, address, status, verification_status, handling_hours)
  values ('de300000-0000-4000-8000-000000000103', v_seller, 'Électro Démo Burkina', 'électro démo burkina', 'Téléphones, électroménager et solaire (boutique de démonstration).', '+22600000000', 'Bobo-Dioulasso, centre-ville', 'ACTIVE', 'VERIFIED', 24);
  insert into public.products(id, shop_id, category_id, name, slug, description, price, compare_at_price, status, is_expirable,
                              group_price, group_target, group_duration_hours, min_order_qty)
  values ('de300000-0000-4000-8001-000000000001', 'de300000-0000-4000-8000-000000000101', '7eceaafa-5123-4519-8448-c460eec5b0e9', 'Riz parfumé 25 kg', 'riz-parfume-25-kg-demo', 'Riz long grain parfumé, sac de 25 kg. Idéal pour la famille et les restaurants.', 16500, 18000, 'ACTIVE', false,
          14900, 4, 24, 1);
  insert into public.product_variants(product_id, name, price, sort_order, active) values ('de300000-0000-4000-8001-000000000001', 'Sac 5 kg', 3600, 0, true) returning id into v_variant;
  insert into public.product_variant_inventory(variant_id, product_id, quantity, reserved_quantity) values (v_variant, 'de300000-0000-4000-8001-000000000001', 120, 0);
  insert into public.product_variants(product_id, name, price, sort_order, active) values ('de300000-0000-4000-8001-000000000001', 'Sac 25 kg', 16500, 1, true) returning id into v_variant;
  insert into public.product_variant_inventory(variant_id, product_id, quantity, reserved_quantity) values (v_variant, 'de300000-0000-4000-8001-000000000001', 80, 0);
  insert into public.product_variants(product_id, name, price, sort_order, active) values ('de300000-0000-4000-8001-000000000001', 'Sac 50 kg', 32000, 2, true) returning id into v_variant;
  insert into public.product_variant_inventory(variant_id, product_id, quantity, reserved_quantity) values (v_variant, 'de300000-0000-4000-8001-000000000001', 30, 0);
  insert into public.product_price_tiers(product_id, min_qty, discount_percent) values ('de300000-0000-4000-8001-000000000001', 5, 3);
  insert into public.product_price_tiers(product_id, min_qty, discount_percent) values ('de300000-0000-4000-8001-000000000001', 10, 6);
  insert into public.products(id, shop_id, category_id, name, slug, description, price, compare_at_price, status, is_expirable,
                              group_price, group_target, group_duration_hours, min_order_qty)
  values ('de300000-0000-4000-8001-000000000002', 'de300000-0000-4000-8000-000000000101', '7eceaafa-5123-4519-8448-c460eec5b0e9', 'Riz local de Bagré 50 kg', 'riz-local-de-bagre-50-kg-demo', 'Riz blanc produit à Bagré, sac de 50 kg.', 27500, null, 'ACTIVE', false,
          null, 4, 24, 1);
  insert into public.inventory(product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8001-000000000002', 40, 0);
  insert into public.product_price_tiers(product_id, min_qty, discount_percent) values ('de300000-0000-4000-8001-000000000002', 3, 4);
  insert into public.products(id, shop_id, category_id, name, slug, description, price, compare_at_price, status, is_expirable,
                              group_price, group_target, group_duration_hours, min_order_qty)
  values ('de300000-0000-4000-8001-000000000003', 'de300000-0000-4000-8000-000000000101', '4b76cca8-c425-4abf-b43e-4cfdf3756d05', 'Huile végétale 20 L', 'huile-vegetale-20-l-demo', 'Bidon de 20 litres d’huile végétale raffinée.', 24000, 26000, 'ACTIVE', false,
          21900, 4, 24, 1);
  insert into public.inventory(product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8001-000000000003', 35, 0);
  insert into public.product_price_tiers(product_id, min_qty, discount_percent) values ('de300000-0000-4000-8001-000000000003', 5, 5);
  insert into public.products(id, shop_id, category_id, name, slug, description, price, compare_at_price, status, is_expirable,
                              group_price, group_target, group_duration_hours, min_order_qty)
  values ('de300000-0000-4000-8001-000000000004', 'de300000-0000-4000-8000-000000000101', 'd76ea9b0-6c16-4b5f-aab0-9ac050abfa2b', 'Farine de blé 50 kg', 'farine-de-ble-50-kg-demo', 'Farine de boulangerie, sac de 50 kg.', 23000, null, 'ACTIVE', false,
          null, 4, 24, 1);
  insert into public.inventory(product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8001-000000000004', 25, 0);
  insert into public.products(id, shop_id, category_id, name, slug, description, price, compare_at_price, status, is_expirable,
                              group_price, group_target, group_duration_hours, min_order_qty)
  values ('de300000-0000-4000-8001-000000000005', 'de300000-0000-4000-8000-000000000101', '9e79f83b-dfb4-448a-8687-b78a3f4ad83e', 'Mil local 10 kg', 'mil-local-10-kg-demo', 'Mil nettoyé, sac de 10 kg, pour tô et bouillie.', 4500, null, 'ACTIVE', false,
          null, 4, 24, 1);
  insert into public.inventory(product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8001-000000000005', 60, 0);
  insert into public.products(id, shop_id, category_id, name, slug, description, price, compare_at_price, status, is_expirable,
                              group_price, group_target, group_duration_hours, min_order_qty)
  values ('de300000-0000-4000-8001-000000000006', 'de300000-0000-4000-8000-000000000101', '58837f57-c652-4004-be8c-af9635ef29b9', 'Soumbala en boule (lot de 10)', 'soumbala-en-boule-lot-de-10-demo', 'Soumbala traditionnel, 10 boules.', 2500, null, 'ACTIVE', false,
          null, 4, 24, 2);
  insert into public.inventory(product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8001-000000000006', 100, 0);
  insert into public.products(id, shop_id, category_id, name, slug, description, price, compare_at_price, status, is_expirable,
                              group_price, group_target, group_duration_hours, min_order_qty)
  values ('de300000-0000-4000-8001-000000000007', 'de300000-0000-4000-8000-000000000101', '680455be-ddd0-4a5b-8f91-5ed382c512aa', 'Jus de bissap 1 L (carton de 12)', 'jus-de-bissap-1-l-carton-de-12-demo', 'Bissap naturel en bouteilles de 1 L, carton de 12.', 9000, 10200, 'ACTIVE', false,
          7900, 3, 24, 1);
  insert into public.inventory(product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8001-000000000007', 50, 0);
  insert into public.products(id, shop_id, category_id, name, slug, description, price, compare_at_price, status, is_expirable,
                              group_price, group_target, group_duration_hours, min_order_qty)
  values ('de300000-0000-4000-8001-000000000008', 'de300000-0000-4000-8000-000000000102', 'd6d9a9e9-582f-40b6-a045-9ebc82bbfbc9', 'Pagne Faso Dan Fani 2 m', 'pagne-faso-dan-fani-2-m-demo', 'Tissu Faso Dan Fani tissé à la main, 2 mètres.', 12000, null, 'ACTIVE', false,
          null, 4, 24, 1);
  insert into public.product_variants(product_id, name, price, sort_order, active) values ('de300000-0000-4000-8001-000000000008', 'Bleu et blanc', 12000, 0, true) returning id into v_variant;
  insert into public.product_variant_inventory(variant_id, product_id, quantity, reserved_quantity) values (v_variant, 'de300000-0000-4000-8001-000000000008', 10, 0);
  insert into public.product_variants(product_id, name, price, sort_order, active) values ('de300000-0000-4000-8001-000000000008', 'Rouge et jaune', 12000, 1, true) returning id into v_variant;
  insert into public.product_variant_inventory(variant_id, product_id, quantity, reserved_quantity) values (v_variant, 'de300000-0000-4000-8001-000000000008', 10, 0);
  insert into public.product_variants(product_id, name, price, sort_order, active) values ('de300000-0000-4000-8001-000000000008', 'Noir et vert', 12500, 2, true) returning id into v_variant;
  insert into public.product_variant_inventory(variant_id, product_id, quantity, reserved_quantity) values (v_variant, 'de300000-0000-4000-8001-000000000008', 10, 0);
  insert into public.products(id, shop_id, category_id, name, slug, description, price, compare_at_price, status, is_expirable,
                              group_price, group_target, group_duration_hours, min_order_qty)
  values ('de300000-0000-4000-8001-000000000009', 'de300000-0000-4000-8000-000000000102', '09b8a6fa-d472-4580-8f55-f3adf3ad5a46', 'Wax hollandais 6 yards', 'wax-hollandais-6-yards-demo', 'Pagne wax 6 yards, motifs variés.', 15000, 17500, 'ACTIVE', false,
          13500, 3, 24, 1);
  insert into public.inventory(product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8001-000000000009', 40, 0);
  insert into public.product_price_tiers(product_id, min_qty, discount_percent) values ('de300000-0000-4000-8001-000000000009', 3, 5);
  insert into public.products(id, shop_id, category_id, name, slug, description, price, compare_at_price, status, is_expirable,
                              group_price, group_target, group_duration_hours, min_order_qty)
  values ('de300000-0000-4000-8001-000000000010', 'de300000-0000-4000-8000-000000000102', 'dfbf538a-284f-4fc2-9066-d0c2abd6184b', 'Sandales en cuir artisanales', 'sandales-en-cuir-artisanales-demo', 'Sandales en cuir fabriquées à Ouagadougou.', 8000, null, 'ACTIVE', false,
          null, 4, 24, 1);
  insert into public.product_variants(product_id, name, price, sort_order, active) values ('de300000-0000-4000-8001-000000000010', 'Pointure 40', 8000, 0, true) returning id into v_variant;
  insert into public.product_variant_inventory(variant_id, product_id, quantity, reserved_quantity) values (v_variant, 'de300000-0000-4000-8001-000000000010', 10, 0);
  insert into public.product_variants(product_id, name, price, sort_order, active) values ('de300000-0000-4000-8001-000000000010', 'Pointure 42', 8000, 1, true) returning id into v_variant;
  insert into public.product_variant_inventory(variant_id, product_id, quantity, reserved_quantity) values (v_variant, 'de300000-0000-4000-8001-000000000010', 15, 0);
  insert into public.product_variants(product_id, name, price, sort_order, active) values ('de300000-0000-4000-8001-000000000010', 'Pointure 44', 8500, 2, true) returning id into v_variant;
  insert into public.product_variant_inventory(variant_id, product_id, quantity, reserved_quantity) values (v_variant, 'de300000-0000-4000-8001-000000000010', 10, 0);
  insert into public.products(id, shop_id, category_id, name, slug, description, price, compare_at_price, status, is_expirable,
                              group_price, group_target, group_duration_hours, min_order_qty)
  values ('de300000-0000-4000-8001-000000000011', 'de300000-0000-4000-8000-000000000102', 'ccf19397-fc3e-4e26-b7cf-e5bcc9fa37e1', 'Sac en cuir de Ouaga', 'sac-en-cuir-de-ouaga-demo', 'Sac à main en cuir tanné, fait main.', 18000, 22000, 'ACTIVE', false,
          null, 4, 24, 1);
  insert into public.inventory(product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8001-000000000011', 15, 0);
  insert into public.products(id, shop_id, category_id, name, slug, description, price, compare_at_price, status, is_expirable,
                              group_price, group_target, group_duration_hours, min_order_qty)
  values ('de300000-0000-4000-8001-000000000012', 'de300000-0000-4000-8000-000000000102', '96e55ee5-f29c-414f-accf-f73eb6f1d55c', 'Savon au karité (lot de 6)', 'savon-au-karite-lot-de-6-demo', 'Savons naturels au beurre de karité, lot de 6.', 3000, null, 'ACTIVE', false,
          2500, 5, 24, 1);
  insert into public.inventory(product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8001-000000000012', 120, 0);
  insert into public.product_price_tiers(product_id, min_qty, discount_percent) values ('de300000-0000-4000-8001-000000000012', 10, 10);
  insert into public.products(id, shop_id, category_id, name, slug, description, price, compare_at_price, status, is_expirable,
                              group_price, group_target, group_duration_hours, min_order_qty)
  values ('de300000-0000-4000-8001-000000000013', 'de300000-0000-4000-8000-000000000102', 'df071378-f1de-4441-b8e0-8100769e98c9', 'Beurre de karité pur 500 g', 'beurre-de-karite-pur-500-g-demo', 'Beurre de karité non raffiné, pot de 500 g.', 3500, null, 'ACTIVE', false,
          null, 4, 24, 1);
  insert into public.inventory(product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8001-000000000013', 80, 0);
  insert into public.products(id, shop_id, category_id, name, slug, description, price, compare_at_price, status, is_expirable,
                              group_price, group_target, group_duration_hours, min_order_qty)
  values ('de300000-0000-4000-8001-000000000014', 'de300000-0000-4000-8000-000000000103', 'c3b5efe1-9397-47dd-b33e-89e10f1460c5', 'Smartphone Android 6,5" 128 Go', 'smartphone-android-6-5-128-go-demo', 'Écran 6,5 pouces, 128 Go, double SIM, batterie 5000 mAh.', 85000, 95000, 'ACTIVE', false,
          79000, 3, 24, 1);
  insert into public.product_variants(product_id, name, price, sort_order, active) values ('de300000-0000-4000-8001-000000000014', 'Noir 128 Go', 85000, 0, true) returning id into v_variant;
  insert into public.product_variant_inventory(variant_id, product_id, quantity, reserved_quantity) values (v_variant, 'de300000-0000-4000-8001-000000000014', 6, 0);
  insert into public.product_variants(product_id, name, price, sort_order, active) values ('de300000-0000-4000-8001-000000000014', 'Bleu 128 Go', 85000, 1, true) returning id into v_variant;
  insert into public.product_variant_inventory(variant_id, product_id, quantity, reserved_quantity) values (v_variant, 'de300000-0000-4000-8001-000000000014', 6, 0);
  insert into public.products(id, shop_id, category_id, name, slug, description, price, compare_at_price, status, is_expirable,
                              group_price, group_target, group_duration_hours, min_order_qty)
  values ('de300000-0000-4000-8001-000000000015', 'de300000-0000-4000-8000-000000000103', '7e3ba4b6-957b-4486-b107-75f7af37c5ed', 'Téléphone simple double SIM', 'telephone-simple-double-sim-demo', 'Téléphone robuste, radio FM, lampe, autonomie longue.', 9500, null, 'ACTIVE', false,
          null, 4, 24, 1);
  insert into public.inventory(product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8001-000000000015', 40, 0);
  insert into public.product_price_tiers(product_id, min_qty, discount_percent) values ('de300000-0000-4000-8001-000000000015', 5, 5);
  insert into public.products(id, shop_id, category_id, name, slug, description, price, compare_at_price, status, is_expirable,
                              group_price, group_target, group_duration_hours, min_order_qty)
  values ('de300000-0000-4000-8001-000000000016', 'de300000-0000-4000-8000-000000000103', 'ea6f9e6e-7e43-41c2-a36c-fdfe8e786149', 'Chargeur rapide USB-C 25 W', 'chargeur-rapide-usb-c-25-w-demo', 'Chargeur secteur + câble USB-C.', 5000, 6500, 'ACTIVE', false,
          null, 4, 24, 1);
  insert into public.inventory(product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8001-000000000016', 70, 0);
  insert into public.product_price_tiers(product_id, min_qty, discount_percent) values ('de300000-0000-4000-8001-000000000016', 10, 8);
  insert into public.products(id, shop_id, category_id, name, slug, description, price, compare_at_price, status, is_expirable,
                              group_price, group_target, group_duration_hours, min_order_qty)
  values ('de300000-0000-4000-8001-000000000017', 'de300000-0000-4000-8000-000000000103', '1ef2764c-15b5-4c6e-8e9a-df385e061074', 'Écouteurs sans fil', 'ecouteurs-sans-fil-demo', 'Écouteurs Bluetooth avec boîtier de charge.', 12000, 15000, 'ACTIVE', false,
          9900, 4, 24, 1);
  insert into public.inventory(product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8001-000000000017', 30, 0);
  insert into public.products(id, shop_id, category_id, name, slug, description, price, compare_at_price, status, is_expirable,
                              group_price, group_target, group_duration_hours, min_order_qty)
  values ('de300000-0000-4000-8001-000000000018', 'de300000-0000-4000-8000-000000000103', '31bc84dc-9217-4b29-a305-f6a24ef7aa79', 'Ventilateur sur pied 18"', 'ventilateur-sur-pied-18-demo', 'Ventilateur 3 vitesses, oscillant.', 22000, null, 'ACTIVE', false,
          null, 4, 24, 1);
  insert into public.inventory(product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8001-000000000018', 20, 0);
  insert into public.products(id, shop_id, category_id, name, slug, description, price, compare_at_price, status, is_expirable,
                              group_price, group_target, group_duration_hours, min_order_qty)
  values ('de300000-0000-4000-8001-000000000019', 'de300000-0000-4000-8000-000000000103', '9eb5e532-8610-44f9-8b45-0513f6b76d8b', 'Mixeur 1,5 L', 'mixeur-1-5-l-demo', 'Mixeur 2 vitesses avec bol en verre.', 17500, 19900, 'ACTIVE', false,
          null, 4, 24, 1);
  insert into public.inventory(product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8001-000000000019', 18, 0);
  insert into public.products(id, shop_id, category_id, name, slug, description, price, compare_at_price, status, is_expirable,
                              group_price, group_target, group_duration_hours, min_order_qty)
  values ('de300000-0000-4000-8001-000000000020', 'de300000-0000-4000-8000-000000000103', '39ee669f-3943-46f0-89c9-752644cd8a1a', 'Kit solaire 100 W', 'kit-solaire-100-w-demo', 'Panneau 100 W, batterie, 4 ampoules, port USB.', 65000, 75000, 'ACTIVE', false,
          59000, 3, 24, 1);
  insert into public.inventory(product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8001-000000000020', 10, 0);
  insert into public.products(id, shop_id, category_id, name, slug, description, price, compare_at_price, status, is_expirable,
                              group_price, group_target, group_duration_hours, min_order_qty)
  values ('de300000-0000-4000-8001-000000000021', 'de300000-0000-4000-8000-000000000103', '948b2619-5132-4e4b-b015-0205f09d4ccf', 'Lampe solaire rechargeable', 'lampe-solaire-rechargeable-demo', 'Lampe LED solaire avec port de charge téléphone.', 6000, null, 'ACTIVE', false,
          null, 4, 24, 1);
  insert into public.inventory(product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8001-000000000021', 60, 0);
  insert into public.product_price_tiers(product_id, min_qty, discount_percent) values ('de300000-0000-4000-8001-000000000021', 5, 5);
  insert into public.product_price_tiers(product_id, min_qty, discount_percent) values ('de300000-0000-4000-8001-000000000021', 20, 10);
  insert into public.products(id, shop_id, category_id, name, slug, description, price, compare_at_price, status, is_expirable,
                              group_price, group_target, group_duration_hours, min_order_qty)
  values ('de300000-0000-4000-8001-000000000022', 'de300000-0000-4000-8000-000000000103', '488c5536-96d0-4827-bb1a-e77e69d9d47b', 'Rallonge multiprise 5 prises', 'rallonge-multiprise-5-prises-demo', 'Multiprise avec interrupteur et protection.', 4000, null, 'ACTIVE', false,
          null, 4, 24, 1);
  insert into public.inventory(product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8001-000000000022', 50, 0);
  insert into public.products(id, shop_id, category_id, name, slug, description, price, compare_at_price, status, is_expirable,
                              group_price, group_target, group_duration_hours, min_order_qty)
  values ('de300000-0000-4000-8001-000000000023', 'de300000-0000-4000-8000-000000000102', '49fc6f27-a415-4ad2-b1d8-2290350d1b5f', 'Marmite en aluminium 10 L', 'marmite-en-aluminium-10-l-demo', 'Marmite en aluminium artisanale, 10 litres.', 9000, null, 'ACTIVE', false,
          null, 4, 24, 1);
  insert into public.inventory(product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8001-000000000023', 25, 0);
  insert into public.products(id, shop_id, category_id, name, slug, description, price, compare_at_price, status, is_expirable,
                              group_price, group_target, group_duration_hours, min_order_qty)
  values ('de300000-0000-4000-8001-000000000024', 'de300000-0000-4000-8000-000000000101', '58837f57-c652-4004-be8c-af9635ef29b9', 'Concentré de tomate (carton de 50)', 'concentre-de-tomate-carton-de-50-demo', 'Boîtes de 70 g, carton de 50.', 14000, 15500, 'ACTIVE', false,
          null, 4, 24, 1);
  insert into public.inventory(product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8001-000000000024', 30, 0);
  insert into public.product_price_tiers(product_id, min_qty, discount_percent) values ('de300000-0000-4000-8001-000000000024', 3, 5);
end
$seed$;
