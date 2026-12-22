-- Secteurs ajoutés aux 41 communes urbaines qui n'en avaient pas.
begin;
select plan(8);

select is(
  (select count(*)::integer from (values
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
  join public.bf_communes c on c.name = v.commune and c.kind like 'URBAINE%'),
  41,
  'the 41 cities exist once each as urban communes'
);

select is(
  (select count(*)::integer from (values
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
  where (select count(*) from public.bf_sectors s where s.commune_id = c.id) <> v.nb),
  0,
  'each city has exactly the expected number of sectors'
);

select is(
  (select count(*)::integer from (values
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
  join public.bf_sectors s on s.commune_id = c.id
  where s.number not between 1 and v.nb or s.name <> 'Secteur ' || s.number),
  0,
  'sectors are numbered 1 to n and named Secteur n'
);

select results_eq(
  $$select c.name, count(s.id)::integer from public.bf_communes c
    join public.bf_sectors s on s.commune_id = c.id
    where c.name in ('Ouagadougou','Bobo-Dioulasso','Koudougou','Ouahigouya','Gaoua','Dédougou','Fada N''Gourma')
    group by c.name order by c.name$$,
  $$values ('Bobo-Dioulasso', 33), ('Dédougou', 6), ('Fada N''Gourma', 11), ('Gaoua', 8),
           ('Koudougou', 10), ('Ouagadougou', 55), ('Ouahigouya', 15)$$,
  'the 7 cities that already had sectors are unchanged'
);

select is(
  (select count(*)::integer from public.bf_sectors s join public.bf_communes c on c.id = s.commune_id where c.name = 'Pama'),
  0,
  'Pama is left without sectors until its number is confirmed'
);

select is(
  (select count(*)::integer from public.bf_sectors s join public.bf_communes c on c.id = s.commune_id where c.kind not like 'URBAINE%'),
  0,
  'no rural commune gets sectors'
);

select is(
  (select count(*)::integer from public.bf_sectors),
  402,
  'total is the 138 earlier sectors plus the 264 new ones'
);

select ok(
  exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'bf_sectors'
          and policyname = 'bf_sectors_read' and cmd = 'SELECT' and 'anon' = any(roles) and qual = 'true'),
  'the new sectors stay readable by visitors through the existing read rule'
);

select * from finish();
rollback;
