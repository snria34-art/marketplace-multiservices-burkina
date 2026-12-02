-- Catalogue : familles et sous-catégories de l'annexe « Nouvelles catégories d'articles »
-- du cahier des charges. Administrables (modifiables, désactivables) sans mise à jour de l'App.
-- Idempotent : ne recrée pas une catégorie déjà présente (même slug).
insert into public.category_types(name, slug, is_active, sort_order) values ('Épicerie et alimentation', 'epicerie-et-alimentation', true, 10) on conflict (slug) do nothing;
insert into public.category_types(name, slug, is_active, sort_order) values ('Mode et habillement', 'mode-et-habillement', true, 20) on conflict (slug) do nothing;
insert into public.category_types(name, slug, is_active, sort_order) values ('Beauté, hygiène et soins', 'beaute-hygiene-et-soins', true, 30) on conflict (slug) do nothing;
insert into public.category_types(name, slug, is_active, sort_order) values ('Électronique et informatique', 'electronique-et-informatique', true, 40) on conflict (slug) do nothing;
insert into public.category_types(name, slug, is_active, sort_order) values ('Électroménager', 'electromenager', true, 50) on conflict (slug) do nothing;
insert into public.category_types(name, slug, is_active, sort_order) values ('Maison, meubles et décoration', 'maison-meubles-et-decoration', true, 60) on conflict (slug) do nothing;
insert into public.category_types(name, slug, is_active, sort_order) values ('Énergie, solaire et électricité', 'energie-solaire-et-electricite', true, 70) on conflict (slug) do nothing;
insert into public.category_types(name, slug, is_active, sort_order) values ('Bébé, enfants et maternité', 'bebe-enfants-et-maternite', true, 80) on conflict (slug) do nothing;
insert into public.category_types(name, slug, is_active, sort_order) values ('Santé et parapharmacie', 'sante-et-parapharmacie', true, 90) on conflict (slug) do nothing;
insert into public.category_types(name, slug, is_active, sort_order) values ('Agriculture, élevage et pêche', 'agriculture-elevage-et-peche', true, 100) on conflict (slug) do nothing;
insert into public.category_types(name, slug, is_active, sort_order) values ('Construction et bricolage', 'construction-et-bricolage', true, 110) on conflict (slug) do nothing;
insert into public.category_types(name, slug, is_active, sort_order) values ('Auto, moto et mobilité', 'auto-moto-et-mobilite', true, 120) on conflict (slug) do nothing;
insert into public.category_types(name, slug, is_active, sort_order) values ('Sports, loisirs et plein air', 'sports-loisirs-et-plein-air', true, 130) on conflict (slug) do nothing;
insert into public.category_types(name, slug, is_active, sort_order) values ('Livres, papeterie et bureau', 'livres-papeterie-et-bureau', true, 140) on conflict (slug) do nothing;
insert into public.category_types(name, slug, is_active, sort_order) values ('Animaux et accessoires', 'animaux-et-accessoires', true, 150) on conflict (slug) do nothing;
insert into public.category_types(name, slug, is_active, sort_order) values ('Artisanat et produits locaux', 'artisanat-et-produits-locaux', true, 160) on conflict (slug) do nothing;
insert into public.category_types(name, slug, is_active, sort_order) values ('Équipements professionnels', 'equipements-professionnels', true, 170) on conflict (slug) do nothing;
insert into public.category_types(name, slug, is_active, sort_order) values ('Télécoms et objets connectés', 'telecoms-et-objets-connectes', true, 180) on conflict (slug) do nothing;
insert into public.category_types(name, slug, is_active, sort_order) values ('Produits numériques', 'produits-numeriques', true, 190) on conflict (slug) do nothing;
insert into public.category_types(name, slug, is_active, sort_order) values ('Emballage et commerce', 'emballage-et-commerce', true, 200) on conflict (slug) do nothing;
insert into public.category_types(name, slug, is_active, sort_order) values ('Sécurité et protection', 'securite-et-protection', true, 210) on conflict (slug) do nothing;
insert into public.category_types(name, slug, is_active, sort_order) values ('Hôtels, restaurants et cafés', 'hotels-restaurants-et-cafes', true, 220) on conflict (slug) do nothing;
insert into public.category_types(name, slug, is_active, sort_order) values ('Seconde main et reconditionné', 'seconde-main-et-reconditionne', true, 230) on conflict (slug) do nothing;
insert into public.category_types(name, slug, is_active, sort_order) values ('Cadeaux, fêtes et événements', 'cadeaux-fetes-et-evenements', true, 240) on conflict (slug) do nothing;
insert into public.categories(category_type_id, name, slug, is_active, sort_order)
select t.id, v.name, v.slug, true, v.sort_order
  from public.category_types t,
       (values ('Riz', 'epicerie-et-alimentation--riz', 10), ('Maïs, mil et sorgho', 'epicerie-et-alimentation--mais-mil-et-sorgho', 20), ('Farine et pâtes', 'epicerie-et-alimentation--farine-et-pates', 30), ('Huiles', 'epicerie-et-alimentation--huiles', 40), ('Condiments et épices', 'epicerie-et-alimentation--condiments-et-epices', 50), ('Conserves', 'epicerie-et-alimentation--conserves', 60), ('Produits laitiers et œufs', 'epicerie-et-alimentation--produits-laitiers-et-ufs', 70), ('Viandes et poissons', 'epicerie-et-alimentation--viandes-et-poissons', 80), ('Fruits', 'epicerie-et-alimentation--fruits', 90), ('Légumes', 'epicerie-et-alimentation--legumes', 100), ('Pains et pâtisseries', 'epicerie-et-alimentation--pains-et-patisseries', 110), ('Eau et jus', 'epicerie-et-alimentation--eau-et-jus', 120)) as v(name, slug, sort_order)
 where t.slug = 'epicerie-et-alimentation'
