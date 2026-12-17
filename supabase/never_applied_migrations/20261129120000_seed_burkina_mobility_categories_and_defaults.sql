-- Seed Burkina Faso mobility/service categories and safe platform defaults.
-- Existing category/configuration rows are never overwritten.
-- No payment configuration, production data, or external credentials are changed.
begin;

insert into public.service_categories (name, slug, active, sort_order)
values
  ('Taxi', 'taxi', true, 110),
  ('Moto-taxi', 'moto-taxi', true, 120),
  ('VTC et chauffeur privé', 'vtc-chauffeur', true, 130),
  ('Location de véhicules', 'location-vehicule', true, 140),
  ('Compagnies de transport', 'compagnie-transport', true, 150),
  ('Transport interurbain et bus', 'transport-bus', true, 160),
  ('Fret et logistique', 'fret-logistique', true, 170),
  ('Coursier et livraison', 'coursier-livraison', true, 180),
  ('Mécanicien automobile', 'mecanicien-auto', true, 190),
  ('Mécanicien moto', 'mecanicien-moto', true, 200),
  ('Garage et réparation', 'garage-reparation', true, 210),
  ('Dépannage routier', 'depannage-routier', true, 220)
on conflict (slug) do nothing;

-- Seed the commerce taxonomy used by the marketplace home screen.
-- These are navigation categories only; no demo products or shops are created.
insert into public.category_types (name, slug, is_active, sort_order)
values
  ('À la une', 'a-la-une', true, 10),
  ('Mode', 'mode-accessoires', true, 20),
  ('Électronique', 'electronique', true, 30),
  ('Maison', 'maison-cuisine', true, 40),
  ('Alimentation', 'alimentation', true, 50),
  ('Beauté', 'beaute-soins', true, 60),
  ('Agriculture', 'agriculture', true, 70),
  ('Auto & moto', 'auto-moto', true, 80),
  ('Sports & loisirs', 'sports-loisirs', true, 90),
  ('Livres & bureau', 'livres-bureau', true, 100)
on conflict (slug) do nothing;

insert into public.categories (category_type_id, name, slug, is_active, sort_order)
select ct.id, seed.name, seed.slug, true, seed.sort_order
from (
  values
    ('a-la-une', 'Nouveautés', 'nouveautes', 10),
    ('a-la-une', 'Bonnes affaires', 'bonnes-affaires', 20),
    ('a-la-une', 'Ventes flash', 'ventes-flash', 30),
    ('a-la-une', 'Achats groupés', 'achats-groupes', 40),

    ('mode-accessoires', 'Vêtements', 'vetements', 10),
    ('mode-accessoires', 'Chaussures', 'chaussures', 20),
    ('mode-accessoires', 'Sacs & accessoires', 'sacs-accessoires', 30),
    ('mode-accessoires', 'Bijoux & montres', 'bijoux-montres', 40),

    ('electronique', 'Téléphones', 'telephones', 10),
    ('electronique', 'Informatique', 'informatique', 20),
    ('electronique', 'Télévision & audio', 'television-audio', 30),
    ('electronique', 'Accessoires électroniques', 'accessoires-electroniques', 40),

    ('maison-cuisine', 'Meubles', 'meubles', 10),
    ('maison-cuisine', 'Cuisine', 'cuisine', 20),
    ('maison-cuisine', 'Décoration', 'decoration', 30),
    ('maison-cuisine', 'Électroménager', 'electromenager', 40),

    ('alimentation', 'Épicerie', 'epicerie', 10),
    ('alimentation', 'Fruits & légumes', 'fruits-legumes', 20),
    ('alimentation', 'Boissons', 'boissons', 30),
    ('alimentation', 'Produits frais', 'produits-frais', 40),

    ('beaute-soins', 'Cosmétiques', 'cosmetiques', 10),
    ('beaute-soins', 'Soins du corps', 'soins-corps', 20),
    ('beaute-soins', 'Parfums', 'parfums', 30),
    ('beaute-soins', 'Coiffure', 'coiffure', 40),

    ('agriculture', 'Céréales', 'cereales', 10),
    ('agriculture', 'Semences', 'semences', 20),
    ('agriculture', 'Élevage', 'elevage', 30),
    ('agriculture', 'Matériel agricole', 'materiel-agricole', 40),

    ('auto-moto', 'Pièces auto', 'pieces-auto', 10),
    ('auto-moto', 'Pièces moto', 'pieces-moto', 20),
    ('auto-moto', 'Pneus', 'pneus', 30),
    ('auto-moto', 'Accessoires auto-moto', 'accessoires-auto-moto', 40),

    ('sports-loisirs', 'Fitness', 'fitness', 10),
    ('sports-loisirs', 'Sports', 'sports', 20),
    ('sports-loisirs', 'Jouets', 'jouets', 30),
    ('sports-loisirs', 'Loisirs', 'loisirs', 40),

    ('livres-bureau', 'Livres', 'livres', 10),
    ('livres-bureau', 'Fournitures scolaires', 'fournitures-scolaires', 20),
    ('livres-bureau', 'Papeterie', 'papeterie', 30),
    ('livres-bureau', 'Matériel de bureau', 'materiel-bureau', 40)
) as seed(type_slug, name, slug, sort_order)
join public.category_types ct on ct.slug = seed.type_slug
on conflict (slug) do nothing;

insert into public.platform_settings (key, value)
values
  ('platform_country', to_jsonb('BF'::text)),
  ('platform_currency', to_jsonb('XOF'::text)),
  ('platform_locale', to_jsonb('fr-BF'::text)),
  ('platform_timezone', to_jsonb('Africa/Ouagadougou'::text))
on conflict (key) do nothing;

commit;
