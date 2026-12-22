begin;
select plan(21);

-- Client démo (…0001), vendeur démo (…0002), livreur démo (…0003), équipe (…0009).
update public.profiles set status = 'ACTIVE'::public.account_status
where id in ('10000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002',
             '10000000-0000-4000-8000-000000000003', '10000000-0000-4000-8000-000000000009');
insert into public.courier_applications(user_id, vehicle_type, zone, phone, status, available)
values ('10000000-0000-4000-8000-000000000003', 'VELO', 'Ouagadougou', '70000003', 'APPROVED', true)
on conflict (user_id) do update set status = 'APPROVED', available = true;
insert into public.admin_roles(name, description)
select 'Propriétaire', 'Test' where not exists (select 1 from public.admin_roles where name = 'Propriétaire');
update public.admin_users set active = true,
       admin_role_id = (select id from public.admin_roles where name = 'Propriétaire' limit 1)
where user_id = '10000000-0000-4000-8000-000000000009';

create or replace function pg_temp.as_user(p_id text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_id, 'role', 'authenticated')::text, true);
$$;

-- 1. Droits.
select ok(
  not has_function_privilege('anon', 'public.admin_take_back_mission(uuid)', 'EXECUTE')
  and not has_function_privilege('anon', 'public.admin_active_missions()', 'EXECUTE')
  and not has_function_privilege('authenticated', 'private.expire_unaccepted_assignments()', 'EXECUTE')
  and not has_function_privilege('authenticated', 'private.alert_late_deliveries()', 'EXECUTE')
  and not has_function_privilege('authenticated', 'private.seller_delivery_share(uuid)', 'EXECUTE')
  and not has_function_privilege('authenticated', 'private.order_courier_fee(uuid)', 'EXECUTE'),
  'mission tools need an account and helpers stay private'
);

-- 2. Choix de qui paie.
select pg_temp.as_user('10000000-0000-4000-8000-000000000009');
select throws_ok($$select public.owner_set_delivery_fee_mode('X')$$, 'P0001', 'invalid_mode', 'an unknown choice is refused');
select is(public.owner_set_delivery_fee_mode('SELLER'), 'SELLER', 'the owner can make the shop pay for delivery');

-- 3. Devis : le fournisseur paie, le client ne paie rien, le livreur garde son prix.
reset role;
update public.delivery_pricing_rules set active = false;
insert into public.delivery_pricing_rules(name, min_distance_km, max_distance_km, base_fee, per_km_fee, per_stop_fee)
values ('Test', 0, null, 1200, 0, 0);
create temporary table t_cart on commit drop as
select gen_random_uuid() as cart_id, gen_random_uuid() as product_id,
       (select sh.id from public.shops sh join public.sellers s on s.id = sh.seller_id
         where s.user_id = '10000000-0000-4000-8000-000000000002' limit 1) as shop_id;
alter table public.products disable trigger user;
insert into public.products(id, shop_id, name, slug, price, status)
select product_id, shop_id, 'Produit test livraison', 'produit-test-livraison-' || left(product_id::text, 8), 1000, 'ACTIVE'
from t_cart;
alter table public.products enable trigger user;
grant select on t_cart to authenticated;
update public.carts set status = 'CHECKED_OUT' where customer_id = '10000000-0000-4000-8000-000000000001' and status = 'ACTIVE';
insert into public.carts(id, customer_id, status) select cart_id, '10000000-0000-4000-8000-000000000001', 'ACTIVE' from t_cart;
insert into public.cart_items(cart_id, product_id, quantity, unit_price) select cart_id, product_id, 1, 1000 from t_cart;

select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select ok(
  (public.calculate_delivery_fee((select cart_id from t_cart), '{}'::jsonb)->>'customer_fee')::numeric = 0
  and (public.calculate_delivery_fee((select cart_id from t_cart), '{}'::jsonb)->>'delivery_cost')::numeric = 1200
  and public.calculate_delivery_fee((select cart_id from t_cart), '{}'::jsonb)->>'paid_by' = 'SELLER',
  'when the shop pays, the customer pays nothing and the courier keeps the tariff price'
);
select pg_temp.as_user('10000000-0000-4000-8000-000000000009');
select public.owner_set_delivery_fee_mode('RULES');
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select ok(
  (public.calculate_delivery_fee((select cart_id from t_cart), '{}'::jsonb)->>'customer_fee')::numeric = 1200
  and public.calculate_delivery_fee((select cart_id from t_cart), '{}'::jsonb)->>'paid_by' = 'CUSTOMER',
  'when the customer pays, he pays the tariff price'
);
select pg_temp.as_user('10000000-0000-4000-8000-000000000009');
select public.owner_set_delivery_fee_mode('FREE');
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
select ok(
  (public.calculate_delivery_fee((select cart_id from t_cart), '{}'::jsonb)->>'customer_fee')::numeric = 0
  and (public.calculate_delivery_fee((select cart_id from t_cart), '{}'::jsonb)->>'delivery_cost')::numeric = 1200
  and public.calculate_delivery_fee((select cart_id from t_cart), '{}'::jsonb)->>'paid_by' = 'PLATFORM',
  'free delivery still gives the courier the tariff price'
);