on conflict (slug) do nothing;
insert into public.categories(category_type_id, name, slug, is_active, sort_order)
select t.id, v.name, v.slug, true, v.sort_order
  from public.category_types t,
       (values ('Vêtements femme', 'mode-et-habillement--vetements-femme', 10), ('Vêtements homme', 'mode-et-habillement--vetements-homme', 20), ('Vêtements enfant et bébé', 'mode-et-habillement--vetements-enfant-et-bebe', 30), ('Tenues traditionnelles', 'mode-et-habillement--tenues-traditionnelles', 40), ('Faso Dan Fani', 'mode-et-habillement--faso-dan-fani', 50), ('Pagnes et tissus', 'mode-et-habillement--pagnes-et-tissus', 60), ('Uniformes', 'mode-et-habillement--uniformes', 70), ('Chaussures', 'mode-et-habillement--chaussures', 80), ('Sacs', 'mode-et-habillement--sacs', 90), ('Ceintures', 'mode-et-habillement--ceintures', 100), ('Bijoux', 'mode-et-habillement--bijoux', 110), ('Montres', 'mode-et-habillement--montres', 120), ('Lunettes', 'mode-et-habillement--lunettes', 130), ('Chapeaux et accessoires', 'mode-et-habillement--chapeaux-et-accessoires', 140)) as v(name, slug, sort_order)
 where t.slug = 'mode-et-habillement'
on conflict (slug) do nothing;
insert into public.categories(category_type_id, name, slug, is_active, sort_order)
select t.id, v.name, v.slug, true, v.sort_order
  from public.category_types t,
       (values ('Cosmétiques', 'beaute-hygiene-et-soins--cosmetiques', 10), ('Maquillage', 'beaute-hygiene-et-soins--maquillage', 20), ('Parfums', 'beaute-hygiene-et-soins--parfums', 30), ('Soins capillaires', 'beaute-hygiene-et-soins--soins-capillaires', 40), ('Mèches et perruques', 'beaute-hygiene-et-soins--meches-et-perruques', 50), ('Produits de coiffure', 'beaute-hygiene-et-soins--produits-de-coiffure', 60), ('Savons et lotions', 'beaute-hygiene-et-soins--savons-et-lotions', 70), ('Soins de peau', 'beaute-hygiene-et-soins--soins-de-peau', 80), ('Rasage', 'beaute-hygiene-et-soins--rasage', 90), ('Hygiène bucco-dentaire', 'beaute-hygiene-et-soins--hygiene-bucco-dentaire', 100), ('Accessoires beauté', 'beaute-hygiene-et-soins--accessoires-beaute', 110)) as v(name, slug, sort_order)
 where t.slug = 'beaute-hygiene-et-soins'
