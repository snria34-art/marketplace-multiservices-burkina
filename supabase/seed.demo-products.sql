-- LOCAL / PREVIEW DEMONSTRATION DATA ONLY.
-- All listings below are fictional, priced in XOF, and visibly marked as demo.
-- This seed is loaded only by Supabase local db reset through config.toml.
-- NEVER run this file against a production database or real seller accounts.
-- The demo seller/shop is synthetic and is activated only in this isolated seed.

begin;

-- Make the synthetic demo shop visible to the local customer catalogue.
-- This does not approve or modify any real seller or shop.
update public.sellers
set verification_status = 'VERIFIED'::public.verification_status,
    business_name = 'Boutique Démo Burkina (FICTIVE)'
where user_id = '10000000-0000-4000-8000-000000000002'::uuid;

update public.shops
set name = 'Boutique Démo Burkina (FICTIVE)',
    normalized_name = 'boutique demo burkina fictive',
    description = 'Boutique fictive pour démonstration. Aucun article ni stock réel.',
    address = 'Adresse de démonstration, Ouagadougou, Burkina Faso',
    status = 'ACTIVE'::public.shop_status,
    verification_status = 'VERIFIED'::public.verification_status
where seller_id = (
  select id from public.sellers
  where user_id = '10000000-0000-4000-8000-000000000002'::uuid
);

with demo_products(category_slug, name, description, price, compare_at_price, stock) as (
  values
    ('nouveautes', 'Sac à dos Faso Urban', 'Sac à dos fictif de démonstration, tissu résistant, compartiment ordinateur.', 12500::numeric, 15000::numeric, 18),
    ('bonnes-affaires', 'Pack découverte maison', 'Pack fictif comprenant des accessoires pratiques pour la maison.', 8500, 10500, 25),
    ('ventes-flash', 'Écouteurs Bluetooth Zoodo', 'Écouteurs sans fil fictifs, boîtier de recharge USB-C.', 7500, 9900, 32),
    ('achats-groupes', 'Carton de jus bissap 24 unités', 'Boisson fictive de démonstration, carton de 24 bouteilles. Achat groupé simulé.', 12000, 14400, 40),

    ('vetements', 'Ensemble Faso Chic homme', 'Ensemble fictif en coton léger, coupe moderne, plusieurs tailles.', 18000, 22000, 15),
    ('chaussures', 'Baskets Sahel Confort', 'Baskets fictives pour marche quotidienne, semelle souple.', 16500, 19500, 20),
    ('sacs-accessoires', 'Sac cabas bogolan', 'Sac fictif inspiré des motifs bogolan, fabrication artisanale de démonstration.', 9500, 11500, 12),
    ('bijoux-montres', 'Montre Kanu Classic', 'Montre fictive à bracelet réglable, accessoire de mode.', 14500, 18000, 9),

    ('telephones', 'Smartphone Faso One 128 Go', 'Téléphone fictif de démonstration, écran 6,5 pouces, double SIM.', 89500, 99000, 8),
    ('informatique', 'Ordinateur portable SahelBook', 'Ordinateur fictif de démonstration, 8 Go RAM et SSD 256 Go.', 245000, 275000, 4),
    ('television-audio', 'Enceinte Bluetooth Djembe', 'Enceinte fictive portable, son stéréo et batterie rechargeable.', 22500, 27000, 14),
    ('accessoires-electroniques', 'Chargeur rapide USB-C 30 W', 'Chargeur fictif USB-C avec câble compatible appareils récents.', 6500, 8000, 35),

    ('meubles', 'Table basse Ouaga', 'Table basse fictive en bois, finition naturelle, dimensions compactes.', 42000, 48000, 5),
    ('cuisine', 'Marmite familiale 12 litres', 'Marmite fictive en aluminium pour cuisine familiale.', 14500, 17000, 22),
    ('decoration', 'Lampe décorative Faso', 'Lampe fictive de décoration intérieure, lumière chaude LED.', 12500, 15000, 11),
    ('electromenager', 'Mixeur domestique 1,5 L', 'Mixeur fictif avec bol de 1,5 litre pour préparations quotidiennes.', 28500, 33000, 7),

    ('epicerie', 'Riz local de Bagré 5 kg', 'Riz fictif de démonstration, sachet de 5 kg, origine Burkina Faso.', 3500, 4000, 60),
    ('fruits-legumes', 'Panier maraîcher du jour', 'Panier fictif de tomates, oignons, pommes de terre et légumes de saison.', 5000, 6000, 30),
    ('boissons', 'Sirop de bissap 1 litre', 'Sirop fictif de bissap pour démonstration, bouteille de 1 litre.', 2500, 3000, 28),
    ('produits-frais', 'Yaourt nature familial 1 litre', 'Produit frais fictif de démonstration, conservation réfrigérée.', 1800, 2200, 16),

    ('cosmetiques', 'Beurre de karité naturel 250 g', 'Cosmétique fictif de démonstration à base de karité, pot de 250 g.', 3000, 3600, 24),
    ('soins-corps', 'Lait corporel karité aloe', 'Lait corporel fictif de démonstration, flacon de 500 ml.', 4500, 5200, 18),
    ('parfums', 'Eau de parfum Koudougou', 'Parfum fictif de démonstration, vaporisateur 50 ml.', 9500, 11500, 10),
    ('coiffure', 'Kit coiffure protectrice', 'Kit fictif comprenant peigne, bonnet et accessoires de coiffure.', 5500, 6500, 20),

    ('cereales', 'Maïs jaune local 25 kg', 'Sac fictif de maïs jaune pour démonstration agricole, 25 kg.', 8500, 9500, 35),
    ('semences', 'Semences de tomate 100 g', 'Sachet fictif de semences maraîchères pour démonstration.', 2500, 3000, 40),
    ('elevage', 'Aliment volaille croissance 25 kg', 'Sac fictif d’aliment pour volaille, phase croissance, 25 kg.', 12500, 14000, 18),
    ('materiel-agricole', 'Pulvérisateur manuel 16 L', 'Pulvérisateur fictif à pression préalable pour travaux agricoles.', 18500, 22000, 9),

    ('pieces-auto', 'Filtre à huile universel démo', 'Pièce automobile fictive de démonstration, compatibilité à confirmer.', 6500, 7500, 12),
    ('pieces-moto', 'Kit chaîne moto 125 cc', 'Kit chaîne fictif pour moto 125 cc, référence de démonstration.', 9500, 11000, 14),
    ('pneus', 'Pneu moto 2.75-17', 'Pneu fictif de démonstration pour moto, dimension 2.75-17.', 14500, 16500, 10),
    ('accessoires-auto-moto', 'Casque moto urbain', 'Casque fictif de démonstration, vérifier homologation avant tout achat réel.', 22000, 26000, 8),

    ('fitness', 'Tapis fitness antidérapant', 'Tapis fictif pour exercices à domicile, surface antidérapante.', 9500, 11500, 16),
    ('sports', 'Ballon de football Faso', 'Ballon fictif de démonstration, taille 5.', 8500, 10000, 25),
    ('jouets', 'Jeu éducatif alphabet', 'Jeu fictif en lettres pour apprentissage des enfants.', 4500, 5500, 18),
    ('loisirs', 'Jeu de société famille', 'Jeu fictif de société pour animation et loisirs en famille.', 7500, 9000, 13),

    ('livres', 'Guide pratique du commerce', 'Livre fictif de démonstration sur les bases du commerce.', 6500, 7500, 12),
    ('fournitures-scolaires', 'Kit rentrée scolaire', 'Kit fictif avec cahiers, stylos, crayons et règle.', 5500, 6500, 45),
    ('papeterie', 'Carnet de notes A5', 'Carnet fictif format A5, couverture rigide, 120 pages.', 1800, 2200, 50),
    ('materiel-bureau', 'Lampe de bureau LED', 'Lampe fictive de bureau à éclairage LED et bras orientable.', 8500, 10000, 10)
),
target_shop as (
  select sh.id
  from public.shops sh
  join public.sellers se on se.id = sh.seller_id
  where se.user_id = '10000000-0000-4000-8000-000000000002'::uuid
  limit 1
)
insert into public.products (
  shop_id, category_id, name, slug, description, sku, price,
  compare_at_price, status, is_expirable, expiry_date
)
select
  ts.id,
  c.id,
  dp.name,
  'demo-' || dp.category_slug,
  dp.description || ' ARTICLE FICTIF — démonstration uniquement, non disponible à la vente réelle.',
  'DEMO-' || upper(dp.category_slug),
  dp.price,
  dp.compare_at_price,
  'ACTIVE'::public.product_status,
  false,
  null