-- La commande garde le prix de la course et qui le paie.
reset role;
select set_config('request.jwt.claims', '', true);
select pg_temp.as_user('10000000-0000-4000-8000-000000000009');
select public.owner_set_delivery_fee_mode('SELLER');
reset role;
create temporary table t_ord on commit drop as select gen_random_uuid() as order_id;
grant select on t_ord to authenticated;
select pg_temp.as_user('10000000-0000-4000-8000-000000000001');
insert into public.orders(id, customer_id, status, subtotal, delivery_fee, discount_total, total, currency, delivery_address)
select order_id, '10000000-0000-4000-8000-000000000001', 'PENDING_PAYMENT', 1000, 0, 0, 1000, 'XOF', '{}'::jsonb from t_ord;
select set_config('request.jwt.claims', '', true);
select ok(
  (select delivery_fee = 0 and courier_fee = 1200 and delivery_paid_by = 'SELLER'
     from public.orders where id = (select order_id from t_ord)),
  'the order keeps the course price and who pays it'
);

-- 4. Gain du livreur et part du fournisseur.
alter table public.orders disable trigger user;
alter table public.order_groups disable trigger user;
alter table public.order_packages disable trigger user;
create temporary table t_ids on commit drop as
select gen_random_uuid() as order_id, gen_random_uuid() as g1, gen_random_uuid() as g2,
       gen_random_uuid() as p1, gen_random_uuid() as p2, gen_random_uuid() as p3, gen_random_uuid() as p4,
       gen_random_uuid() as a1, gen_random_uuid() as a2, gen_random_uuid() as a3, gen_random_uuid() as a4,
       (select sh.id from public.shops sh join public.sellers s on s.id = sh.seller_id
         where s.user_id = '10000000-0000-4000-8000-000000000002' limit 1) as shop_id,
       (select s.id from public.sellers s where s.user_id = '10000000-0000-4000-8000-000000000002' limit 1) as seller_id;
grant select on t_ids to authenticated;
insert into public.orders(id, customer_id, status, subtotal, delivery_fee, discount_total, total, currency, delivery_address, courier_fee, delivery_paid_by)
select order_id, '10000000-0000-4000-8000-000000000001'::uuid, 'PAID'::public.order_status, 2000, 0, 0, 2000, 'XOF',
       '{"city":"Ouagadougou"}'::jsonb, 2000, 'SELLER' from t_ids;
insert into public.order_groups(id, order_id, shop_id, status, subtotal)
select g1, order_id, shop_id, 'READY_FOR_PICKUP'::public.order_status, 1000 from t_ids;
insert into public.order_groups(id, order_id, shop_id, status, subtotal)
select g2, order_id, shop_id, 'READY_FOR_PICKUP'::public.order_status, 1000 from t_ids;
insert into public.order_packages(id, order_group_id, status) select p1, g1, 'READY_FOR_PICKUP'::public.delivery_status from t_ids;
insert into public.order_packages(id, order_group_id, status) select p2, g2, 'READY_FOR_PICKUP'::public.delivery_status from t_ids;
insert into public.order_packages(id, order_group_id, status) select p3, g2, 'READY_FOR_PICKUP'::public.delivery_status from t_ids;
insert into public.order_packages(id, order_group_id, status, picked_up_at)
select p4, g2, 'PICKED_UP'::public.delivery_status, now() - interval '4 hours' from t_ids;

select is(private.package_courier_gain((select p1 from t_ids)), 500::numeric,
  'the courier gain uses the course price even when the customer paid nothing');
select is(private.seller_delivery_share((select g1 from t_ids)), 1000::numeric,
  'each shop of the order pays its share of the course');