on conflict (slug) do nothing;
insert into public.categories(category_type_id, name, slug, is_active, sort_order)
select t.id, v.name, v.slug, true, v.sort_order
  from public.category_types t,
       (values ('Smartphones', 'electronique-et-informatique--smartphones', 10), ('Téléphones simples', 'electronique-et-informatique--telephones-simples', 20), ('Tablettes', 'electronique-et-informatique--tablettes', 30), ('Ordinateurs', 'electronique-et-informatique--ordinateurs', 40), ('Écrans', 'electronique-et-informatique--ecrans', 50), ('Imprimantes et scanners', 'electronique-et-informatique--imprimantes-et-scanners', 60), ('Routeurs et modems', 'electronique-et-informatique--routeurs-et-modems', 70), ('Composants et stockage', 'electronique-et-informatique--composants-et-stockage', 80), ('Câbles, chargeurs et batteries', 'electronique-et-informatique--cables-chargeurs-et-batteries', 90), ('Écouteurs, casques et enceintes', 'electronique-et-informatique--ecouteurs-casques-et-enceintes', 100), ('Appareils photo et caméras', 'electronique-et-informatique--appareils-photo-et-cameras', 110), ('Consoles et jeux', 'electronique-et-informatique--consoles-et-jeux', 120)) as v(name, slug, sort_order)
 where t.slug = 'electronique-et-informatique'
on conflict (slug) do nothing;
insert into public.categories(category_type_id, name, slug, is_active, sort_order)
select t.id, v.name, v.slug, true, v.sort_order
  from public.category_types t,
       (values ('Réfrigérateurs et congélateurs', 'electromenager--refrigerateurs-et-congelateurs', 10), ('Climatiseurs', 'electromenager--climatiseurs', 20), ('Ventilateurs', 'electromenager--ventilateurs', 30), ('Téléviseurs et décodeurs', 'electromenager--televiseurs-et-decodeurs', 40), ('Cuisinières et fours', 'electromenager--cuisinieres-et-fours', 50), ('Micro-ondes', 'electromenager--micro-ondes', 60), ('Mixeurs', 'electromenager--mixeurs', 70), ('Machines à laver', 'electromenager--machines-a-laver', 80), ('Fers à repasser', 'electromenager--fers-a-repasser', 90), ('Aspirateurs', 'electromenager--aspirateurs', 100), ('Chauffe-eau', 'electromenager--chauffe-eau', 110), ('Pièces détachées', 'electromenager--pieces-detachees', 120)) as v(name, slug, sort_order)
 where t.slug = 'electromenager'
on conflict (slug) do nothing;
insert into public.categories(category_type_id, name, slug, is_active, sort_order)
select t.id, v.name, v.slug, true, v.sort_order
  from public.category_types t,
       (values ('Lits et matelas', 'maison-meubles-et-decoration--lits-et-matelas', 10), ('Salons et fauteuils', 'maison-meubles-et-decoration--salons-et-fauteuils', 20), ('Tables et chaises', 'maison-meubles-et-decoration--tables-et-chaises', 30), ('Armoires et rangements', 'maison-meubles-et-decoration--armoires-et-rangements', 40), ('Rideaux et tapis', 'maison-meubles-et-decoration--rideaux-et-tapis', 50), ('Luminaires', 'maison-meubles-et-decoration--luminaires', 60), ('Vaisselle et ustensiles', 'maison-meubles-et-decoration--vaisselle-et-ustensiles', 70), ('Linge de maison', 'maison-meubles-et-decoration--linge-de-maison', 80), ('Articles de nettoyage', 'maison-meubles-et-decoration--articles-de-nettoyage', 90)) as v(name, slug, sort_order)
 where t.slug = 'maison-meubles-et-decoration'
on conflict (slug) do nothing;
insert into public.categories(category_type_id, name, slug, is_active, sort_order)
select t.id, v.name, v.slug, true, v.sort_order
  from public.category_types t,
       (values ('Panneaux solaires', 'energie-solaire-et-electricite--panneaux-solaires', 10), ('Kits solaires', 'energie-solaire-et-electricite--kits-solaires', 20), ('Batteries', 'energie-solaire-et-electricite--batteries', 30), ('Onduleurs et régulateurs', 'energie-solaire-et-electricite--onduleurs-et-regulateurs', 40), ('Groupes électrogènes', 'energie-solaire-et-electricite--groupes-electrogenes', 50), ('Lampes solaires', 'energie-solaire-et-electricite--lampes-solaires', 60), ('Ampoules', 'energie-solaire-et-electricite--ampoules', 70), ('Rallonges et prises', 'energie-solaire-et-electricite--rallonges-et-prises', 80), ('Protection électrique', 'energie-solaire-et-electricite--protection-electrique', 90)) as v(name, slug, sort_order)
 where t.slug = 'energie-solaire-et-electricite'
