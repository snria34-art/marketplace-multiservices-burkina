-- Robes de démonstration (demandées par la propriétaire le 2026-12-23) :
-- la catégorie Femme > Robes était vide. 4 robes dans la boutique
-- « Mode & Artisanat Démo », avec tailles, stock et photo d'exemple.
-- Ne fait rien si la boutique de démo a été retirée ou si les robes existent.
-- Suppression : supabase/seed/demo_catalog_remove.sql (mêmes identifiants).
do $robes$
declare
  v_shop uuid := 'de300000-0000-4000-8000-000000000102';
  v_cat uuid;
  v_base text := 'https://raw.githubusercontent.com/snria34-art/marketplace-multiservices-burkina/refs/heads/main/assets/demo/products/';
  v_variant uuid;
  d record;
  t record;
begin
  if not exists (select 1 from public.shops where id = v_shop) then
    raise notice 'Boutique de démo absente : rien à faire'; return;
  end if;
  select id into v_cat from public.categories where slug = 'mode-femme--robes';
  if v_cat is null then
    raise notice 'Catégorie Robes absente : rien à faire'; return;
  end if;
  for d in
    select * from (values
      ('de300000-0000-4000-8001-000000000025'::uuid, 'Robe longue en Faso Dan Fani', 'robe-longue-faso-dan-fani-demo',
       'Robe longue cousue dans un Faso Dan Fani tissé à la main au Burkina.', 25000, 30000, null::int, '25'),
      ('de300000-0000-4000-8001-000000000026'::uuid, 'Robe évasée en wax', 'robe-evasee-en-wax-demo',
       'Robe évasée en pagne wax, longueur genou, motifs variés.', 15000, 17500, 13000, '26'),
      ('de300000-0000-4000-8001-000000000027'::uuid, 'Robe de soirée en bazin brodé', 'robe-de-soiree-bazin-brode-demo',
       'Robe de cérémonie en bazin riche, broderies faites main.', 35000, 42000, null, '27'),
      ('de300000-0000-4000-8001-000000000028'::uuid, 'Robe d''été en coton', 'robe-d-ete-en-coton-demo',
       'Robe légère en coton, idéale pour la saison chaude.', 9000, null, 7900, '28')
    ) as v(id, name, slug, description, price, compare_at, group_price, code)
  loop
    continue when exists (select 1 from public.products where id = d.id);
    insert into public.products(id, shop_id, category_id, name, slug, description, price, compare_at_price, status, is_expirable,
                                group_price, group_target, group_duration_hours, min_order_qty)
    values (d.id, v_shop, v_cat, d.name, d.slug, d.description, d.price, d.compare_at, 'ACTIVE', false,
            d.group_price, 3, 24, 1);
    for t in select * from (values ('Taille S', 0, 6), ('Taille M', 1, 10), ('Taille L', 2, 10), ('Taille XL', 3, 6)) as s(name, ord, qty)
    loop
      insert into public.product_variants(product_id, name, price, sort_order, active)
      values (d.id, t.name, d.price, t.ord, true) returning id into v_variant;
      insert into public.product_variant_inventory(variant_id, product_id, quantity, reserved_quantity)
      values (v_variant, d.id, t.qty, 0);
    end loop;
    insert into public.product_images(product_id, storage_path, sort_order, alt_text, image_role)
    values (d.id, v_base || 'p' || d.code || '.jpg', 0, 'Photo d''exemple · ' || d.name, 'PRODUCT');
  end loop;
end
$robes$;
