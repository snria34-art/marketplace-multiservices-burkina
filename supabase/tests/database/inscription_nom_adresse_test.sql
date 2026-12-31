-- Inscription : prénom, nom et adresse du client (31 déc. 2026).
begin;
select plan(8);

-- Nouveau client avec prénom, nom et adresse saisis à l'inscription.
insert into auth.users (id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at, is_sso_user, is_anonymous)
values ('20000000-0000-4000-8000-0000000000c1', 'authenticated', 'authenticated', 'awa.inscription@marketplace.test',
  'x', now(), '{"provider":"email"}',
  '{"first_name":" Awa ","last_name":"Ouédraogo","address_city":"Bobo-Dioulasso","address_province":"Houet","address_region":"Hauts-Bassins","address_sector":"Secteur 12","address_line":"Derrière le marché","address_phone":"+22670123456"}',
  now(), now(), false, false);

select is(
  (select first_name || ' ' || last_name from public.profiles where id = '20000000-0000-4000-8000-0000000000c1'),
  'Awa Ouédraogo',
  'le prénom et le nom saisis vont dans le profil'
);

select is(
  (select display_name from public.profiles where id = '20000000-0000-4000-8000-0000000000c1'),
  null,
  'le nom affiché n''est plus l''e-mail'
);

select is(
  (select recipient_name || ' | ' || city || ' | ' || sector || ' | ' || address_line || ' | ' || phone || ' | ' || is_default::text
     from public.delivery_addresses where customer_id = '20000000-0000-4000-8000-0000000000c1'),
  'Awa Ouédraogo | Bobo-Dioulasso | Secteur 12 | Derrière le marché | +22670123456 | true',
  'l''adresse saisie devient l''adresse par défaut'
);

select ok(
  exists (select 1 from public.user_roles where user_id = '20000000-0000-4000-8000-0000000000c1' and role = 'CUSTOMER'),
  'le rôle client est toujours donné'
);

-- Sans adresse (inscription par téléphone) : compte créé, aucune adresse.
insert into auth.users (id, aud, role, phone, encrypted_password,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at, is_sso_user, is_anonymous)
values ('20000000-0000-4000-8000-0000000000c2', 'authenticated', 'authenticated', '22670999999',
  'x', '{"provider":"phone"}', '{"terms_version":"1"}', now(), now(), false, false);

select ok(
  exists (select 1 from public.profiles where id = '20000000-0000-4000-8000-0000000000c2')
  and not exists (select 1 from public.delivery_addresses where customer_id = '20000000-0000-4000-8000-0000000000c2'),
  'sans adresse saisie, le compte est créé sans adresse'
);

-- Un e-mail donné comme nom affiché est ignoré.
insert into auth.users (id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at, is_sso_user, is_anonymous)
values ('20000000-0000-4000-8000-0000000000c3', 'authenticated', 'authenticated', 'nom.mail@marketplace.test',
  'x', now(), '{"provider":"email"}', '{"display_name":"nom.mail@marketplace.test"}', now(), now(), false, false);

select is(
  (select display_name from public.profiles where id = '20000000-0000-4000-8000-0000000000c3'),
  null,
  'un e-mail n''est jamais pris comme nom affiché'
);

-- Un vrai nom affiché reste.
insert into auth.users (id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at, is_sso_user, is_anonymous)
values ('20000000-0000-4000-8000-0000000000c4', 'authenticated', 'authenticated', 'pseudo@marketplace.test',
  'x', now(), '{"provider":"email"}', '{"display_name":"Boutique Awa"}', now(), now(), false, false);

select is(
  (select display_name from public.profiles where id = '20000000-0000-4000-8000-0000000000c4'),
  'Boutique Awa',
  'un nom affiché choisi est gardé'
);

select ok(
  not has_function_privilege('anon', 'public.handle_new_user()', 'EXECUTE')
  and not has_function_privilege('authenticated', 'public.handle_new_user()', 'EXECUTE'),
  'la fonction de création de compte reste réservée au serveur'
);

select * from finish();
rollback;