on conflict (slug) do nothing;
insert into public.categories(category_type_id, name, slug, is_active, sort_order)
select t.id, v.name, v.slug, true, v.sort_order
  from public.category_types t,
       (values ('Vêtements bébé', 'bebe-enfants-et-maternite--vetements-bebe', 10), ('Couches', 'bebe-enfants-et-maternite--couches', 20), ('Poussettes et sièges auto', 'bebe-enfants-et-maternite--poussettes-et-sieges-auto', 30), ('Lits et berceaux', 'bebe-enfants-et-maternite--lits-et-berceaux', 40), ('Biberons et alimentation', 'bebe-enfants-et-maternite--biberons-et-alimentation', 50), ('Jouets', 'bebe-enfants-et-maternite--jouets', 60), ('Fournitures scolaires', 'bebe-enfants-et-maternite--fournitures-scolaires', 70), ('Articles de maternité', 'bebe-enfants-et-maternite--articles-de-maternite', 80)) as v(name, slug, sort_order)
 where t.slug = 'bebe-enfants-et-maternite'
on conflict (slug) do nothing;
insert into public.categories(category_type_id, name, slug, is_active, sort_order)
select t.id, v.name, v.slug, true, v.sort_order
  from public.category_types t,
       (values ('Premiers secours', 'sante-et-parapharmacie--premiers-secours', 10), ('Thermomètres', 'sante-et-parapharmacie--thermometres', 20), ('Tensiomètres', 'sante-et-parapharmacie--tensiometres', 30), ('Balances', 'sante-et-parapharmacie--balances', 40), ('Aide à la mobilité', 'sante-et-parapharmacie--aide-a-la-mobilite', 50), ('Consommables autorisés', 'sante-et-parapharmacie--consommables-autorises', 60), ('Hygiène spécialisée', 'sante-et-parapharmacie--hygiene-specialisee', 70)) as v(name, slug, sort_order)
 where t.slug = 'sante-et-parapharmacie'
on conflict (slug) do nothing;
insert into public.categories(category_type_id, name, slug, is_active, sort_order)
select t.id, v.name, v.slug, true, v.sort_order
  from public.category_types t,
       (values ('Semences et plants', 'agriculture-elevage-et-peche--semences-et-plants', 10), ('Compost et engrais autorisés', 'agriculture-elevage-et-peche--compost-et-engrais-autorises', 20), ('Outils agricoles', 'agriculture-elevage-et-peche--outils-agricoles', 30), ('Motopompes et irrigation', 'agriculture-elevage-et-peche--motopompes-et-irrigation', 40), ('Pulvérisateurs', 'agriculture-elevage-et-peche--pulverisateurs', 50), ('Bâches et filets', 'agriculture-elevage-et-peche--baches-et-filets', 60), ('Aliments animaux', 'agriculture-elevage-et-peche--aliments-animaux', 70), ('Matériel d''élevage', 'agriculture-elevage-et-peche--materiel-d-elevage', 80), ('Apiculture', 'agriculture-elevage-et-peche--apiculture', 90), ('Pêche', 'agriculture-elevage-et-peche--peche', 100)) as v(name, slug, sort_order)
 where t.slug = 'agriculture-elevage-et-peche'
