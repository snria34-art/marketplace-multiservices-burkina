-- BASE LOCALE DE CAPTURES UNIQUEMENT (GitHub Actions). Jamais sur la base hébergée.
-- Prépare un client de démonstration fictif pour photographier le parcours client.
update public.profiles
   set first_name = 'Awa', last_name = 'Démo', display_name = 'Awa (cliente démo)',
       phone = '+22600000001', status = 'ACTIVE'
 where id = (select id from auth.users where email = 'awa.demo@marketplace.test');

-- Adresse de livraison fictive (Ouagadougou)
insert into public.delivery_addresses(customer_id, label, recipient_name, phone, address_line, city, latitude, longitude, is_default)
select (select id from auth.users where email = 'awa.demo@marketplace.test'), 'Maison', 'Awa Démo', '+22600000001',
       'Secteur 15, près du marché (adresse fictive)', 'Ouagadougou', 12.3714, -1.5197, true
where not exists (select 1 from public.delivery_addresses where customer_id = (select id from auth.users where email = 'awa.demo@marketplace.test'));

select count(*) as produits_actifs from public.products where status = 'ACTIVE';
select count(*) as images_produits from public.product_images;
select count(*) as bannieres from public.home_banners;
