begin;
select plan(5);

update public.profiles set status = 'ACTIVE'::public.account_status
where id = '10000000-0000-4000-8000-000000000001';
insert into public.orders(id, customer_id, status, subtotal, total)
values ('dd710000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001',
        'PENDING_PAYMENT', 2500, 2500);
insert into public.order_groups(order_id, shop_id, status, subtotal)
select 'dd710000-0000-4000-8000-000000000001', id, 'PENDING_PAYMENT', 2500 from public.shops limit 1;

select set_config('request.jwt.claims', json_build_object('sub', '10000000-0000-4000-8000-000000000001', 'role', 'authenticated')::text, true);
delete from public.kyc_submissions where user_id = '10000000-0000-4000-8000-000000000001';

select is((public.cod_settings() ->> 'require_kyc')::boolean, true, 'identity is required by default');
select is((public.cod_settings() ->> 'identity_verified')::boolean, false, 'an unverified customer is reported as such');
select throws_ok($$select public.choose_cash_on_delivery('dd710000-0000-4000-8000-000000000001')$$,
                 'P0001', 'cod_identity_required', 'pay on delivery needs a verified identity');

insert into public.kyc_submissions(user_id, full_name, id_type, id_number, id_front_path, id_back_path, selfie_path, status, submitted_at)
values ('10000000-0000-4000-8000-000000000001', 'Client Démo', 'CNIB', 'B1234567',
        '10000000-0000-4000-8000-000000000001/a.jpg', '10000000-0000-4000-8000-000000000001/b.jpg',
        '10000000-0000-4000-8000-000000000001/c.jpg', 'APPROVED', now());
select is((public.cod_settings() ->> 'identity_verified')::boolean, true, 'a verified customer is reported as such');
select lives_ok($$select public.choose_cash_on_delivery('dd710000-0000-4000-8000-000000000001')$$,
                'a verified customer can pay on delivery');

select * from finish();
rollback;