on conflict (slug) do nothing;
insert into public.categories(category_type_id, name, slug, is_active, sort_order)
select t.id, v.name, v.slug, true, v.sort_order
  from public.category_types t,
       (values ('Ciment, sable et gravier', 'construction-et-bricolage--ciment-sable-et-gravier', 10), ('Fer et tôles', 'construction-et-bricolage--fer-et-toles', 20), ('Briques et pavés', 'construction-et-bricolage--briques-et-paves', 30), ('Peinture', 'construction-et-bricolage--peinture', 40), ('Plomberie et robinetterie', 'construction-et-bricolage--plomberie-et-robinetterie', 50), ('Câbles électriques', 'construction-et-bricolage--cables-electriques', 60), ('Carrelage et sanitaires', 'construction-et-bricolage--carrelage-et-sanitaires', 70), ('Menuiserie et serrurerie', 'construction-et-bricolage--menuiserie-et-serrurerie', 80), ('Quincaillerie', 'construction-et-bricolage--quincaillerie', 90), ('Outillage', 'construction-et-bricolage--outillage', 100)) as v(name, slug, sort_order)
 where t.slug = 'construction-et-bricolage'
on conflict (slug) do nothing;
insert into public.categories(category_type_id, name, slug, is_active, sort_order)
select t.id, v.name, v.slug, true, v.sort_order
  from public.category_types t,
       (values ('Motos', 'auto-moto-et-mobilite--motos', 10), ('Vélos', 'auto-moto-et-mobilite--velos', 20), ('Tricycles', 'auto-moto-et-mobilite--tricycles', 30), ('Voitures', 'auto-moto-et-mobilite--voitures', 40), ('Pneus', 'auto-moto-et-mobilite--pneus', 50), ('Batteries auto', 'auto-moto-et-mobilite--batteries-auto', 60), ('Pièces moteur', 'auto-moto-et-mobilite--pieces-moteur', 70), ('Freins et filtres', 'auto-moto-et-mobilite--freins-et-filtres', 80), ('Casques et gilets', 'auto-moto-et-mobilite--casques-et-gilets', 90), ('Antivols', 'auto-moto-et-mobilite--antivols', 100), ('Huiles moteur', 'auto-moto-et-mobilite--huiles-moteur', 110), ('Équipements de garage', 'auto-moto-et-mobilite--equipements-de-garage', 120)) as v(name, slug, sort_order)
 where t.slug = 'auto-moto-et-mobilite'
on conflict (slug) do nothing;
insert into public.categories(category_type_id, name, slug, is_active, sort_order)
select t.id, v.name, v.slug, true, v.sort_order
  from public.category_types t,
       (values ('Football', 'sports-loisirs-et-plein-air--football', 10), ('Basketball', 'sports-loisirs-et-plein-air--basketball', 20), ('Fitness et musculation', 'sports-loisirs-et-plein-air--fitness-et-musculation', 30), ('Arts martiaux', 'sports-loisirs-et-plein-air--arts-martiaux', 40), ('Randonnée et camping', 'sports-loisirs-et-plein-air--randonnee-et-camping', 50), ('Pêche de loisir', 'sports-loisirs-et-plein-air--peche-de-loisir', 60), ('Instruments de musique', 'sports-loisirs-et-plein-air--instruments-de-musique', 70), ('Jeux et loisirs créatifs', 'sports-loisirs-et-plein-air--jeux-et-loisirs-creatifs', 80)) as v(name, slug, sort_order)
 where t.slug = 'sports-loisirs-et-plein-air'
on conflict (slug) do nothing;
insert into public.categories(category_type_id, name, slug, is_active, sort_order)
select t.id, v.name, v.slug, true, v.sort_order
  from public.category_types t,
       (values ('Livres', 'livres-papeterie-et-bureau--livres', 10), ('Manuels scolaires', 'livres-papeterie-et-bureau--manuels-scolaires', 20), ('Cahiers et stylos', 'livres-papeterie-et-bureau--cahiers-et-stylos', 30), ('Consommables d''impression', 'livres-papeterie-et-bureau--consommables-d-impression', 40), ('Mobilier de bureau', 'livres-papeterie-et-bureau--mobilier-de-bureau', 50), ('Fournitures administratives', 'livres-papeterie-et-bureau--fournitures-administratives', 60), ('Dessin', 'livres-papeterie-et-bureau--dessin', 70)) as v(name, slug, sort_order)
 where t.slug = 'livres-papeterie-et-bureau'
on conflict (slug) do nothing;
insert into public.categories(category_type_id, name, slug, is_active, sort_order)
select t.id, v.name, v.slug, true, v.sort_order
  from public.category_types t,
       (values ('Aliments pour animaux', 'animaux-et-accessoires--aliments-pour-animaux', 10), ('Cages et niches', 'animaux-et-accessoires--cages-et-niches', 20), ('Accessoires', 'animaux-et-accessoires--accessoires', 30), ('Litière', 'animaux-et-accessoires--litiere', 40), ('Aquariums', 'animaux-et-accessoires--aquariums', 50), ('Toilettage', 'animaux-et-accessoires--toilettage', 60)) as v(name, slug, sort_order)
 where t.slug = 'animaux-et-accessoires'
