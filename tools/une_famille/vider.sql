-- BASE LOCALE DE CAPTURES UNIQUEMENT : la boutique démo n'a pas encore de famille.
update public.profiles set status = 'ACTIVE'::public.account_status
 where id = '10000000-0000-4000-8000-000000000002';
delete from public.shop_categories
 where shop_id in (select sh.id from public.shops sh join public.sellers s on s.id = sh.seller_id
                   where s.user_id = '10000000-0000-4000-8000-000000000002');
update public.shops set product_family_id = null
 where seller_id in (select id from public.sellers where user_id = '10000000-0000-4000-8000-000000000002');
