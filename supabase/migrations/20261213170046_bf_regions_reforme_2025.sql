-- Réforme administrative du 2 juillet 2025 : 13 à 17 régions, 45 à 47 provinces.
-- Déjà appliquée en production sous la version 20261213170046 (projet piojnvhpqbyvaijzhatm).
-- Aucune commune, aucun secteur, aucun quartier et aucune adresse n'est modifié.
-- Les communes de Tapoa et de Soum restent rattachées aux provinces Gobnangou et Djelgodji
-- jusqu'à validation. À confirmer : orthographe Kuilsé (Sidwaya) ou Koulsé (UK factfile),
-- et province de Kadiogo comptée comme la 47e.

update public.bf_regions set name = 'Kadiogo', capital = 'Ouagadougou' where id = 1;
update public.bf_regions set name = 'Oubri', capital = 'Ziniaré' where id = 2;
update public.bf_regions set name = 'Kuilsé', capital = 'Kaya' where id = 3;
update public.bf_regions set name = 'Yaadga', capital = 'Ouahigouya' where id = 4;
update public.bf_regions set name = 'Liptako', capital = 'Dori' where id = 5;
update public.bf_regions set name = 'Goulmou', capital = 'Fada N''Gourma' where id = 6;
update public.bf_regions set name = 'Nakambé', capital = 'Tenkodogo' where id = 7;
update public.bf_regions set name = 'Nazinon', capital = 'Manga' where id = 8;
update public.bf_regions set name = 'Nando', capital = 'Koudougou' where id = 9;
update public.bf_regions set name = 'Guiriko', capital = 'Bobo-Dioulasso' where id = 10;
update public.bf_regions set name = 'Bankui', capital = 'Dédougou' where id = 11;
update public.bf_regions set name = 'Tannounyan', capital = 'Banfora' where id = 12;
update public.bf_regions set name = 'Djôrô', capital = 'Gaoua' where id = 13;
insert into public.bf_regions (id, name, capital) values (14, 'Soum', 'Djibo'), (15, 'Sirba', 'Bogandé'), (16, 'Tapoa', 'Diapaga'), (17, 'Sourou', 'Tougan');
update public.bf_provinces p set name = v.nom, region_id = v.reg from (values (1,'Kadiogo',1),(2,'Ganzourgou',2),(3,'Kourwéogo',2),(4,'Bassitenga',2),(5,'Bam',3),(6,'Namentenga',3),(7,'Sandbondtenga',3),(8,'Lorum',4),(9,'Passoré',4),(10,'Yatenga',4),(11,'Zondoma',4),(12,'Oudalan',5),(13,'Séno',5),(14,'Djelgodji',14),(15,'Yagha',5),(16,'Gnagna',15),(17,'Gourma',6),(18,'Komondjari',15),(19,'Kompienga',6),(20,'Gobnangou',16),(21,'Boulgou',7),(22,'Koulpelogo',7),(23,'Kourittenga',7),(24,'Bazèga',8),(25,'Nahouri',8),(26,'Zoundwéogo',8),(27,'Boulkiemdé',9),(28,'Sanguié',9),(29,'Sissili',9),(30,'Ziro',9),(31,'Houet',10),(32,'Kénédougou',10),(33,'Tuy',10),(34,'Balé',11),(35,'Banwa',11),(36,'Koosin',17),(37,'Mouhoun',11),(38,'Nayala',17),(39,'Sourou',17),(40,'Comoé',12),(41,'Léraba',12),(42,'Bougouriba',13),(43,'Ioba',13),(44,'Noumbiel',13),(45,'Poni',13)) as v(id, nom, reg) where p.id = v.id;
insert into public.bf_provinces (id, region_id, name) values (46, 16, 'Dyamongou'), (47, 14, 'Karo-Peli');
