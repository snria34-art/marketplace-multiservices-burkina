-- Géographie du Burkina Faso (13 régions, 45 provinces, 351 communes, secteurs de
-- Ouagadougou et Bobo-Dioulasso), fiche figée des articles de commande,
-- contact du livreur pour l'acheteur, champs d'adresse détaillés.

create table public.bf_regions (
  id smallint primary key,
  name text not null unique,
  capital text not null
);
create table public.bf_provinces (
  id smallint primary key,
  region_id smallint not null references public.bf_regions(id),
  name text not null unique
);
create table public.bf_communes (
  id integer generated always as identity primary key,
  province_id smallint not null references public.bf_provinces(id),
  name text not null,
  kind text not null check (kind in ('URBAINE','RURALE','URBAINE_STATUT_PARTICULIER')),
  unique (province_id, name)
);
create table public.bf_sectors (
  id integer generated always as identity primary key,
  commune_id integer not null references public.bf_communes(id),
  number integer not null check (number > 0),
  name text not null,
  unique (commune_id, number)
);
create index bf_provinces_region_idx on public.bf_provinces(region_id);
create index bf_communes_province_idx on public.bf_communes(province_id);
create index bf_sectors_commune_idx on public.bf_sectors(commune_id);

alter table public.bf_regions enable row level security;
alter table public.bf_provinces enable row level security;
alter table public.bf_communes enable row level security;
alter table public.bf_sectors enable row level security;

create policy bf_regions_read on public.bf_regions for select to anon, authenticated using (true);
create policy bf_provinces_read on public.bf_provinces for select to anon, authenticated using (true);
create policy bf_communes_read on public.bf_communes for select to anon, authenticated using (true);
create policy bf_sectors_read on public.bf_sectors for select to anon, authenticated using (true);
create policy bf_regions_admin on public.bf_regions for all to authenticated using (private.is_admin()) with check (private.is_admin());
create policy bf_provinces_admin on public.bf_provinces for all to authenticated using (private.is_admin()) with check (private.is_admin());
create policy bf_communes_admin on public.bf_communes for all to authenticated using (private.is_admin()) with check (private.is_admin());
create policy bf_sectors_admin on public.bf_sectors for all to authenticated using (private.is_admin()) with check (private.is_admin());

insert into public.bf_regions(id,name,capital)
select ord, split_part(v,'|',1), split_part(v,'|',2) from unnest(array[
'Centre|Ouagadougou','Plateau-Central|Ziniaré','Centre-Nord|Kaya','Nord|Ouahigouya','Sahel|Dori','Est|Fada N''Gourma','Centre-Est|Tenkodogo','Centre-Sud|Manga','Centre-Ouest|Koudougou','Hauts-Bassins|Bobo-Dioulasso','Boucle du Mouhoun|Dédougou','Cascades|Banfora','Sud-Ouest|Gaoua'
]) with ordinality as t(v,ord);

