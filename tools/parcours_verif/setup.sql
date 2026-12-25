-- BASE LOCALE DE TEST UNIQUEMENT (GitHub Actions). Jamais sur la base hébergée.
set search_path = public, extensions;
-- Comptes fictifs : 2 clientes, 1 vendeur (propriétaire des boutiques de démo), 1 livreur.
\set ON_ERROR_STOP on
update public.profiles p set first_name = split_part(u.raw_user_meta_data->>'display_name',' ',1),
       last_name = 'Démo', display_name = u.raw_user_meta_data->>'display_name',
       phone = case u.email when 'awa.demo@marketplace.test' then '+22600000001'
                            when 'fatou.demo@marketplace.test' then '+22600000002'
                            when 'vendeur.demo@marketplace.test' then '+22600000003'
                            else '+22600000004' end,
       status = 'ACTIVE'
  from auth.users u where u.id = p.id and u.email like '%.demo@marketplace.test';

insert into public.delivery_addresses(customer_id, label, recipient_name, phone, address_line, city, latitude, longitude, is_default)
select u.id, 'Maison', p.display_name, p.phone, 'Secteur 15, près du marché (adresse fictive)', 'Ouagadougou', 12.3714, -1.5197, true
  from auth.users u join public.profiles p on p.id = u.id
 where u.email in ('awa.demo@marketplace.test','fatou.demo@marketplace.test')
   and not exists (select 1 from public.delivery_addresses a where a.customer_id = u.id);

-- Le vendeur de démo (connexion impossible) est remplacé par un compte de test.
update public.sellers set user_id = (select id from auth.users where email = 'vendeur.demo@marketplace.test')
 where id = 'de300000-0000-4000-8000-000000000002';
insert into public.user_roles(user_id, role)
select id, 'SELLER' from auth.users where email = 'vendeur.demo@marketplace.test' on conflict do nothing;
insert into public.user_roles(user_id, role)
select id, 'COURIER' from auth.users where email = 'livreur.demo@marketplace.test' on conflict do nothing;

-- Boutiques placées à Ouagadougou ; restaurants ouverts toute la journée.
update public.shops set location = st_setsrid(st_makepoint(-1.5247, 12.3686), 4326)::geography
 where seller_id = 'de300000-0000-4000-8000-000000000002' and location is null;
update public.restaurant_profiles set opens_at = '00:00', closes_at = '23:59'
 where shop_id in (select id from public.shops where seller_id = 'de300000-0000-4000-8000-000000000002');

select u.email, array_agg(r.role) from auth.users u left join public.user_roles r on r.user_id = u.id
 where u.email like '%.demo@marketplace.test' group by u.email;
