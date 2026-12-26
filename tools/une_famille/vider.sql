-- BASE LOCALE DE CAPTURES UNIQUEMENT : vendeuse fictive, boutique sans famille.
update public.profiles
   set first_name = 'Mariam', last_name = 'Démo', display_name = 'Mariam (vendeuse démo)', status = 'ACTIVE'
 where id = (select id from auth.users where email = 'vendeuse.demo@marketplace.test');
insert into public.user_roles(user_id, role)
select id, 'SELLER' from auth.users where email = 'vendeuse.demo@marketplace.test'
on conflict do nothing;
insert into public.sellers(user_id, business_name, verification_status)
select id, 'Cosmétiques Mariam (démo)', 'VERIFIED'::public.verification_status
from auth.users where email = 'vendeuse.demo@marketplace.test'
and not exists (select 1 from public.sellers s where s.user_id = auth.users.id);
insert into public.shops(seller_id, name, normalized_name, description, status, verification_status)
select s.id, 'Cosmétiques Mariam (démo)', 'cosmétiques mariam (démo)', 'Boutique fictive de démonstration',
       'ACTIVE'::public.shop_status, 'VERIFIED'::public.verification_status
from public.sellers s join auth.users u on u.id = s.user_id
where u.email = 'vendeuse.demo@marketplace.test'
on conflict (normalized_name) do nothing;
delete from public.shop_categories
 where shop_id in (select sh.id from public.shops sh join public.sellers s on s.id = sh.seller_id
                   join auth.users u on u.id = s.user_id where u.email = 'vendeuse.demo@marketplace.test');
update public.shops set product_family_id = null
 where seller_id in (select s.id from public.sellers s join auth.users u on u.id = s.user_id
                     where u.email = 'vendeuse.demo@marketplace.test');
