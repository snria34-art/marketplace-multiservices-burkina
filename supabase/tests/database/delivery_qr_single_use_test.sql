begin;
select plan(24);

-- Données de test : commande du client démo (…0001) dans la boutique du vendeur démo
-- (…0002), livrée par le livreur démo (…0003). L'admin démo (…0009) joue un second
-- livreur qui n'est pas désigné. Les déclencheurs des commandes sont coupés le temps
-- du test (montants, fraude, notifications) : on ne teste ici que le code QR.
alter table public.orders disable trigger user;
alter table public.order_groups disable trigger user;
alter table public.order_packages disable trigger user;

update public.profiles set status = 'ACTIVE'::public.account_status
where id in ('10000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002',
             '10000000-0000-4000-8000-000000000003', '10000000-0000-4000-8000-000000000009');
insert into public.user_roles(user_id, role)
values ('10000000-0000-4000-8000-000000000009', 'COURIER')
on conflict do nothing;

create temporary table t_ids on commit drop as
select gen_random_uuid() as order_id, gen_random_uuid() as group_id,
       gen_random_uuid() as pkg1, gen_random_uuid() as pkg2, gen_random_uuid() as pkg3,
       gen_random_uuid() as as1, gen_random_uuid() as as2, gen_random_uuid() as as3,
       (select sh.id from public.shops sh join public.sellers s on s.id = sh.seller_id
         where s.user_id = '10000000-0000-4000-8000-000000000002' limit 1) as shop_id;
grant select on t_ids to authenticated;

insert into public.orders(id, customer_id, status, subtotal, total)
select order_id, '10000000-0000-4000-8000-000000000001', 'PAID', 1000, 1000 from t_ids;
insert into public.order_groups(id, order_id, shop_id, status, subtotal)
select group_id, order_id, shop_id, 'PAID', 1000 from t_ids;
insert into public.order_packages(id, order_group_id, status)
select pkg1, group_id, 'CREATED'::public.delivery_status from t_ids
union all select pkg2, group_id, 'CREATED' from t_ids
union all select pkg3, group_id, 'CREATED' from t_ids;

create temporary table t_qr (step text, package_id uuid, qr text, backup text) on commit drop;
grant all on t_qr to authenticated;

create or replace function pg_temp.as_user(p_id text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_id, 'role', 'authenticated')::text, true);
$$;
create or replace function pg_temp.take_qr(p_step text) returns void language sql as $$
  insert into t_qr(step, package_id, qr, backup)
  select p_step, (e->>'package_id')::uuid, e->>'qr', e->>'backup_code'
  from jsonb_array_elements(public.my_delivery_qr((select order_id from t_ids))->'packages') e;
$$;
create or replace function pg_temp.qr(p_step text, p_pkg uuid) returns text language sql as $$
  select qr from t_qr where step = p_step and package_id = p_pkg;
$$;
create or replace function pg_temp.backup(p_step text, p_pkg uuid) returns text language sql as $$
  select backup from t_qr where step = p_step and package_id = p_pkg;
$$;
create or replace function pg_temp.scan(p_pkg uuid, p_code text) returns text language sql as $$
  select public.courier_confirm_delivery_qr(p_pkg, p_code)->>'status';
$$;

-- 1. Droits : rien n'est appelable sans compte, les fonctions internes jamais.
select ok(
  not has_function_privilege('anon', 'public.my_delivery_qr(uuid)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.courier_confirm_delivery_qr(uuid,text)', 'EXECUTE')
  and not has_function_privilege('authenticated', 'private.use_delivery_secret(uuid,text)', 'EXECUTE')
  and not has_function_privilege('authenticated', 'private.parse_delivery_secret(uuid,text)', 'EXECUTE')
  and not has_table_privilege('authenticated', 'private.delivery_qr_tokens', 'SELECT'),
  'QR functions need an account and the token table is private'
);

-- 2. Le code permanent n'existe plus.
select ok(
  not exists (select 1 from pg_trigger where tgname = 'trg_issue_delivery_code' and not tgisinternal),
  'no permanent delivery code is created at payment any more'
);

