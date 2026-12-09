-- Regroupement des onglets de l'accueil : chaque onglet = une famille homogène.
-- Aucune ligne supprimée : les doublons sont désactivés et leurs produits déplacés.

-- 1) Nouveaux onglets
insert into public.category_types (name, slug, is_active, sort_order) values
  ('Mode femme', 'mode-femme', true, 21),
  ('Mode homme', 'mode-homme', true, 22),
  ('Chaussures et sacs', 'chaussures-et-sacs', true, 23),
  ('Sous-vêtements et lingerie', 'sous-vetements-et-lingerie', true, 24),
  ('Bijoux et accessoires', 'bijoux-et-accessoires', true, 25),
  ('Téléphones et accessoires', 'telephones-et-accessoires', true, 39),
  ('Meubles et literie', 'meubles-et-literie', true, 61),
  ('Linge de maison', 'linge-de-maison', true, 62)
on conflict (slug) do nothing;

-- 2) Renommages des onglets qui changent de contenu
update public.category_types set name = 'Pagnes, tissus et tenues' where slug = 'mode-et-habillement';
update public.category_types set name = 'Informatique et multimédia' where slug = 'electronique-et-informatique';
update public.category_types set name = 'Maison et cuisine' where slug = 'maison-meubles-et-decoration';

-- 3) Déplacement des catégories vers l'onglet qui leur correspond
create temp table _mv(cat text, typ text) on commit drop;
insert into _mv values
  ('mode-et-habillement--vetements-femme','mode-femme'),
  ('mode-et-habillement--vetements-homme','mode-homme'),
  ('mode-et-habillement--chaussures','chaussures-et-sacs'),
  ('mode-et-habillement--sacs','chaussures-et-sacs'),
  ('mode-et-habillement--ceintures','bijoux-et-accessoires'),
  ('mode-et-habillement--bijoux','bijoux-et-accessoires'),
  ('mode-et-habillement--montres','bijoux-et-accessoires'),
  ('mode-et-habillement--lunettes','bijoux-et-accessoires'),
  ('mode-et-habillement--chapeaux-et-accessoires','bijoux-et-accessoires'),
  ('electronique-et-informatique--smartphones','telephones-et-accessoires'),
  ('electronique-et-informatique--telephones-simples','telephones-et-accessoires'),
  ('electronique-et-informatique--cables-chargeurs-et-batteries','telephones-et-accessoires'),
  ('maison-meubles-et-decoration--lits-et-matelas','meubles-et-literie'),
  ('maison-meubles-et-decoration--salons-et-fauteuils','meubles-et-literie'),
  ('maison-meubles-et-decoration--tables-et-chaises','meubles-et-literie'),
  ('maison-meubles-et-decoration--armoires-et-rangements','meubles-et-literie'),
  ('maison-meubles-et-decoration--linge-de-maison','linge-de-maison'),
  ('maison-meubles-et-decoration--rideaux-et-tapis','linge-de-maison');
update public.categories c set category_type_id = t.id, updated_at = now()
from _mv m join public.category_types t on t.slug = m.typ
where c.slug = m.cat;

-- 4) Nouvelles catégories (fréquentes au Burkina)
create temp table _new(typ text, name text, ord int) on commit drop;
insert into _new values
  ('mode-femme','Robes',1),('mode-femme','Ensembles et pagnes cousus',2),('mode-femme','Foulards et voiles',3),
  ('mode-homme','Chemises et t-shirts',1),('mode-homme','Pantalons et jeans',2),('mode-homme','Boubous et tenues',3),
  ('chaussures-et-sacs','Sandales et tongs',1),('chaussures-et-sacs','Baskets',2),('chaussures-et-sacs','Sacs à main',3),('chaussures-et-sacs','Sacs à dos et valises',4),
  ('sous-vetements-et-lingerie','Lingerie femme',1),('sous-vetements-et-lingerie','Sous-vêtements homme',2),('sous-vetements-et-lingerie','Chaussettes',3),('sous-vetements-et-lingerie','Pyjamas et nuisettes',4),
  ('bijoux-et-accessoires','Colliers et bracelets',1),('bijoux-et-accessoires','Boucles d''oreilles',2),
  ('telephones-et-accessoires','Coques et protections',1),('telephones-et-accessoires','Powerbanks',2),('telephones-et-accessoires','Accessoires téléphone',3),
  ('meubles-et-literie','Canapés et salons',1),
  ('linge-de-maison','Draps et couvertures',1),('linge-de-maison','Serviettes',2),('linge-de-maison','Moustiquaires',3),('linge-de-maison','Nattes et tapis de prière',4),
  ('maison-meubles-et-decoration','Seaux, bassines et plastiques',1),('maison-meubles-et-decoration','Gaz et réchauds',2),('maison-meubles-et-decoration','Marmites et casseroles',3),('maison-meubles-et-decoration','Décoration murale',4),
  ('mode-et-habillement','Couture et mercerie',1),('mode-et-habillement','Bazin et brodé',2),
  ('energie-solaire-et-electricite','Piles et torches',1),
  ('beaute-hygiene-et-soins','Beurre de karité',1),('beaute-hygiene-et-soins','Hygiène féminine',2),('beaute-hygiene-et-soins','Déodorants',3),
  ('auto-moto-et-mobilite','Pièces moto',1),('auto-moto-et-mobilite','Accessoires moto',2),
  ('cadeaux-fetes-et-evenements','Articles religieux',1),
  ('epicerie-et-alimentation','Fonio',1),('epicerie-et-alimentation','Niébé et légumineuses',2),('epicerie-et-alimentation','Arachides et noix de cajou',3),('epicerie-et-alimentation','Soumbala et condiments locaux',4),('epicerie-et-alimentation','Café, thé et lait',5),('epicerie-et-alimentation','Biscuits et snacks',6),('epicerie-et-alimentation','Sucre et sel',7),
  ('artisanat-et-produits-locaux','Beurre de karité artisanal',1);
insert into public.categories (category_type_id, name, slug, is_active, sort_order)
select t.id, n.name,
       t.slug || '--' || trim(both '-' from regexp_replace(lower(translate(n.name,'àâäéèêëîïôöùûüçœÀÉÈ'' ,','aaaeeeeiioouuucoAEE---')),'[^a-z0-9]+','-','g')),
       true, 100 + n.ord
from _new n join public.category_types t on t.slug = n.typ
on conflict (slug) do nothing;

-- 5) Doublons : produits déplacés, doublon désactivé (rien n'est supprimé)
create temp table _dup(old_slug text, keep_slug text) on commit drop;
insert into _dup values
  ('agriculture-elevage-et-peche--aliments-animaux','animaux-et-accessoires--aliments-pour-animaux'),
  ('mode-et-habillement--vetements-enfant-et-bebe','bebe-enfants-et-maternite--vetements-bebe'),
  ('sports-loisirs-et-plein-air--peche-de-loisir','agriculture-elevage-et-peche--peche');
update public.products p set category_id = k.id
from _dup d join public.categories o on o.slug = d.old_slug join public.categories k on k.slug = d.keep_slug
where p.category_id = o.id;
update public.categories c set is_active = false, updated_at = now()
from _dup d where c.slug = d.old_slug;

-- 6) Même nom, deux sens : « Balances » (santé) devient « Pèse-personnes »
update public.categories set name = 'Pèse-personnes', updated_at = now()
where slug = 'sante-et-parapharmacie--balances';
