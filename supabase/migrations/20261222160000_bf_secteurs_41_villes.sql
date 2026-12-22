-- Secteurs des communes urbaines qui n'en avaient pas encore.
-- 41 villes, 264 secteurs, noms génériques « Secteur n » comme pour les 7 villes déjà faites.
-- Source : MATD, Annuaire statistique de l'administration du territoire,
-- tableau « Liste des villages et des secteurs par département », éditions 2019 et 2024
-- (les deux éditions donnent les mêmes nombres là où les deux sont lisibles ;
-- Batié, Dano, Diébougou, Gorom-Gorom et Sebba : édition 2019 seulement,
-- Gorom-Gorom aussi confirmé par Wikipédia).
-- Pama n'est pas ajoutée : l'annuaire ne lui donne aucun secteur, une autre source en donne 4.
-- Les secteurs déjà enregistrés (Ouagadougou, Bobo-Dioulasso, Koudougou, Ouahigouya,
-- Gaoua, Dédougou, Fada N'Gourma) et les adresses ne sont pas modifiés.
-- Une ville qui a déjà des secteurs est ignorée, donc la migration peut être rejouée sans doublon.

insert into public.bf_sectors (commune_id, number, name)
select c.id, n, 'Secteur ' || n
from (values
  ('Banfora', 15),
  ('Batié', 5),
  ('Bittou', 5),
  ('Bogandé', 6),
  ('Boromo', 4),
  ('Boulsa', 6),
  ('Boussé', 5),
  ('Dano', 7),
  ('Diapaga', 6),
  ('Diébougou', 7),
  ('Djibo', 9),
  ('Dori', 8),
  ('Garango', 7),
  ('Gayéri', 5),
  ('Gorom-Gorom', 5),
  ('Gourcy', 5),
  ('Houndé', 5),
  ('Kaya', 7),
  ('Kombissiri', 5),
  ('Kongoussi', 7),
  ('Koupéla', 5),
  ('Léo', 10),
  ('Manga', 5),
  ('Niangoloko', 9),
  ('Nouna', 7),
  ('Orodara', 7),
  ('Ouargaye', 5),
  ('Pô', 8),
  ('Pouytenga', 5),
  ('Réo', 9),
  ('Sapouy', 5),
  ('Sebba', 5),
  ('Sindou', 5),
  ('Solenzo', 4),
  ('Tenkodogo', 6),
  ('Titao', 7),
  ('Toma', 8),
  ('Tougan', 7),
  ('Yako', 7),
  ('Ziniaré', 5),
  ('Zorgho', 6)
) as v(commune, nb)
join public.bf_communes c on c.name = v.commune and c.kind like 'URBAINE%'
cross join lateral generate_series(1, v.nb) as n
where not exists (select 1 from public.bf_sectors s where s.commune_id = c.id);

do $$
declare missing text;
begin
  select string_agg(v.commune, ', ') into missing
  from (values
  ('Banfora', 15),
  ('Batié', 5),
  ('Bittou', 5),
  ('Bogandé', 6),
  ('Boromo', 4),
  ('Boulsa', 6),
  ('Boussé', 5),
  ('Dano', 7),
  ('Diapaga', 6),
  ('Diébougou', 7),
  ('Djibo', 9),
  ('Dori', 8),
  ('Garango', 7),
  ('Gayéri', 5),
  ('Gorom-Gorom', 5),
  ('Gourcy', 5),
  ('Houndé', 5),
  ('Kaya', 7),
  ('Kombissiri', 5),
  ('Kongoussi', 7),
  ('Koupéla', 5),
  ('Léo', 10),
  ('Manga', 5),
  ('Niangoloko', 9),
  ('Nouna', 7),
  ('Orodara', 7),
  ('Ouargaye', 5),
  ('Pô', 8),
  ('Pouytenga', 5),
  ('Réo', 9),
  ('Sapouy', 5),
  ('Sebba', 5),
  ('Sindou', 5),
  ('Solenzo', 4),
  ('Tenkodogo', 6),
  ('Titao', 7),
  ('Toma', 8),
  ('Tougan', 7),
  ('Yako', 7),
  ('Ziniaré', 5),
  ('Zorgho', 6)
  ) as v(commune, nb)
  where not exists (
    select 1 from public.bf_communes c where c.name = v.commune and c.kind like 'URBAINE%'
  );
  if missing is not null then
    raise exception 'communes urbaines introuvables : %', missing;
  end if;
end $$;
