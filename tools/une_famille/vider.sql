-- BASE LOCALE DE CAPTURES UNIQUEMENT : la boutique démo n'a pas encore de famille.
update public.profiles set status = 'ACTIVE'::public.account_status
 where id = '10000000-0000-4000-8000-000000000002';
delete from public.shop_categories
 where shop_id in (select sh.id from public.shops sh join public.sellers s on s.id = sh.seller_id
                   where s.user_id = '10000000-0000-4000-8000-000000000002');
update public.shops set product_family_id = null
 where seller_id in (select id from public.sellers where user_id = '10000000-0000-4000-8000-000000000002');
-- Connexion par mot de passe du compte démo (colonnes de jetons non nulles).
update auth.users
   set confirmation_token = coalesce(confirmation_token, ''),
       recovery_token = coalesce(recovery_token, ''),
       email_change_token_new = coalesce(email_change_token_new, ''),
       email_change = coalesce(email_change, ''),
       email_change_token_current = coalesce(email_change_token_current, ''),
       phone_change = coalesce(phone_change, ''),
       phone_change_token = coalesce(phone_change_token, ''),
       reauthentication_token = coalesce(reauthentication_token, '')
 where email = 'demo.seller@marketplace.test';
