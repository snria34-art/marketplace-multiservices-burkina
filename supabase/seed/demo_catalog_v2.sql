-- Lot 2 de données de démonstration (demandé le 2026-12-14) : 12 produits fictifs
-- ajoutés aux boutiques de démonstration existantes (101, 102, 103). Aucun compte
-- n'est créé. Couvre : variantes avec prix et stock, paliers de prix de gros,
-- quantité minimale de commande, achat groupé, produit périssable, stock faible
-- et rupture. Pas de photos (les visuels s'affichent par défaut).
-- Identifiants préfixés de0000… : purge avec supabase/seed/demo_catalog_v2_remove.sql
do $seed$
begin
  if exists (select 1 from public.products where id = 'de300000-0000-4000-8002-000000000001') then
    raise notice 'Lot 2 de démonstration déjà présent';
    return;
  end if;

  -- 1. Bogolan (boutique Mode & Artisanat) : variantes, stock nul et faible, paliers
  insert into public.products(id, shop_id, category_id, name, slug, description, price, compare_at_price, status, is_expirable, min_order_qty)
  values ('de300000-0000-4000-8002-000000000001', 'de300000-0000-4000-8000-000000000102', 'b78283ab-ea18-4dfc-a45e-aeb4fd5ce96c',
          'Bogolan en coton 1,5 m', 'bogolan-coton-1-5-m-demo-v2',
          'Tissu bogolan teint à la boue, coton, 1,5 m. Produit fictif de démonstration.', 9500, 11000, 'ACTIVE', false, 1);
  insert into public.product_variants(id, product_id, name, price, sort_order, active) values ('de300000-0000-4000-8003-000000000001', 'de300000-0000-4000-8002-000000000001', 'Ocre', 9500, 0, true);
  insert into public.product_variant_inventory(variant_id, product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8003-000000000001', 'de300000-0000-4000-8002-000000000001', 14, 0);
  insert into public.product_variants(id, product_id, name, price, sort_order, active) values ('de300000-0000-4000-8003-000000000002', 'de300000-0000-4000-8002-000000000001', 'Noir et blanc', 9500, 1, true);
  insert into public.product_variant_inventory(variant_id, product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8003-000000000002', 'de300000-0000-4000-8002-000000000001', 0, 0);
  insert into public.product_variants(id, product_id, name, price, sort_order, active) values ('de300000-0000-4000-8003-000000000003', 'de300000-0000-4000-8002-000000000001', 'Brun', 10000, 2, true);
  insert into public.product_variant_inventory(variant_id, product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8003-000000000003', 'de300000-0000-4000-8002-000000000001', 3, 0);
  insert into public.product_price_tiers(product_id, min_qty, discount_percent) values ('de300000-0000-4000-8002-000000000001', 3, 4);
  insert into public.product_price_tiers(product_id, min_qty, discount_percent) values ('de300000-0000-4000-8002-000000000001', 6, 7);

  -- 2. Boubou brodé homme (Mode & Artisanat) : tailles en attributs, achat groupé
  insert into public.products(id, shop_id, category_id, name, slug, description, price, compare_at_price, status, is_expirable,
                              group_price, min_order_qty)
  values ('de300000-0000-4000-8002-000000000002', 'de300000-0000-4000-8000-000000000102', '35a4d09f-be13-4caa-be4c-948e7a3d81d9',
          'Boubou brodé homme', 'boubou-brode-homme-demo-v2',
          'Boubou en coton brodé, col rond. Produit fictif de démonstration.', 22500, 26000, 'ACTIVE', false,
          21000, 1);
  insert into public.product_variants(id, product_id, name, price, attributes, sort_order, active) values ('de300000-0000-4000-8003-000000000004', 'de300000-0000-4000-8002-000000000002', 'Taille M', 22500, '{"taille": "M"}', 0, true);
  insert into public.product_variant_inventory(variant_id, product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8003-000000000004', 'de300000-0000-4000-8002-000000000002', 4, 0);
  insert into public.product_variants(id, product_id, name, price, attributes, sort_order, active) values ('de300000-0000-4000-8003-000000000005', 'de300000-0000-4000-8002-000000000002', 'Taille L', 22500, '{"taille": "L"}', 1, true);
  insert into public.product_variant_inventory(variant_id, product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8003-000000000005', 'de300000-0000-4000-8002-000000000002', 6, 0);
  insert into public.product_variants(id, product_id, name, price, attributes, sort_order, active) values ('de300000-0000-4000-8003-000000000006', 'de300000-0000-4000-8002-000000000002', 'Taille XL', 24000, '{"taille": "XL"}', 2, true);
  insert into public.product_variant_inventory(variant_id, product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8003-000000000006', 'de300000-0000-4000-8002-000000000002', 2, 0);

  -- 3. Panier tressé (Mode & Artisanat) : sans variante, paliers de prix
  insert into public.products(id, shop_id, category_id, name, slug, description, price, compare_at_price, status, is_expirable, min_order_qty)
  values ('de300000-0000-4000-8002-000000000003', 'de300000-0000-4000-8000-000000000102', 'c519e2e7-9668-49a3-ba13-933c5fbf7158',
          'Panier tressé en paille', 'panier-tresse-en-paille-demo-v2',
          'Panier rond tressé à la main en paille naturelle. Produit fictif de démonstration.', 4500, null, 'ACTIVE', false, 1);
  insert into public.inventory(product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8002-000000000003', 25, 0);
  insert into public.product_price_tiers(product_id, min_qty, discount_percent) values ('de300000-0000-4000-8002-000000000003', 5, 5);
  insert into public.product_price_tiers(product_id, min_qty, discount_percent) values ('de300000-0000-4000-8002-000000000003', 10, 10);

  -- 4. Bracelets en perles (Mode & Artisanat) : quantité minimale de 3
  insert into public.products(id, shop_id, category_id, name, slug, description, price, compare_at_price, status, is_expirable, min_order_qty)
  values ('de300000-0000-4000-8002-000000000004', 'de300000-0000-4000-8000-000000000102', '1894f578-4319-4db0-bb67-01e0a3bb50e6',
          'Bracelets en perles (lot de 3)', 'bracelets-en-perles-lot-de-3-demo-v2',
          'Trois bracelets en perles de verre, couleurs assorties. Produit fictif de démonstration.', 2000, null, 'ACTIVE', false, 3);
  insert into public.inventory(product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8002-000000000004', 40, 0);

  -- 5. Ceinture en cuir (Mode & Artisanat) : trois tailles, une en rupture, palier
  insert into public.products(id, shop_id, category_id, name, slug, description, price, compare_at_price, status, is_expirable, min_order_qty)
  values ('de300000-0000-4000-8002-000000000005', 'de300000-0000-4000-8000-000000000102', '8ce3b4a9-a22f-46bf-8cf2-873ebcf2a218',
          'Ceinture en cuir tressé', 'ceinture-en-cuir-tresse-demo-v2',
          'Ceinture en cuir tressé à boucle métal. Produit fictif de démonstration.', 6000, null, 'ACTIVE', false, 1);
  insert into public.product_variants(id, product_id, name, price, sort_order, active) values ('de300000-0000-4000-8003-000000000007', 'de300000-0000-4000-8002-000000000005', 'Tour 85 cm', 6000, 0, true);
  insert into public.product_variant_inventory(variant_id, product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8003-000000000007', 'de300000-0000-4000-8002-000000000005', 8, 0);
  insert into public.product_variants(id, product_id, name, price, sort_order, active) values ('de300000-0000-4000-8003-000000000008', 'de300000-0000-4000-8002-000000000005', 'Tour 95 cm', 6000, 1, true);
  insert into public.product_variant_inventory(variant_id, product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8003-000000000008', 'de300000-0000-4000-8002-000000000005', 5, 0);
  insert into public.product_variants(id, product_id, name, price, sort_order, active) values ('de300000-0000-4000-8003-000000000009', 'de300000-0000-4000-8002-000000000005', 'Tour 105 cm', 6500, 2, true);
  insert into public.product_variant_inventory(variant_id, product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8003-000000000009', 'de300000-0000-4000-8002-000000000005', 0, 0);
  insert into public.product_price_tiers(product_id, min_qty, discount_percent) values ('de300000-0000-4000-8002-000000000005', 3, 5);

  -- 6. Café moulu (Épicerie) : trois variantes, paliers de prix de gros
  insert into public.products(id, shop_id, category_id, name, slug, description, price, compare_at_price, status, is_expirable, min_order_qty)
  values ('de300000-0000-4000-8002-000000000006', 'de300000-0000-4000-8000-000000000101', '6bb6b7f4-92cc-4d19-b9bd-105b99172ca1',
          'Café moulu 500 g', 'cafe-moule-500-g-demo-v2',
          'Café moulu en paquet, arabica ou robusta. Produit fictif de démonstration.', 2500, null, 'ACTIVE', false, 1);
  insert into public.product_variants(id, product_id, name, price, sort_order, active) values ('de300000-0000-4000-8003-000000000010', 'de300000-0000-4000-8002-000000000006', 'Arabica 250 g', 2500, 0, true);
  insert into public.product_variant_inventory(variant_id, product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8003-000000000010', 'de300000-0000-4000-8002-000000000006', 60, 0);
  insert into public.product_variants(id, product_id, name, price, sort_order, active) values ('de300000-0000-4000-8003-000000000011', 'de300000-0000-4000-8002-000000000006', 'Arabica 500 g', 4500, 1, true);
  insert into public.product_variant_inventory(variant_id, product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8003-000000000011', 'de300000-0000-4000-8002-000000000006', 35, 0);
  insert into public.product_variants(id, product_id, name, price, sort_order, active) values ('de300000-0000-4000-8003-000000000012', 'de300000-0000-4000-8002-000000000006', 'Robusta 500 g', 3800, 2, true);
  insert into public.product_variant_inventory(variant_id, product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8003-000000000012', 'de300000-0000-4000-8002-000000000006', 20, 0);
  insert into public.product_price_tiers(product_id, min_qty, discount_percent) values ('de300000-0000-4000-8002-000000000006', 6, 4);
  insert into public.product_price_tiers(product_id, min_qty, discount_percent) values ('de300000-0000-4000-8002-000000000006', 12, 8);

  -- 7. Thé vert en vrac (Épicerie) : produit périssable, date limite dans le futur
  insert into public.products(id, shop_id, category_id, name, slug, description, price, compare_at_price, status, is_expirable,
                              expiry_date, min_order_qty)
  values ('de300000-0000-4000-8002-000000000007', 'de300000-0000-4000-8000-000000000101', '6bb6b7f4-92cc-4d19-b9bd-105b99172ca1',
          'Thé vert en vrac 250 g', 'the-vert-en-vrac-250-g-demo-v2',
          'Thé vert en vrac, sachet de 250 g. Produit fictif de démonstration.', 2000, null, 'ACTIVE', true,
          '2027-06-30', 1);
  insert into public.inventory(product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8002-000000000007', 30, 0);
  insert into public.product_price_tiers(product_id, min_qty, discount_percent) values ('de300000-0000-4000-8002-000000000007', 10, 5);

  -- 8. Biscuits sablés (Épicerie) : achat groupé et quantité minimale de 2
  insert into public.products(id, shop_id, category_id, name, slug, description, price, compare_at_price, status, is_expirable,
                              group_price, min_order_qty)
  values ('de300000-0000-4000-8002-000000000008', 'de300000-0000-4000-8000-000000000101', '13925a9a-32ef-4ce4-99d8-f9a3ba881ee4',
          'Biscuits sablés (carton de 24)', 'biscuits-sables-carton-24-demo-v2',
          'Carton de 24 paquets de biscuits sablés. Produit fictif de démonstration.', 7500, null, 'ACTIVE', false,
          6900, 2);
  insert into public.inventory(product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8002-000000000008', 12, 0);

  -- 9. Arachides grillées (Épicerie) : deux variantes, dont une à stock faible, palier
  insert into public.products(id, shop_id, category_id, name, slug, description, price, compare_at_price, status, is_expirable, min_order_qty)
  values ('de300000-0000-4000-8002-000000000009', 'de300000-0000-4000-8000-000000000101', '01f46238-f81d-41f5-a822-eaf5d418b654',
          'Arachides grillées 1 kg', 'arachides-grillees-1-kg-demo-v2',
          'Arachides grillées en sachet de 1 kg. Produit fictif de démonstration.', 3500, null, 'ACTIVE', false, 1);
  insert into public.product_variants(id, product_id, name, price, sort_order, active) values ('de300000-0000-4000-8003-000000000013', 'de300000-0000-4000-8002-000000000009', 'Nature', 3500, 0, true);
  insert into public.product_variant_inventory(variant_id, product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8003-000000000013', 'de300000-0000-4000-8002-000000000009', 22, 0);
  insert into public.product_variants(id, product_id, name, price, sort_order, active) values ('de300000-0000-4000-8003-000000000014', 'de300000-0000-4000-8002-000000000009', 'Salées', 3800, 1, true);
  insert into public.product_variant_inventory(variant_id, product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8003-000000000014', 'de300000-0000-4000-8002-000000000009', 4, 0);
  insert into public.product_price_tiers(product_id, min_qty, discount_percent) values ('de300000-0000-4000-8002-000000000009', 5, 3);

  -- 10. Power bank (Électro) : couleurs en variantes, rupture sur le blanc, paliers
  insert into public.products(id, shop_id, category_id, name, slug, description, price, compare_at_price, status, is_expirable, min_order_qty)
  values ('de300000-0000-4000-8002-000000000010', 'de300000-0000-4000-8000-000000000103', 'ea6f9e6e-7e43-41c2-a36c-fdfe8e786149',
          'Power bank 10 000 mAh', 'power-bank-10000-mah-demo-v2',
          'Batterie externe 10 000 mAh, deux ports USB. Produit fictif de démonstration.', 12500, 14000, 'ACTIVE', false, 1);
  insert into public.product_variants(id, product_id, name, price, sort_order, active) values ('de300000-0000-4000-8003-000000000015', 'de300000-0000-4000-8002-000000000010', 'Noir', 12500, 0, true);
  insert into public.product_variant_inventory(variant_id, product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8003-000000000015', 'de300000-0000-4000-8002-000000000010', 18, 0);
  insert into public.product_variants(id, product_id, name, price, sort_order, active) values ('de300000-0000-4000-8003-000000000016', 'de300000-0000-4000-8002-000000000010', 'Blanc', 12500, 1, true);
  insert into public.product_variant_inventory(variant_id, product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8003-000000000016', 'de300000-0000-4000-8002-000000000010', 0, 0);
  insert into public.product_price_tiers(product_id, min_qty, discount_percent) values ('de300000-0000-4000-8002-000000000010', 5, 5);
  insert into public.product_price_tiers(product_id, min_qty, discount_percent) values ('de300000-0000-4000-8002-000000000010', 10, 9);

  -- 11. Câble USB-C (Électro) : stock faible (4 unités, seuil à 5)
  insert into public.products(id, shop_id, category_id, name, slug, description, price, compare_at_price, status, is_expirable, min_order_qty)
  values ('de300000-0000-4000-8002-000000000011', 'de300000-0000-4000-8000-000000000103', 'ea6f9e6e-7e43-41c2-a36c-fdfe8e786149',
          'Câble USB-C 1 m (lot de 5)', 'cable-usb-c-1-m-lot-de-5-demo-v2',
          'Lot de cinq câbles USB-C de 1 mètre. Produit fictif de démonstration.', 3000, null, 'ACTIVE', false, 1);
  insert into public.inventory(product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8002-000000000011', 4, 0);

  -- 12. Écouteurs filaires (Électro) : achat groupé
  insert into public.products(id, shop_id, category_id, name, slug, description, price, compare_at_price, status, is_expirable,
                              group_price, min_order_qty)
  values ('de300000-0000-4000-8002-000000000012', 'de300000-0000-4000-8000-000000000103', '1ef2764c-15b5-4c6e-8e9a-df385e061074',
          'Écouteurs filaires avec micro', 'ecouteurs-filaires-micro-demo-v2',
          'Écouteurs filaires avec micro intégré, prise jack 3,5 mm. Produit fictif de démonstration.', 2500, null, 'ACTIVE', false,
          2100, 1);
  insert into public.inventory(product_id, quantity, reserved_quantity) values ('de300000-0000-4000-8002-000000000012', 15, 0);
end
$seed$;