-- province = 'Région|Province|Commune/Type;Commune/Type;...' (U urbaine, R rurale, S statut particulier)
create temp table _geo(v text) on commit drop;
insert into _geo values
('Centre|Kadiogo|Komki-Ipala/R;Komsilga/R;Koubri/R;Ouagadougou/S;Pabré/R;Saaba/R;Tanghin-Dassouri/R'),
('Plateau-Central|Ganzourgou|Boudry/R;Kogho/R;Méguet/R;Mogtédo/R;Salogo/R;Zam/R;Zorgho/U;Zoungou/R'),
('Plateau-Central|Kourwéogo|Boussé/U;Laye/R;Niou/R;Sourgoubila/R;Toéghin/R'),
('Plateau-Central|Oubritenga|Absouya/R;Dapélogo/R;Loumbila/R;Nagréongo/R;Ourgou-Manéga/R;Ziniaré/U;Zitenga/R'),
('Centre-Nord|Bam|Bourzanga/R;Guibaré/R;Kongoussi/U;Nasséré/R;Rollo/R;Rouko/R;Sabcé/R;Tikaré/R;Zimtenga/R'),
('Centre-Nord|Namentenga|Boala/R;Boulsa/U;Bouroum/R;Dargo/R;Nagbingou/R;Tougouri/R;Yalgo/R;Zéguédéguin/R'),
('Centre-Nord|Sanmatenga|Barsalogho/R;Boussouma/R;Dablo/R;Kaya/U;Korsimoro/R;Mané/R;Namsiguia/R;Pensa/R;Pibaoré/R;Pissila/R;Ziga/R'),
('Nord|Loroum|Banh/R;Ouindigui/R;Sollé/R;Titao/U'),
('Nord|Passoré|Arbollé/R;Bagaré/R;Bokin/R;Gomponsom/R;Kirsi/R;Lâ-Todin/R;Pilimpikou/R;Samba/R;Yako/U'),
('Nord|Yatenga|Barga/R;Kaïn/R;Kalsaka/R;Kossouka/R;Koumbri/R;Namissiguima/R;Ouahigouya/U;Oula/R;Rambo/R;Séguénéga/R;Tangaye/R;Thiou/R;Zogoré/R'),
('Nord|Zondoma|Bassi/R;Boussou/R;Gourcy/U;Léba/R;Tougo/R'),
('Sahel|Oudalan|Déou/R;Gorom-Gorom/U;Markoye/R;Oursi/R;Tin-Akoff/R'),
('Sahel|Séno|Bani/R;Dori/U;Falagountou/R;Gorgadji/R;Sampelga/R;Seytenga/R'),
('Sahel|Soum|Arbinda/R;Baraboulé/R;Diguel/R;Djibo/U;Kelbo/R;Koutougou/R;Nassoumbou/R;Pobé-Mengao/R;Tongomayel/R'),
('Sahel|Yagha|Boundoré/R;Mansila/R;Sebba/U;Solhan/R;Tankougounadié/R;Titabé/R'),
('Est|Gnagna|Bilanga/R;Bogandé/U;Coalla/R;Liptougou/R;Manni/R;Piéla/R;Thion/R'),
('Est|Gourma|Diabo/R;Diapangou/R;Fada N''Gourma/U;Matiacoali/R;Tibga/R;Yamba/R'),
('Est|Komondjari|Bartiébougou/R;Foutouri/R;Gayéri/U'),
('Est|Kompienga|Kompienga/R;Madjoari/R;Pama/U'),
('Est|Tapoa|Botou/R;Diapaga/U;Kantchari/R;Logobou/R;Namounou/R;Partiaga/R;Tambaga/R;Tansarga/R'),
('Centre-Est|Boulgou|Bagré/R;Bané/R;Béguédo/R;Bissiga/R;Bittou/U;Boussouma/R;Garango/U;Komtoèga/R;Niaogho/R;Tenkodogo/U;Zabré/R;Zoaga/R;Zonsé/R'),
('Centre-Est|Koulpélogo|Comin-Yanga/R;Dourtenga/R;Lalgaye/R;Ouargaye/U;Sangha/R;Soudougui/R;Yargatenga/R;Yondé/R'),
('Centre-Est|Kouritenga|Andemtenga/R;Baskouré/R;Dialgaye/R;Gounghin/R;Kando/R;Koupéla/U;Pouytenga/U;Tensobentenga/R;Yargo/R'),
('Centre-Sud|Bazèga|Doulougou/R;Gaongo/R;Ipelcé/R;Kayao/R;Kombissiri/U;Saponé/R;Toécé/R'),
('Centre-Sud|Nahouri|Guiaro/R;Pô/U;Tiébélé/R;Zecco/R;Ziou/R'),
('Centre-Sud|Zoundwéogo|Béré/R;Bindé/R;Gogo/R;Gomboussougou/R;Guiba/R;Manga/U;Nobéré/R'),
('Centre-Ouest|Boulkiemdé|Bingo/R;Imasgo/R;Kindi/R;Kokologho/R;Koudougou/U;Nanoro/R;Nandiala/R;Pella/R;Poa/R;Ramongo/R;Sabou/R;Siglé/R;Soaw/R;Sourgou/R;Thyou/R'),
('Centre-Ouest|Sanguié|Dassa/R;Didyr/R;Godyr/R;Kordié/R;Kyon/R;Pouni/R;Réo/U;Ténado/R;Zamo/R;Zawara/R'),
('Centre-Ouest|Sissili|Biéha/R;Boura/R;Léo/U;Nébiélianayou/R;Niabouri/R;Silly/R;Tô/R'),
('Centre-Ouest|Ziro|Bakata/R;Bougnounou/R;Cassou/R;Dalo/R;Gao/R;Sapouy/U'),
('Hauts-Bassins|Houet|Bama/R;Bobo-Dioulasso/S;Dandé/R;Faramana/R;Fô/R;Karangasso-Sambla/R;Karangasso-Vigué/R;Koundougou/R;Léna/R;Padéma/R;Péni/R;Satiri/R;Toussiana/R'),
('Hauts-Bassins|Kénédougou|Banzon/R;Djigouéra/R;Kangala/R;Kayan/R;Koloko/R;Kourinion/R;Kourouma/R;Morolaba/R;N''Dorola/R;Orodara/U;Samogohiri/R;Samorogouan/R;Sindo/R'),
('Hauts-Bassins|Tuy|Békuy/R;Béréba/R;Boni/R;Founzan/R;Houndé/U;Koti/R;Koumbia/R'),
('Boucle du Mouhoun|Balé|Bagassi/R;Bana/R;Boromo/U;Fara/R;Oury/R;Pâ/R;Pompoï/R;Poura/R;Siby/R;Yaho/R'),
('Boucle du Mouhoun|Banwa|Balavé/R;Kouka/R;Sami/R;Sanaba/R;Solenzo/U;Tansila/R'),
('Boucle du Mouhoun|Kossi|Barani/R;Bomborokui/R;Bourasso/R;Djibasso/R;Dokuy/R;Doumbala/R;Kombori/R;Madouba/R;Nouna/U;Sono/R'),
('Boucle du Mouhoun|Mouhoun|Bondokuy/R;Dédougou/U;Douroula/R;Kona/R;Ouarkoye/R;Safané/R;Tchériba/R'),
('Boucle du Mouhoun|Nayala|Gassan/R;Gossina/R;Kougny/R;Toma/U;Yaba/R;Yé/R'),
('Boucle du Mouhoun|Sourou|Di/R;Gomboro/R;Kassoum/R;Kiembara/R;Lanfièra/R;Lankoué/R;Toéni/R;Tougan/U'),
('Cascades|Comoé|Banfora/U;Bérégadougou/R;Mangodara/R;Moussodougou/R;Niangoloko/U;Ouo/R;Sidéradougou/R;Soubakaniédougou/R;Tiéfora/R'),
('Cascades|Léraba|Dakoro/R;Douna/R;Kankalaba/R;Loumana/R;Niankorodougou/R;Ouéléni/R;Sindou/U;Wolonkoto/R'),
('Sud-Ouest|Bougouriba|Bondigui/R;Diébougou/U;Dolo/R;Iolonioro/R;Tiankoura/R'),
('Sud-Ouest|Ioba|Dano/U;Dissin/R;Guéguéré/R;Koper/R;Niégo/R;Oronkua/R;Ouessa/R;Zambo/R'),
('Sud-Ouest|Noumbiel|Batié/U;Boussoukoula/R;Kpuéré/R;Legmoin/R;Midebdo/R'),
('Sud-Ouest|Poni|Bouroum-Bouroum/R;Bousséra/R;Djigoué/R;Gaoua/U;Gbomblora/R;Kampti/R;Loropéni/R;Malba/R;Nako/R;Périgban/R');

