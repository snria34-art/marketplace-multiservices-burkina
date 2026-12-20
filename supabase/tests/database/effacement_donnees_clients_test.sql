begin;
select plan(9);

-- Client inactif depuis 7 mois (fictif), client actif et vendeur démo.
insert into auth.users (id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at, last_sign_in_at, is_sso_user, is_anonymous)
values ('20000000-0000-4000-8000-0000000000aa', 'authenticated', 'authenticated', 'inactif.test@marketplace.test',
  'x', now(), '{"provider":"email"}', '{"display_name":"Inactif Test"}',
  now() - interval '7 months', now(), now() - interval '7 months', false, false);
update public.profiles set first_name = 'Inactif', phone = '+22600000099'
 where id = '20000000-0000-4000-8000-0000000000aa';
insert into public.delivery_addresses(customer_id, label, recipient_name, phone, address_line, city, photo_paths)
values ('20000000-0000-4000-8000-0000000000aa', 'Maison', 'Inactif', '+22600000099', 'Adresse test', 'Ouagadougou',
        array['20000000-0000-4000-8000-0000000000aa/photo.jpg']);
update auth.users set last_sign_in_at = now() where id = '10000000-0000-4000-8000-000000000001';
update auth.users set created_at = now() - interval '2 years', last_sign_in_at = now() - interval '2 years'
 where id = '10000000-0000-4000-8000-000000000002';

select ok(
  not has_function_privilege('authenticated', 'private.purge_inactive_customers(integer)', 'EXECUTE')
  and not has_function_privilege('anon', 'private.purge_old_order_addresses(integer)', 'EXECUTE'),
  'les fonctions d''effacement ne sont pas appelables depuis l''app'
);

select ok(exists (select 1 from cron.job where jobname = 'purge-customer-data-6-months'),
  'l''effacement tourne chaque nuit');

select ok(private.purge_inactive_customers(6) >= 1, 'au moins un client inactif est effacé');

select is((select phone from public.profiles where id = '20000000-0000-4000-8000-0000000000aa'), null,
  'le téléphone du client inactif est effacé');
select ok((select email like '%@deleted.invalid' from auth.users where id = '20000000-0000-4000-8000-0000000000aa'),
  'l''e-mail du client inactif est effacé');
select ok((select email = 'demo.customer@marketplace.test' from auth.users where id = '10000000-0000-4000-8000-000000000001'),
  'un client actif est gardé');
select ok((select email = 'demo.seller@marketplace.test' from auth.users where id = '10000000-0000-4000-8000-000000000002'),
  'un vendeur n''est jamais effacé, même inactif');

select ok(exists (select 1 from public.storage_purge_queue
  where bucket_id = 'address-media' and name = '20000000-0000-4000-8000-0000000000aa/photo.jpg'),
  'les photos d''adresse du client effacé sont mises en file pour suppression');

select ok(private.purge_old_order_addresses(6) >= 0, 'l''effacement des adresses de commande fonctionne');

select * from finish();
rollback;
