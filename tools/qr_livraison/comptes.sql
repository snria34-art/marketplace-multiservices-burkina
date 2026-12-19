-- BASE LOCALE DE CAPTURES UNIQUEMENT : cliente et livreur fictifs.
update public.profiles
   set first_name = 'Awa', last_name = 'Démo', display_name = 'Awa (cliente démo)',
       phone = '+22600000001', status = 'ACTIVE'
 where id = (select id from auth.users where email = 'awa.demo@marketplace.test');
insert into public.delivery_addresses(customer_id, label, recipient_name, phone, address_line, city, latitude, longitude, is_default)
select (select id from auth.users where email = 'awa.demo@marketplace.test'), 'Maison', 'Awa Démo', '+22600000001',
       'Secteur 15, près du marché (adresse fictive)', 'Ouagadougou', 12.3714, -1.5197, true
where not exists (select 1 from public.delivery_addresses
                  where customer_id = (select id from auth.users where email = 'awa.demo@marketplace.test'));
update public.profiles
   set first_name = 'Issa', last_name = 'Démo', display_name = 'Issa (livreur démo)', status = 'ACTIVE'
 where id = (select id from auth.users where email = 'livreur.demo@marketplace.test');
insert into public.user_roles(user_id, role)
select id, 'COURIER' from auth.users where email = 'livreur.demo@marketplace.test'
on conflict do nothing;
