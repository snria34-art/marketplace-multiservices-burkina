-- Contenu de démonstration pour présenter l'application aux fournisseurs :
-- photos d'exemple des 24 produits, 3 bannières d'accueil et un restaurant
-- de démonstration (4 plats avec ingrédients et suppléments).
-- Toutes les images portent la mention « Photo d'exemple » et sont
-- remplacées dès que le fournisseur ajoute ses vraies photos.

do $$
declare
  v_base text := 'https://raw.githubusercontent.com/snria34-art/marketplace-multiservices-burkina/refs/heads/claude/app-android-2026-12-03/assets/demo/';
  v_shop uuid := 'de300000-0000-4000-8000-000000000104';
  v_rp uuid;
  v_menu uuid;
  v_prod uuid;
  v_mi uuid;
  v_g uuid;
  d record;
begin
  -- ---------------------------------------------------- Photos des produits
  insert into public.product_images(product_id, storage_path, sort_order, alt_text, image_role)
  select p.id, v_base || 'products/p' || right(p.id::text, 2) || '.jpg', 0,
         'Photo d''exemple · ' || p.name, 'PRODUCT'
  from public.products p
  where p.id::text like 'de300000-0000-4000-8001-0000000000%'
    and not exists (select 1 from public.product_images i where i.product_id = p.id);

  -- ---------------------------------------------------- Bannières d'accueil
  if not exists (select 1 from public.home_banners) then
    insert into public.home_banners(title, subtitle, image_url, link_route, color, sort_order) values
      ('Marketplace Burkina', 'Achetez local, payez à la livraison', v_base || 'banners/b1.jpg', '/promotions', '#E5322D', 0),
      ('Produits du Faso', 'Riz de Bagré, karité, Faso Dan Fani…', v_base || 'banners/b2.jpg', '/top-ventes', '#1A9A3C', 1),
      ('Kits solaires', 'Énergie pour la maison et la boutique', v_base || 'banners/b3.jpg', '/recherche?q=solaire', '#F58C14', 2);
  end if;

  -- ---------------------------------------------------- Restaurant de démonstration
  -- Le restaurant a besoin du vendeur de démonstration, créé par le jeu de données de
  -- démonstration et non par les migrations : sur une base vide, cette partie est
  -- ignorée au lieu d'échouer. Sur la production, le restaurant existe déjà.
  if not exists (select 1 from public.shops where id = v_shop)
     and exists (select 1 from public.sellers where id = 'de300000-0000-4000-8000-000000000002') then
    insert into public.shops(id, seller_id, name, normalized_name, description, phone, address,
                             status, verification_status, handling_hours)
    values (v_shop, 'de300000-0000-4000-8000-000000000002', 'Maquis Démo Ouaga', 'maquis démo ouaga',
            'Restaurant de démonstration : plats du Burkina, ingrédients au choix.',
            null, 'Ouagadougou, Zogona', 'ACTIVE', 'VERIFIED', 1);
    insert into public.restaurant_profiles(shop_id, cuisine_types, preparation_time_min, delivery_available,
                                           restaurant_type, opens_at, closes_at)
    values (v_shop, array['Burkinabè', 'Grillades'], 25, true, 'TRADITIONAL', '00:00', '23:59')
    returning id into v_rp;
    insert into public.restaurant_menus(restaurant_id, name, description, active, sort_order)
    values (v_rp, 'La carte', 'Plats du jour et grillades', true, 0)
    returning id into v_menu;

    for d in
      select * from (values
        ('d01', 'Riz gras au poulet', 'Riz gras maison et cuisse de poulet.', 2500, true),
        ('d02', 'Poulet braisé', 'Poulet braisé au feu de bois.', 4000, false),
        ('d03', 'Tô sauce gombo', 'Tô de mil, sauce gombo et viande.', 1500, false),
        ('d04', 'Attiéké poisson braisé', 'Attiéké, poisson braisé, oignons.', 3000, false)
      ) as t(code, name, descr, price, dod)
    loop
      insert into public.products(shop_id, category_id, name, slug, description, price, status)
      values (v_shop, '8cd93473-ba22-4598-bc76-78d45192f751', d.name,
              'demo-' || d.code || '-' || substr(md5(d.name), 1, 6), d.descr, d.price, 'ACTIVE')
      returning id into v_prod;
      insert into public.inventory(product_id, quantity) values (v_prod, 500);
      insert into public.product_images(product_id, storage_path, sort_order, alt_text, image_role)
      values (v_prod, v_base || 'dishes/' || d.code || '.jpg', 0, 'Photo d''exemple · ' || d.name, 'PRODUCT');
      insert into public.restaurant_menu_items(menu_id, product_id, name, description, price, active, sort_order,
                                               is_dish_of_day, daily_limit)
      values (v_menu, v_prod, d.name, d.descr, d.price, true, 0, d.dod, case when d.dod then 30 end)
      returning id into v_mi;

      insert into public.restaurant_menu_item_option_groups(menu_item_id, name, selection_type, min_selections, max_selections, sort_order)
      values (v_mi, 'Accompagnement', 'SINGLE', 1, 1, 0) returning id into v_g;
      insert into public.restaurant_menu_item_options(option_group_id, name, price_delta, sort_order) values
        (v_g, 'Riz blanc', 0, 0), (v_g, 'Attiéké', 0, 1), (v_g, 'Frites', 300, 2), (v_g, 'Alloco', 300, 3);

      insert into public.restaurant_menu_item_option_groups(menu_item_id, name, selection_type, min_selections, max_selections, sort_order)
      values (v_mi, 'Suppléments', 'MULTIPLE', 0, 3, 1) returning id into v_g;
      insert into public.restaurant_menu_item_options(option_group_id, name, price_delta, sort_order) values
        (v_g, 'Œuf', 200, 0), (v_g, 'Salade', 200, 1), (v_g, 'Viande en plus', 500, 2);

      insert into public.restaurant_menu_item_option_groups(menu_item_id, name, selection_type, min_selections, max_selections, sort_order)
      values (v_mi, 'Piment', 'SINGLE', 1, 1, 2) returning id into v_g;
      insert into public.restaurant_menu_item_options(option_group_id, name, price_delta, sort_order) values
        (v_g, 'Sans piment', 0, 0), (v_g, 'Un peu', 0, 1), (v_g, 'Beaucoup', 0, 2);

      insert into public.restaurant_menu_item_option_groups(menu_item_id, name, selection_type, min_selections, max_selections, sort_order, component_type)
      values (v_mi, 'Boisson', 'SINGLE', 0, 1, 3, 'DRINK') returning id into v_g;
      insert into public.restaurant_menu_item_options(option_group_id, name, price_delta, sort_order) values
        (v_g, 'Bissap', 300, 0), (v_g, 'Gingembre', 300, 1), (v_g, 'Eau 50 cl', 200, 2);
    end loop;
  end if;
end;
$$;