insert into public.bf_provinces(id,region_id,name)
select row_number() over (), (select id from public.bf_regions where name=split_part(v,'|',1)), split_part(v,'|',2) from _geo;

insert into public.bf_communes(province_id,name,kind)
select pr.id, split_part(c,'/',1),
  case split_part(c,'/',2) when 'S' then 'URBAINE_STATUT_PARTICULIER' when 'U' then 'URBAINE' else 'RURALE' end
from _geo g
join public.bf_provinces pr on pr.name = split_part(g.v,'|',2)
cross join lateral regexp_split_to_table(split_part(g.v,'|',3), ';') as c;

insert into public.bf_sectors(commune_id,number,name)
select c.id, n, 'Secteur '||n from public.bf_communes c, generate_series(1,55) n where c.name='Ouagadougou';
insert into public.bf_sectors(commune_id,number,name)
select c.id, n, 'Secteur '||n from public.bf_communes c, generate_series(1,33) n where c.name='Bobo-Dioulasso';

-- Adresses : région, province, secteur en plus de la ville (commune).
alter table public.delivery_addresses
  add column if not exists region text,
  add column if not exists province text,
  add column if not exists sector text;

-- Fiche figée de l'article au moment de l'achat (preuve en cas de litige).
alter table public.order_items
  add column if not exists product_image_path text,
  add column if not exists product_description text;

create or replace function private.snapshot_order_item()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.product_id is not null then
    if new.product_image_path is null then
      select pi.storage_path into new.product_image_path
      from public.product_images pi
      where pi.product_id = new.product_id
      order by pi.sort_order, pi.created_at
      limit 1;
    end if;
    if new.product_description is null then
      select left(p.description, 1000) into new.product_description
      from public.products p where p.id = new.product_id;
    end if;
  end if;
  return new;
end $$;

create trigger order_items_snapshot
before insert on public.order_items
for each row execute function private.snapshot_order_item();

update public.order_items oi
set product_image_path = (
      select pi.storage_path from public.product_images pi
      where pi.product_id = oi.product_id
      order by pi.sort_order, pi.created_at limit 1),
    product_description = (
      select left(p.description, 1000) from public.products p where p.id = oi.product_id)
where oi.product_id is not null
  and oi.product_image_path is null and oi.product_description is null;

-- Contact du livreur pour l'acheteur : seulement pendant la livraison de sa
-- propre commande. Le vendeur n'y a jamais accès.
create or replace function public.order_courier_contact(p_order_id uuid)
returns table (package_id uuid, courier_name text, courier_phone text, assignment_status text)
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.require_active_account();
  if not exists (
    select 1 from public.orders o
    where o.id = p_order_id and o.customer_id = auth.uid()
  ) then
    raise exception 'order_not_found';
  end if;
  return query
    select op.id,
           coalesce(nullif(pr.display_name, ''), nullif(pr.first_name, ''), 'Livreur'),
           pr.phone,
           da.status::text
    from public.order_groups og
    join public.order_packages op on op.order_group_id = og.id
    join public.delivery_assignments da on da.package_id = op.id
    join public.profiles pr on pr.id = da.courier_id
    where og.order_id = p_order_id
      and op.delivered_at is null
      and da.status::text in ('ASSIGNED','ACCEPTED','PICKED_UP','IN_TRANSIT');
end $$;

revoke all on function public.order_courier_contact(uuid) from public, anon;
grant execute on function public.order_courier_contact(uuid) to authenticated;
