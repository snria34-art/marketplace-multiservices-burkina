-- BASE LOCALE DE CAPTURES UNIQUEMENT : le fournisseur de démonstration (3 boutiques
-- vérifiées du catalogue de démo) est rattaché à un compte qui peut se connecter.
\set ON_ERROR_STOP off
update public.sellers
   set user_id = (select id from auth.users where email = 'vendeur.demo@marketplace.test'),
       verification_status = 'VERIFIED'
 where id = 'de300000-0000-4000-8000-000000000002';
insert into public.user_roles(user_id, role)
select id, 'SELLER' from auth.users where email = 'vendeur.demo@marketplace.test'
on conflict do nothing;
update public.profiles
   set first_name = 'Moussa', last_name = 'Démo', display_name = 'Moussa (fournisseur démo)', status = 'ACTIVE'
 where id = (select id from auth.users where email = 'vendeur.demo@marketplace.test');
select s.id, s.user_id, (select count(*) from public.shops where seller_id = s.id) boutiques
  from public.sellers s where s.id = 'de300000-0000-4000-8000-000000000002';
