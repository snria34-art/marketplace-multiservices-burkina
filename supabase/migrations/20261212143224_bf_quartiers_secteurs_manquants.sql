-- Quartiers par commune et secteurs manquants.
-- Quartiers : Ouagadougou, 80 quartiers (loi 2009-066 via un article de 2017, à vérifier).
-- Secteurs : Koudougou 10, Ouahigouya 15, Gaoua 8, Dédougou 6, Fada N'Gourma 11
-- (nombres trouvés dans des sources publiques, à confirmer ; noms génériques « Secteur n »).
-- Les 55 secteurs de Ouagadougou et les 33 de Bobo-Dioulasso ne sont pas modifiés,
-- et les adresses déjà enregistrées non plus.

create table public.bf_quartiers (
  id integer generated always as identity primary key,
  commune_id integer not null references public.bf_communes(id),
  name text not null check (length(trim(name)) > 0),
  arrondissement text,
  source text not null,
  unique (commune_id, name, arrondissement)
);
create index bf_quartiers_commune_idx on public.bf_quartiers(commune_id);
alter table public.bf_quartiers enable row level security;
create policy bf_quartiers_read on public.bf_quartiers for select to anon, authenticated using (true);
create policy bf_quartiers_admin on public.bf_quartiers for all to authenticated using (private.is_admin()) with check (private.is_admin());

insert into public.bf_quartiers (commune_id, name, arrondissement, source)
select c.id, q.name, q.arr, 'Loi 2009-066 via WakatSéra (2017), à vérifier'
from public.bf_communes c
cross join (values
  ('Bilbalogo', 'n°1'), ('Saint Léon', 'n°1'), ('Zangouettin', 'n°1'), ('Tiedpalogo', 'n°1'), ('Koulouba', 'n°1'), ('Kamsonghin', 'n°1'), ('Samandin', 'n°1'), ('Gounghin Sud', 'n°1'), ('Gandin', 'n°1'), ('Kouritenga', 'n°1'), ('Mankougoudou', 'n°1'),
  ('Paspanga', 'n°2'), ('Ouidi', 'n°2'), ('Larlé', 'n°2'), ('Kologh Naba', 'n°2'), ('Dapoya 2', 'n°2'), ('Nemnin', 'n°2'), ('Niogsin', 'n°2'), ('Hamdalaye', 'n°2'), ('Gounghin Nord', 'n°2'), ('Baoghin', 'n°2'),
  ('Camp militaire', 'n°3'), ('Naababpougo', 'n°3'), ('Kienbaoghin', 'n°3'), ('Zongo', 'n°3'), ('Koumdayonré', 'n°3'), ('Nonsin', 'n°3'), ('Rimkièta', 'n°3'), ('Tampouy', 'n°3'), ('Kilwin', 'n°3'),
  ('Tanghin', 'n°4'), ('Sambin barrage', 'n°4'), ('Somgandé', 'n°4'), ('Zone industrielle', 'n°4'), ('Nioko 2', 'n°4'), ('Bendogo', 'n°4'), ('Toukin', 'n°4'),
  ('Zogona', 'n°5'), ('Wemtenga', 'n°5'), ('Dagnoën', 'n°5'), ('Ronsin', 'n°5'), ('Kalgondin', 'n°5'),
  ('Cissin', 'n°6'), ('Kouritenga', 'n°6'), ('Pissy', 'n°6'),
  ('Nagrin', 'n°7'), ('Yaoghin', 'n°7'), ('Sandogo', 'n°7'), ('Kankasin', 'n°7'), ('Boassa', 'n°7'),
  ('Zaghtouli', 'n°8'), ('Zongo Nabitenga', 'n°8'), ('Sogpèlcé', 'n°8'), ('Bissighin', 'n°8'), ('Bassinko', 'n°8'), ('Dar-es-Salam', 'n°8'), ('Silmiougou', 'n°8'), ('Gantin', 'n°8'),
  ('Bangpooré', 'n°9'), ('Larlé Wéogo', 'n°9'), ('Marcoussis', 'n°9'), ('Silmiyiri', 'n°9'), ('Wob Riguéré', 'n°9'), ('Ouapassi', 'n°9'),
  ('Kossodo', 'n°10'), ('Wayalghin', 'n°10'), ('Godin', 'n°10'), ('Nioko 1', 'n°10'), ('Dassosgho', 'n°10'), ('Taabtenga', 'n°10'),
  ('Dassasgo', 'n°11'), ('Yemtenga', 'n°11'), ('Karpala', 'n°11'), ('Balkuy', 'n°11'), ('Lanoayiri', 'n°11'), ('Dayongo', 'n°11'), ('Ouidtenga', 'n°11'),
  ('Patte d''oie', 'n°12'), ('Ouaga 2000', 'n°12'), ('Trame d''accueil de Ouaga 2000', 'n°12')
) as q(name, arr)
where c.name = 'Ouagadougou';

insert into public.bf_sectors (commune_id, number, name)
select c.id, n, 'Secteur ' || n from public.bf_communes c cross join generate_series(1, 10) as n
where c.name = 'Koudougou' and not exists (select 1 from public.bf_sectors s where s.commune_id = c.id);

insert into public.bf_sectors (commune_id, number, name)
select c.id, n, 'Secteur ' || n from public.bf_communes c cross join generate_series(1, 15) as n
where c.name = 'Ouahigouya' and not exists (select 1 from public.bf_sectors s where s.commune_id = c.id);

insert into public.bf_sectors (commune_id, number, name)
select c.id, n, 'Secteur ' || n from public.bf_communes c cross join generate_series(1, 8) as n
where c.name = 'Gaoua' and not exists (select 1 from public.bf_sectors s where s.commune_id = c.id);

insert into public.bf_sectors (commune_id, number, name)
select c.id, n, 'Secteur ' || n from public.bf_communes c cross join generate_series(1, 6) as n
where c.name = 'Dédougou' and not exists (select 1 from public.bf_sectors s where s.commune_id = c.id);

insert into public.bf_sectors (commune_id, number, name)
select c.id, n, 'Secteur ' || n from public.bf_communes c cross join generate_series(1, 11) as n
where c.name = 'Fada N''Gourma' and not exists (select 1 from public.bf_sectors s where s.commune_id = c.id);
