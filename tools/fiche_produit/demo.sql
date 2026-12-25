-- BASE LOCALE DE CAPTURES UNIQUEMENT (jamais la base en ligne).
-- Une parfumerie (tailles 35/70/100 ml, notes) et un glacier (tailles et
-- suppléments payants, ingrédients), fictifs, avec photos d'exemple.
do $$
declare
  v_base text := 'https://raw.githubusercontent.com/snria34-art/marketplace-multiservices-burkina/refs/heads/claude/fiche-produit-captures/tools/fiche_produit/images/';
  v_seller uuid := 'de300000-0000-4000-8000-000000000002';
  v_type uuid; c_perf uuid; c_food uuid;
  d record; v_prod uuid; v_var uuid; v_rp uuid; v_menu uuid; v_mi uuid; v_g uuid;
  i int;
begin
  select id into v_type from public.category_types order by sort_order limit 1;
  insert into public.categories(category_type_id, name, slug, is_active, sort_order) values
    (v_type, 'Parfums (démo)', 'fiche-demo--parfums', true, 97),
    (v_type, 'Glaces (démo)', 'fiche-demo--glaces', true, 96)
  on conflict (slug) do update set is_active = true;
  select id into c_perf from public.categories where slug = 'fiche-demo--parfums';
  select id into c_food from public.categories where slug = 'fiche-demo--glaces';

  insert into public.shops(id, seller_id, name, normalized_name, description, address, logo_url,
                           status, verification_status, handling_hours) values
    ('ee100000-0000-4000-8000-000000000001', v_seller, 'Parfumerie Démo Ouaga', 'parfumerie démo ouaga',
     'Parfums et brumes, en plusieurs contenances.', 'Ouagadougou (adresse fictive)', v_base || 'logo-parfum.jpg', 'ACTIVE', 'VERIFIED', 24),
    ('ee100000-0000-4000-8000-000000000002', v_seller, 'Glacier Démo Ouaga', 'glacier démo ouaga',
     'Glaces et sorbets maison.', 'Ouagadougou (adresse fictive)', v_base || 'logo-glace.jpg', 'ACTIVE', 'VERIFIED', 1)
  on conflict (id) do nothing;

  -- Parfumerie : tailles et notes
  for d in select * from (values
    ('r01','Eau de parfum Rose ambrée','Un parfum chaud et floral, qui tient toute la journée.',15000,'Rose, ambre, jasmin',18),
    ('r02','Eau de parfum Bois de cèdre','Un parfum boisé et élégant.',17000,'Cèdre, vétiver, musc',9),
    ('r03','Eau de toilette Agrumes','Frais et léger, pour tous les jours.',9000,'Citron, orange, menthe',25),
    ('r04','Brume parfumée Vanille','Une brume douce pour le corps.',6000,'Vanille, fleur de coton',7)
  ) as t(code, name, descr, price, notes, sold)
  loop
    insert into public.products(shop_id, category_id, name, slug, description, price, status, weight_grams, created_at)
    values ('ee100000-0000-4000-8000-000000000001', c_perf, d.name, 'fiche-' || d.code, d.descr, d.price, 'ACTIVE', 300, now() - interval '30 days')
    returning id into v_prod;
    insert into public.inventory(product_id, quantity) values (v_prod, 100);
    insert into public.product_images(product_id, storage_path, sort_order, alt_text, image_role)
    values (v_prod, v_base || d.code || '.jpg', 0, 'Photo d''exemple · ' || d.name, 'PRODUCT');
    insert into public.shop_categories(shop_id, category_id) values ('ee100000-0000-4000-8000-000000000001', c_perf) on conflict do nothing;
    insert into public.product_attributes(product_id, attribute_name, attribute_value, sort_order)
    values (v_prod, 'Notes', d.notes, 0), (v_prod, 'Famille', 'Parfum', 1);
    insert into public.product_sales_stats(product_id, sold_total, sold_7d) values (v_prod, d.sold, 2)
    on conflict (product_id) do nothing;
    for i in 1..3 loop
      insert into public.product_variants(product_id, name, price, active, sort_order)
      values (v_prod, (array['35 ml','70 ml','100 ml'])[i], round(d.price * (array[0.6,1,1.3])[i]), true, i)
      returning id into v_var;
      insert into public.product_variant_inventory(variant_id, product_id, quantity, reserved_quantity)
      values (v_var, v_prod, case when i = 3 and d.code = 'r02' then 0 else 20 end, 0);
    end loop;
  end loop;

  -- Glacier : plats avec tailles et suppléments
  insert into public.restaurant_profiles(shop_id, cuisine_types, preparation_time_min, delivery_available, restaurant_type, opens_at, closes_at)
  values ('ee100000-0000-4000-8000-000000000002', array['Glaces'], 10, true, 'CAFE', '00:00', '23:59')
  returning id into v_rp;
  insert into public.restaurant_menus(restaurant_id, name, active, sort_order) values (v_rp, 'Glaces', true, 0)
  returning id into v_menu;
  for d in select * from (values
    ('g01','Coupe fraise et crème','Crème glacée onctueuse aux fraises entières.',2500,'Lait, crème, sucre, fraises, vanille',30),
    ('g02','Cornet mangue','Sorbet mangue dans un cornet croustillant.',1500,'Mangue, sucre, citron',22),
    ('g03','Coupe chocolat','Glace au chocolat noir et éclats de noisette.',2500,'Lait, cacao, sucre, noisettes',14)
  ) as t(code, name, descr, price, ingr, sold)
  loop
    insert into public.products(shop_id, category_id, name, slug, description, price, status, weight_grams, created_at)
    values ('ee100000-0000-4000-8000-000000000002', c_food, d.name, 'fiche-' || d.code, d.descr, d.price, 'ACTIVE', 250, now() - interval '30 days')
    returning id into v_prod;
    insert into public.inventory(product_id, quantity) values (v_prod, 100);
    insert into public.product_images(product_id, storage_path, sort_order, alt_text, image_role)
    values (v_prod, v_base || d.code || '.jpg', 0, 'Photo d''exemple · ' || d.name, 'PRODUCT');
    insert into public.shop_categories(shop_id, category_id) values ('ee100000-0000-4000-8000-000000000002', c_food) on conflict do nothing;
    insert into public.product_attributes(product_id, attribute_name, attribute_value, sort_order)
    values (v_prod, 'Ingrédients', d.ingr, 0);
    insert into public.product_sales_stats(product_id, sold_total, sold_7d) values (v_prod, d.sold, 3)
    on conflict (product_id) do nothing;
    insert into public.restaurant_menu_items(menu_id, product_id, name, description, price, active, sort_order)
    values (v_menu, v_prod, d.name, d.descr, d.price, true, 0) returning id into v_mi;
    insert into public.restaurant_menu_item_option_groups(menu_item_id, name, selection_type, min_selections, max_selections, sort_order)
    values (v_mi, 'Taille', 'SINGLE', 1, 1, 0) returning id into v_g;
    insert into public.restaurant_menu_item_options(option_group_id, name, price_delta, sort_order) values
      (v_g, 'Petite', 0, 0), (v_g, 'Moyenne', 500, 1), (v_g, 'Grande', 1000, 2);
    insert into public.restaurant_menu_item_option_groups(menu_item_id, name, selection_type, min_selections, max_selections, sort_order)
    values (v_mi, 'Suppléments', 'MULTIPLE', 0, 3, 1) returning id into v_g;
    insert into public.restaurant_menu_item_options(option_group_id, name, price_delta, sort_order) values
      (v_g, 'Pépites de chocolat', 300, 0), (v_g, 'Coulis de fraise', 300, 1), (v_g, 'Biscuit', 200, 2);
  end loop;
end $$;