on conflict (slug) do nothing;
insert into public.categories(category_type_id, name, slug, is_active, sort_order)
select t.id, v.name, v.slug, true, v.sort_order
  from public.category_types t,
       (values ('Vannerie', 'artisanat-et-produits-locaux--vannerie', 10), ('Maroquinerie', 'artisanat-et-produits-locaux--maroquinerie', 20), ('Bijoux artisanaux', 'artisanat-et-produits-locaux--bijoux-artisanaux', 30), ('Poterie', 'artisanat-et-produits-locaux--poterie', 40), ('Sculpture', 'artisanat-et-produits-locaux--sculpture', 50), ('Décoration artisanale', 'artisanat-et-produits-locaux--decoration-artisanale', 60), ('Instruments traditionnels', 'artisanat-et-produits-locaux--instruments-traditionnels', 70), ('Tissus locaux', 'artisanat-et-produits-locaux--tissus-locaux', 80), ('Produits transformés', 'artisanat-et-produits-locaux--produits-transformes', 90), ('Créations sur commande', 'artisanat-et-produits-locaux--creations-sur-commande', 100)) as v(name, slug, sort_order)
 where t.slug = 'artisanat-et-produits-locaux'
on conflict (slug) do nothing;
insert into public.categories(category_type_id, name, slug, is_active, sort_order)
select t.id, v.name, v.slug, true, v.sort_order
  from public.category_types t,
       (values ('Matériel restaurant et hôtel', 'equipements-professionnels--materiel-restaurant-et-hotel', 10), ('Équipements de commerce', 'equipements-professionnels--equipements-de-commerce', 20), ('Ateliers et garages', 'equipements-professionnels--ateliers-et-garages', 30), ('Salons de coiffure', 'equipements-professionnels--salons-de-coiffure', 40), ('Machines', 'equipements-professionnels--machines', 50), ('Manutention', 'equipements-professionnels--manutention', 60), ('Rayonnages', 'equipements-professionnels--rayonnages', 70), ('Balances professionnelles', 'equipements-professionnels--balances-professionnelles', 80)) as v(name, slug, sort_order)
 where t.slug = 'equipements-professionnels'
on conflict (slug) do nothing;
insert into public.categories(category_type_id, name, slug, is_active, sort_order)
select t.id, v.name, v.slug, true, v.sort_order
  from public.category_types t,
       (values ('Téléphones fixes', 'telecoms-et-objets-connectes--telephones-fixes', 10), ('Équipements réseau', 'telecoms-et-objets-connectes--equipements-reseau', 20), ('Antennes', 'telecoms-et-objets-connectes--antennes', 30), ('Câblage', 'telecoms-et-objets-connectes--cablage', 40), ('Visioconférence', 'telecoms-et-objets-connectes--visioconference', 50), ('Objets connectés', 'telecoms-et-objets-connectes--objets-connectes', 60)) as v(name, slug, sort_order)
 where t.slug = 'telecoms-et-objets-connectes'
on conflict (slug) do nothing;
insert into public.categories(category_type_id, name, slug, is_active, sort_order)
select t.id, v.name, v.slug, true, v.sort_order
  from public.category_types t,
       (values ('Logiciels sous licence', 'produits-numeriques--logiciels-sous-licence', 10), ('Formations numériques', 'produits-numeriques--formations-numeriques', 20), ('Billets électroniques', 'produits-numeriques--billets-electroniques', 30), ('Abonnements', 'produits-numeriques--abonnements', 40), ('Modèles et créations', 'produits-numeriques--modeles-et-creations', 50)) as v(name, slug, sort_order)
 where t.slug = 'produits-numeriques'