-- 3. Avant que le livreur soit en route : aucun code QR.
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select is(
  jsonb_array_length(public.my_delivery_qr((select order_id from t_ids))->'packages'),
  0,
  'no QR code before a courier is on the way'
);
select is(
  public.my_order_delivery_code((select order_id from t_ids)),
  null,
  'the old plain delivery code is never returned'
);

-- Les trois colis partent avec un livreur.
reset role;
update public.order_packages set status = 'IN_TRANSIT'
where id in (select pkg1 from t_ids union all select pkg2 from t_ids union all select pkg3 from t_ids);
insert into public.delivery_assignments(id, package_id, courier_id, status, assigned_at)
select as1, pkg1, '10000000-0000-4000-8000-000000000003'::uuid, 'IN_TRANSIT'::public.delivery_status, now() from t_ids
union all select as2, pkg2, '10000000-0000-4000-8000-000000000003', 'IN_TRANSIT', now() from t_ids
union all select as3, pkg3, '10000000-0000-4000-8000-000000000003', 'IN_TRANSIT', now() from t_ids;
insert into public.delivery_evidence(package_id, assignment_id, courier_id, evidence_type, media_type, storage_path)
select pkg1, as1, '10000000-0000-4000-8000-000000000003'::uuid, 'DELIVERY', 'IMAGE', 'test/qr-' || pkg1 || '.jpg' from t_ids
union all select pkg2, as2, '10000000-0000-4000-8000-000000000003', 'DELIVERY', 'IMAGE', 'test/qr-' || pkg2 || '.jpg' from t_ids
union all select pkg3, as3, '10000000-0000-4000-8000-000000000003', 'DELIVERY', 'IMAGE', 'test/qr-' || pkg3 || '.jpg' from t_ids;

-- 4. Le client obtient un code QR par colis, sans que la base garde le secret.
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select pg_temp.take_qr('a');
select is((select count(*)::integer from t_qr where step = 'a'), 3, 'one QR code per package on the way');
select ok(
  (select bool_and(qr ~ ('^MPBF1\.' || package_id::text || '\.[A-Za-z0-9_-]{43}$')
                   and backup ~ '^[0-9]{6}$') from t_qr where step = 'a'),
  'QR codes carry the package and a 256-bit secret, backup codes have 6 digits'
);
select ok(
  (select bool_and(t.token_hash = encode(extensions.digest(split_part(q.qr, '.', 3), 'sha256'), 'hex')
                   and t.token_hash <> split_part(q.qr, '.', 3))
     from t_qr q join private.delivery_qr_tokens t on t.package_id = q.package_id and t.revoked_at is null
    where q.step = 'a'),
  'the database keeps only a fingerprint of each secret'
);

-- 5. Un autre compte ne peut pas obtenir le code QR de cette commande.
select pg_temp.as_user('10000000-0000-4000-8000-000000000002');
select throws_ok(
  $$select public.my_delivery_qr((select order_id from t_ids))$$,
  '42501', 'order_not_owned',
  'nobody but the customer can get the QR code'
);

-- 6. Un nouveau code annule le précédent.
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select pg_temp.take_qr('b');

-- 7. Le client ne peut pas valider lui-même sa livraison.
select throws_ok(
  $$select pg_temp.scan((select pkg1 from t_ids), pg_temp.qr('b', (select pkg1 from t_ids)))$$,
  '42501', 'courier_role_required',
  'the customer cannot confirm the delivery'
);

-- 8. Un livreur qui n'est pas désigné pour ce colis est refusé.
select pg_temp.as_user('10000000-0000-4000-8000-000000000009');
select throws_ok(
  $$select pg_temp.scan((select pkg1 from t_ids), pg_temp.qr('b', (select pkg1 from t_ids)))$$,
  'P0001', 'delivery_not_authorized_or_code_invalid',
  'a courier who is not assigned to the package cannot use its QR code'
);

-- Le livreur désigné.
select pg_temp.as_user('10000000-0000-4000-8000-000000000003');

-- 9. Le code QR d'un autre colis est refusé.
select throws_ok(
  $$select pg_temp.scan((select pkg1 from t_ids), pg_temp.qr('b', (select pkg2 from t_ids)))$$,
  'P0001', 'delivery_qr_wrong_package',
  'a QR code of another package is refused'
);