insert into public.seller_ledger(seller_id, order_group_id, entry_type, amount, currency, reference_id)
select seller_id, g1, 'DELIVERY', -1000, 'XOF', g1 from t_ids;
select pg_temp.as_user('10000000-0000-4000-8000-000000000002');
select ok((public.my_seller_balance()->>'deliveries')::numeric >= 1000
          and (public.my_seller_balance()->>'delivery_paid_by_seller')::boolean,
  'the shop sees the deliveries it paid');

-- 5. Mission confiée jamais acceptée.
reset role;
select set_config('request.jwt.claims', '', true);
insert into public.delivery_assignments(id, package_id, courier_id, status, assigned_at)
select a1, p1, '10000000-0000-4000-8000-000000000003'::uuid, 'ASSIGNED'::public.delivery_status, now() - interval '40 minutes' from t_ids;
insert into public.delivery_assignments(id, package_id, courier_id, status, assigned_at)
select a2, p2, '10000000-0000-4000-8000-000000000003'::uuid, 'ASSIGNED'::public.delivery_status, now() - interval '5 minutes' from t_ids;
insert into public.delivery_assignments(id, package_id, courier_id, status, assigned_at, accepted_at)
select a3, p3, '10000000-0000-4000-8000-000000000003'::uuid, 'ACCEPTED'::public.delivery_status, now() - interval '3 hours', now() - interval '3 hours' from t_ids;
insert into public.delivery_assignments(id, package_id, courier_id, status, assigned_at, accepted_at)
select a4, p4, '10000000-0000-4000-8000-000000000003'::uuid, 'PICKED_UP'::public.delivery_status, now() - interval '5 hours', now() - interval '5 hours' from t_ids;

select ok(private.watch_delivery_missions() >= 3, 'the watch runs');
select is((select status::text from public.delivery_assignments where id = (select a1 from t_ids)), 'CANCELLED',
  'a mission not accepted in 30 minutes is cancelled');
select is((select status::text from public.delivery_assignments where id = (select a2 from t_ids)), 'ASSIGNED',
  'a recent mission keeps waiting');
select ok(
  exists (select 1 from public.notifications where type = 'admin_mission_expired' and data->>'package_id' = (select p1::text from t_ids))
  and exists (select 1 from public.notifications where user_id = '10000000-0000-4000-8000-000000000003'
              and type = 'courier_mission_cancelled' and data->>'package_id' = (select p1::text from t_ids)),
  'the team and the courier are told'
);

-- 6. Retards.
select ok(
  exists (select 1 from public.notifications where type = 'admin_mission_late' and data->>'reason' = 'NOT_PICKED_UP'
          and data->>'package_id' = (select p3::text from t_ids))
  and exists (select 1 from public.notifications where type = 'admin_mission_late' and data->>'reason' = 'NOT_DELIVERED'
          and data->>'package_id' = (select p4::text from t_ids))
  and exists (select 1 from public.notifications where user_id = '10000000-0000-4000-8000-000000000003'
          and type = 'courier_mission_late' and data->>'package_id' = (select p4::text from t_ids)),
  'late missions alert the team and the courier'
);
select is(private.alert_late_deliveries(), 0, 'a late mission alerts only once');

-- 7. L'équipe voit les missions et reprend une mission non ramassée.
select pg_temp.as_user('10000000-0000-4000-8000-000000000003');
select throws_ok($$select * from public.admin_active_missions()$$, '42501', 'not_authorized',
  'a courier cannot see the team view');
select pg_temp.as_user('10000000-0000-4000-8000-000000000009');
select ok(
  (select late_reason = 'NOT_DELIVERED' and not can_take_back from public.admin_active_missions()
    where assignment_id = (select a4 from t_ids))
  and (select can_take_back from public.admin_active_missions() where assignment_id = (select a2 from t_ids)),
  'the team sees late missions and which ones it can take back'
);
select throws_ok($$select public.admin_take_back_mission((select a4 from t_ids))$$, 'P0001', 'mission_not_takeable',
  'a picked-up parcel cannot be taken back');
select is(public.admin_take_back_mission((select a2 from t_ids)), (select p2 from t_ids),
  'the team takes back a mission not yet picked up');
select ok(
  exists (select 1 from public.admin_unassigned_packages() where package_id = (select p2 from t_ids))
  or not exists (select 1 from public.delivery_assignments where id = (select a2 from t_ids) and status::text <> 'CANCELLED'),
  'the taken-back parcel can be given to another courier'
);

select * from finish();
rollback;