from demo_products dp
join public.categories c on c.slug = dp.category_slug and c.is_active = true
cross join target_shop ts
on conflict (slug) do nothing;

-- Seed visible stock for the synthetic demo catalogue only.
with demo_stock(sku, quantity) as (
  values
    ('DEMO-NOUVEAUTES',18),('DEMO-BONNES-AFFAIRES',25),('DEMO-VENTES-FLASH',32),('DEMO-ACHATS-GROUPES',40),
    ('DEMO-VETEMENTS',15),('DEMO-CHAUSSURES',20),('DEMO-SACS-ACCESSOIRES',12),('DEMO-BIJOUX-MONTRES',9),
    ('DEMO-TELEPHONES',8),('DEMO-INFORMATIQUE',4),('DEMO-TELEVISION-AUDIO',14),('DEMO-ACCESSOIRES-ELECTRONIQUES',35),
    ('DEMO-MEUBLES',5),('DEMO-CUISINE',22),('DEMO-DECORATION',11),('DEMO-ELECTROMENAGER',7),
    ('DEMO-EPICERIE',60),('DEMO-FRUITS-LEGUMES',30),('DEMO-BOISSONS',28),('DEMO-PRODUITS-FRAIS',16),
    ('DEMO-COSMETIQUES',24),('DEMO-SOINS-CORPS',18),('DEMO-PARFUMS',10),('DEMO-COIFFURE',20),
    ('DEMO-CEREALES',35),('DEMO-SEMENCES',40),('DEMO-ELEVAGE',18),('DEMO-MATERIEL-AGRICOLE',9),
    ('DEMO-PIECES-AUTO',12),('DEMO-PIECES-MOTO',14),('DEMO-PNEUS',10),('DEMO-ACCESSOIRES-AUTO-MOTO',8),
    ('DEMO-FITNESS',16),('DEMO-SPORTS',25),('DEMO-JOUETS',18),('DEMO-LOISIRS',13),
    ('DEMO-LIVRES',12),('DEMO-FOURNITURES-SCOLAIRES',45),('DEMO-PAPETERIE',50),('DEMO-MATERIEL-BUREAU',10)
)
insert into public.inventory(product_id, quantity, reserved_quantity)
select p.id, ds.quantity, 0
from public.products p
join demo_stock ds on ds.sku = p.sku
on conflict (product_id) do update
set quantity = excluded.quantity,
    reserved_quantity = 0,
    updated_at = now();

commit;