-- 10. L'ancien code (remplacé) ne marche plus.
select is(
  pg_temp.scan((select pkg1 from t_ids), pg_temp.qr('a', (select pkg1 from t_ids))),
  'expired',
  'a replaced QR code no longer works'
);

-- 11. Un secret inventé est refusé et compté.
select is(
  pg_temp.scan((select pkg1 from t_ids),
               'MPBF1.' || (select pkg1 from t_ids) || '.' || repeat('A', 43)),
  'invalid',
  'a made-up QR code is refused'
);
select is(
  (select failures from private.package_code_attempts
    where package_id = (select pkg1 from t_ids) and kind = 'DELIVERY'),
  1,
  'the wrong attempt is counted'
);

-- 12. Le bon code : livraison confirmée, code marqué utilisé.
select is(
  pg_temp.scan((select pkg1 from t_ids), pg_temp.qr('b', (select pkg1 from t_ids))),
  'delivered',
  'the assigned courier confirms the delivery with the QR code'
);
select is(
  (select status::text from public.order_packages where id = (select pkg1 from t_ids)),
  'DELIVERED',
  'the package is delivered'
);
select ok(
  (select used_at is not null and used_by = '10000000-0000-4000-8000-000000000003'
     from private.delivery_qr_tokens
    where package_id = (select pkg1 from t_ids) and revoked_at is null),
  'the QR code is marked as used by the courier'
);
select is(
  (select metadata->>'proof' from public.delivery_events
    where package_id = (select pkg1 from t_ids) and status = 'DELIVERED'),
  'QR',
  'the delivery records that it was proven by QR code'
);

-- 13. Le même code QR ne sert pas deux fois.
select is(
  pg_temp.scan((select pkg1 from t_ids), pg_temp.qr('b', (select pkg1 from t_ids))),
  'already_delivered',
  'a QR code cannot be used twice'
);

-- 14. Code expiré.
reset role;
update private.delivery_qr_tokens set expires_at = now() - interval '1 second'
where package_id = (select pkg2 from t_ids) and revoked_at is null;
select pg_temp.as_user('10000000-0000-4000-8000-000000000003');
select is(
  pg_temp.scan((select pkg2 from t_ids), pg_temp.qr('b', (select pkg2 from t_ids))),
  'expired',
  'an expired QR code is refused'
);

-- 15. Code de secours (caméra en panne) sur un code neuf.
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select pg_temp.take_qr('c');
select is(
  (select count(*)::integer from t_qr where step = 'c'),
  2,
  'the delivered package no longer gets a QR code'
);
select pg_temp.as_user('10000000-0000-4000-8000-000000000003');
select is(
  pg_temp.scan((select pkg2 from t_ids), pg_temp.backup('c', (select pkg2 from t_ids))),
  'delivered',
  'the 6-digit backup code works once when the camera fails'
);

-- 16. Cinq codes de secours faux : la remise est bloquée 30 minutes.
select pg_temp.scan((select pkg3 from t_ids),
                    lpad(((pg_temp.backup('c', (select pkg3 from t_ids))::integer + i) % 1000000)::text, 6, '0'))
from generate_series(1, 5) i;
select throws_ok(
  $$select pg_temp.scan((select pkg3 from t_ids), pg_temp.backup('c', (select pkg3 from t_ids)))$$,
  'P0001', 'code_attempts_locked',
  'after 5 wrong codes even the right code waits 30 minutes'
);

-- 17. L'ancienne fonction de confirmation passe par le même contrôle.
select ok(
  position('courier_confirm_delivery_qr' in pg_get_functiondef('public.confirm_package_delivery(uuid,text)'::regprocedure)) > 0
  and position('use_delivery_secret' in pg_get_functiondef('public.relay_hand_over(uuid,text)'::regprocedure)) > 0
  and position('delivery_code_hash' in pg_get_functiondef('public.relay_hand_over(uuid,text)'::regprocedure)) = 0,
  'old courier entry and relay hand-over use the single-use QR code'
);

reset role;
select * from finish();
rollback;
