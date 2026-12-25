-- BASE LOCALE DE CAPTURES UNIQUEMENT (jamais la base en ligne).
-- Trois boutiques fictives : un fast-food, une pizzeria et une boucherie,
-- avec des photos d'exemple, quelques promotions et quelques ventes.
do $$
declare
  v_base text := 'https://raw.githubusercontent.com/snria34-art/marketplace-multiservices-burkina/refs/heads/claude/presentoir-captures/tools/presentoir/images/';
  v_seller uuid := 'de300000-0000-4000-8000-000000000002';
  v_type uuid;
  c_food uuid; c_drink uuid; c_meat uuid; c_poultry uuid;
  s record; d record;
  v_rp uuid; v_menu uuid; v_prod uuid;
begin
  if not exists (select 1 from public.sellers where id = v_seller) then
    raise exception 'vendeur démo absent : lancer demo_catalog.sql avant';
  end if;

  -- Catégories : les vraies pour la viande, une famille de démo pour les plats.
  select id into v_type from public.category_types where slug = 'epicerie-et-alimentation';
  if v_type is null then
    insert into public.category_types(name, slug, is_active, sort_order)
    values ('Épicerie et alimentation', 'epicerie-et-alimentation', true, 1) returning id into v_type;
  end if;
  insert into public.categories(category_type_id, name, slug, is_active, sort_order) values
    (v_type, 'Viandes et poissons', 'epicerie-et-alimentation--viandes-et-poissons', true, 50),
    (v_type, 'Plats préparés (démo)', 'presentoir-demo--plats', true, 98),
    (v_type, 'Boissons (démo)', 'presentoir-demo--boissons', true, 99)
  on conflict (slug) do update set is_active = true;
  select id into v_type from public.category_types where slug = 'agriculture-elevage-et-peche';
  if v_type is null then
    insert into public.category_types(name, slug, is_active, sort_order)
    values ('Agriculture, élevage et pêche', 'agriculture-elevage-et-peche', true, 2) returning id into v_type;
  end if;
  insert into public.categories(category_type_id, name, slug, is_active, sort_order) values
    (v_type, 'Volaille (poulets, pintades)', 'agriculture-elevage-et-peche--volaille', true, 82)
  on conflict (slug) do update set is_active = true;
  select id into c_food from public.categories where slug = 'presentoir-demo--plats';
  select id into c_drink from public.categories where slug = 'presentoir-demo--boissons';
  select id into c_meat from public.categories where slug = 'epicerie-et-alimentation--viandes-et-poissons';
  select id into c_poultry from public.categories where slug = 'agriculture-elevage-et-peche--volaille';

  for s in select * from (values
    ('dd100000-0000-4000-8000-000000000001'::uuid, 'Snack Démo Ouaga', 'Burgers, poulet croustillant et frites maison.', 'logo-fast', 'FAST_FOOD'),
    ('dd100000-0000-4000-8000-000000000002'::uuid, 'Pizzeria Démo Ouaga', 'Pizzas cuites au four, à emporter ou livrées.', 'logo-pizza', 'PIZZERIA'),
    ('dd100000-0000-4000-8000-000000000003'::uuid, 'Boucherie Démo du Marché', 'Viande fraîche découpée chaque matin, vendue au poids.', 'logo-boucherie', null)
  ) as t(id, name, descr, logo, rtype)
  loop
    insert into public.shops(id, seller_id, name, normalized_name, description, address, logo_url,
                             status, verification_status, handling_hours)
    values (s.id, v_seller, s.name, lower(s.name), s.descr, 'Ouagadougou (adresse fictive)',
            v_base || s.logo || '.jpg', 'ACTIVE', 'VERIFIED', 1)
    on conflict (id) do nothing;
    if s.rtype is not null then
      insert into public.restaurant_profiles(shop_id, cuisine_types, preparation_time_min, delivery_available,
                                             restaurant_type, opens_at, closes_at)
      values (s.id, array['Restauration rapide'], case when s.rtype = 'PIZZERIA' then 30 else 15 end, true,
              s.rtype, '10:00', '23:30')
      returning id into v_rp;
    end if;
  end loop;

  for d in select * from (values
    -- boutique, code, nom, description, prix, prix barré, poids g, catégorie, menu, ventes, note, avis
    (1,'f01','Menu poulet croustillant','6 morceaux de poulet, frites et une boisson.',4500,5500,900,'food','Menus',48,4.8,21),
    (1,'f02','Seau de poulet 10 morceaux','Le seau à partager, avec deux sauces.',8500,null,1500,'food','Seaux',31,4.7,12),
    (1,'f03','Burger maison','Steak de bœuf, salade, tomate, oignons.',2500,null,350,'food','Burgers',57,4.6,18),
    (1,'f04','Double burger fromage','Deux steaks, double fromage, sauce maison.',3500,4000,450,'food','Burgers',22,4.5,7),
    (1,'f05','Frites maison','Grande portion de frites fraîches.',1000,null,250,'food','Accompagnements',40,null,0),
    (1,'f06','Jus de bissap glacé','Bissap maison, 50 cl.',700,null,550,'drink','Boissons',35,4.9,9),
    (2,'p01','Pizza reine','Sauce tomate, mozzarella, jambon, champignons.',5000,null,900,'food','Pizzas',44,4.7,16),
    (2,'p02','Pizza trois fromages','Mozzarella, chèvre et bleu.',5500,6500,900,'food','Pizzas',27,4.8,11),
    (2,'p03','Pizza poulet barbecue','Poulet, oignons, sauce barbecue.',6000,null,950,'food','Pizzas',19,4.6,6),
    (2,'p04','Pain à l’ail','6 morceaux de pain à l’ail et au beurre.',1500,null,300,'food','Accompagnements',15,null,0),
    (2,'p05','Ailes de poulet épicées','8 ailes marinées, sauce piquante.',3000,3500,500,'food','Accompagnements',12,4.4,4),
    (2,'p06','Soda 33 cl','Canette bien fraîche.',500,null,350,'drink','Boissons',30,null,0),
    (3,'b01','Faux-filet de bœuf','Pièce tendre, idéale pour griller ou poêler.',3500,null,500,'meat',null,26,4.8,10),
    (3,'b02','Viande hachée de bœuf','Hachée le jour même.',2500,null,500,'meat',null,38,4.7,14),
    (3,'b03','Côtelettes de mouton','Côtelettes pour la grillade.',6000,6800,1000,'meat',null,17,4.6,5),
    (3,'b04','Brochettes de bœuf','Lot de brochettes prêtes à griller.',3000,null,500,'meat',null,21,4.5,6),
    (3,'b05','Poulet bicyclette entier','Poulet local, vidé et nettoyé.',4500,null,1200,'poultry',null,29,4.9,13),
    (3,'b06','Foie de bœuf','Foie frais du jour.',2000,null,500,'meat',null,8,null,0)
  ) as t(shop, code, name, descr, price, old, grams, cat, menu, sold, rating, reviews)
  loop
    insert into public.products(shop_id, category_id, name, slug, description, price, compare_at_price,
                                status, weight_grams, created_at)
    values (('dd100000-0000-4000-8000-00000000000' || d.shop)::uuid,
            case d.cat when 'food' then c_food when 'drink' then c_drink when 'meat' then c_meat else c_poultry end,
            d.name, 'presentoir-' || d.code, d.descr, d.price, d.old, 'ACTIVE', d.grams,
            now() - interval '40 days')
    returning id into v_prod;
    insert into public.inventory(product_id, quantity) values (v_prod, 300);
    insert into public.product_images(product_id, storage_path, sort_order, alt_text, image_role)
    values (v_prod, v_base || d.code || '.jpg', 0, 'Photo d''exemple · ' || d.name, 'PRODUCT');
    insert into public.shop_categories(shop_id, category_id)
    select shop_id, category_id from public.products where id = v_prod
    on conflict do nothing;
    insert into public.product_sales_stats(product_id, sold_total, sold_7d, reviews_count, rating_avg)
    values (v_prod, d.sold, d.sold / 4, d.reviews, d.rating)
    on conflict (product_id) do update set sold_total = excluded.sold_total,
      reviews_count = excluded.reviews_count, rating_avg = excluded.rating_avg;

    if d.menu is not null then
      select rp.id into v_rp from public.restaurant_profiles rp
      where rp.shop_id = ('dd100000-0000-4000-8000-00000000000' || d.shop)::uuid;
      select m.id into v_menu from public.restaurant_menus m where m.restaurant_id = v_rp and m.name = d.menu;
      if v_menu is null then
        insert into public.restaurant_menus(restaurant_id, name, description, active, sort_order)
        values (v_rp, d.menu, null, true,
                (select count(*) from public.restaurant_menus where restaurant_id = v_rp))
        returning id into v_menu;
      end if;
      insert into public.restaurant_menu_items(menu_id, product_id, name, description, price, active, sort_order)
      values (v_menu, v_prod, d.name, d.descr, d.price, true, 0);
    end if;
  end loop;
end $$;
