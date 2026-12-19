-- BASE LOCALE DE CAPTURES UNIQUEMENT (GitHub Actions). Jamais sur la base hébergée.
-- Trois comptes fictifs : une cliente, une vendeuse (boutiques de démo), une admin.
update public.profiles p
   set status = 'ACTIVE',
       first_name = split_part(u.raw_user_meta_data->>'display_name', ' ', 1),
       display_name = u.raw_user_meta_data->>'display_name'
  from auth.users u
 where u.id = p.id and u.email like '%.demo@marketplace.test';

-- La vendeuse prend le compte vendeur de démo (et donc ses boutiques).
update public.sellers
   set user_id = (select id from auth.users where email = 'fatou.demo@marketplace.test')
 where id = 'de300000-0000-4000-8000-000000000002';
insert into public.user_roles(user_id, role)
select id, 'SELLER' from auth.users where email = 'fatou.demo@marketplace.test'
on conflict do nothing;

-- Administratrice
insert into public.admin_roles(name, description)
values ('OWNER', 'Propriétaire (démo locale)') on conflict (name) do nothing;
insert into public.admin_users(user_id, admin_role_id, active)
select u.id, r.id, true from auth.users u, public.admin_roles r
 where u.email = 'admin.demo@marketplace.test' and r.name = 'OWNER'
on conflict (user_id) do nothing;

-- Adresse de livraison fictive de la cliente
insert into public.delivery_addresses(customer_id, label, recipient_name, phone, address_line, city, latitude, longitude, is_default)
select u.id, 'Maison', 'Awa Démo', '+22600000001', 'Secteur 15, près du marché (adresse fictive)', 'Ouagadougou', 12.3714, -1.5197, true
  from auth.users u where u.email = 'awa.demo@marketplace.test'
   and not exists (select 1 from public.delivery_addresses d where d.customer_id = u.id);

select email, (select status from public.profiles where id = u.id) from auth.users u where email like '%.demo@marketplace.test';