on conflict (slug) do nothing;
insert into public.categories(category_type_id, name, slug, is_active, sort_order)
select t.id, v.name, v.slug, true, v.sort_order
  from public.category_types t,
       (values ('Sachets', 'emballage-et-commerce--sachets', 10), ('Cartons', 'emballage-et-commerce--cartons', 20), ('Emballages alimentaires', 'emballage-et-commerce--emballages-alimentaires', 30), ('Bouteilles', 'emballage-et-commerce--bouteilles', 40), ('Étiquettes et rubans', 'emballage-et-commerce--etiquettes-et-rubans', 50), ('Nettoyage professionnel', 'emballage-et-commerce--nettoyage-professionnel', 60), ('Équipements de protection', 'emballage-et-commerce--equipements-de-protection', 70)) as v(name, slug, sort_order)
 where t.slug = 'emballage-et-commerce'
on conflict (slug) do nothing;
insert into public.categories(category_type_id, name, slug, is_active, sort_order)
select t.id, v.name, v.slug, true, v.sort_order
  from public.category_types t,
       (values ('Extincteurs', 'securite-et-protection--extincteurs', 10), ('Détecteurs', 'securite-et-protection--detecteurs', 20), ('Éclairage de secours', 'securite-et-protection--eclairage-de-secours', 30), ('Trousses de secours', 'securite-et-protection--trousses-de-secours', 40), ('Chaussures de sécurité', 'securite-et-protection--chaussures-de-securite', 50), ('Gants et lunettes', 'securite-et-protection--gants-et-lunettes', 60)) as v(name, slug, sort_order)
 where t.slug = 'securite-et-protection'
on conflict (slug) do nothing;
insert into public.categories(category_type_id, name, slug, is_active, sort_order)
select t.id, v.name, v.slug, true, v.sort_order
  from public.category_types t,
       (values ('Vaisselle et couverts', 'hotels-restaurants-et-cafes--vaisselle-et-couverts', 10), ('Verrerie', 'hotels-restaurants-et-cafes--verrerie', 20), ('Mobilier CHR', 'hotels-restaurants-et-cafes--mobilier-chr', 30), ('Matériel de cuisine', 'hotels-restaurants-et-cafes--materiel-de-cuisine', 40), ('Vitrines', 'hotels-restaurants-et-cafes--vitrines', 50), ('Réfrigération professionnelle', 'hotels-restaurants-et-cafes--refrigeration-professionnelle', 60), ('Linge hôtelier', 'hotels-restaurants-et-cafes--linge-hotelier', 70)) as v(name, slug, sort_order)
 where t.slug = 'hotels-restaurants-et-cafes'
on conflict (slug) do nothing;
insert into public.categories(category_type_id, name, slug, is_active, sort_order)
select t.id, v.name, v.slug, true, v.sort_order
  from public.category_types t,
       (values ('Téléphones d''occasion', 'seconde-main-et-reconditionne--telephones-d-occasion', 10), ('Ordinateurs d''occasion', 'seconde-main-et-reconditionne--ordinateurs-d-occasion', 20), ('Meubles d''occasion', 'seconde-main-et-reconditionne--meubles-d-occasion', 30), ('Électroménager d''occasion', 'seconde-main-et-reconditionne--electromenager-d-occasion', 40), ('Véhicules d''occasion', 'seconde-main-et-reconditionne--vehicules-d-occasion', 50), ('Vêtements d''occasion', 'seconde-main-et-reconditionne--vetements-d-occasion', 60)) as v(name, slug, sort_order)
 where t.slug = 'seconde-main-et-reconditionne'
on conflict (slug) do nothing;
insert into public.categories(category_type_id, name, slug, is_active, sort_order)
select t.id, v.name, v.slug, true, v.sort_order
  from public.category_types t,
       (values ('Cadeaux', 'cadeaux-fetes-et-evenements--cadeaux', 10), ('Paniers garnis', 'cadeaux-fetes-et-evenements--paniers-garnis', 20), ('Décorations', 'cadeaux-fetes-et-evenements--decorations', 30), ('Articles de fête', 'cadeaux-fetes-et-evenements--articles-de-fete', 40), ('Mariage', 'cadeaux-fetes-et-evenements--mariage', 50), ('Anniversaires', 'cadeaux-fetes-et-evenements--anniversaires', 60), ('Cérémonies', 'cadeaux-fetes-et-evenements--ceremonies', 70), ('Objets personnalisés', 'cadeaux-fetes-et-evenements--objets-personnalises', 80)) as v(name, slug, sort_order)
 where t.slug = 'cadeaux-fetes-et-evenements'
on conflict (slug) do nothing;
