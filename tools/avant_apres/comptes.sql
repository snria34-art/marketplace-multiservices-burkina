-- BASE LOCALE DE CAPTURES UNIQUEMENT (GitHub Actions). Jamais sur la base hébergée.
-- Cliente, livreur et vendeur fictifs.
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
   set first_name = 'Issa', last_name = 'Démo', display_name = 'Issa (livreur démo)',
       phone = '+22600000002', status = 'ACTIVE'
 where id = (select id from auth.users where email = 'livreur.demo@marketplace.test');
insert into public.user_roles(user_id, role)
select id, 'COURIER' from auth.users where email = 'livreur.demo@marketplace.test'
on conflict do nothing;
-- Le vendeur de démonstration du catalogue peut se connecter (base locale seulement).
update auth.users
   set encrypted_password = extensions.crypt('DemoOnly-2026!', extensions.gen_salt('bf')),
       banned_until = null, email_confirmed_at = now()
 where id = 'de300000-0000-4000-8000-000000000001';
update public.profiles set status = 'ACTIVE' where id = 'de300000-0000-4000-8000-000000000001';
-- Colonnes de jetons vides (et non nulles) : sinon la connexion échoue
-- (« Database error querying schema ») pour un compte créé en SQL.
do $$
declare c text;
begin
  for c in select column_name from information_schema.columns
            where table_schema = 'auth' and table_name = 'users'
              and column_name in ('confirmation_token','recovery_token','email_change_token_new',
                                  'email_change_token_current','email_change','phone_change',
                                  'phone_change_token','reauthentication_token')
  loop
    execute format('update auth.users set %I = coalesce(%I, '''') where id = %L', c, c,
                   'de300000-0000-4000-8000-000000000001');
  end loop;
end $$;
