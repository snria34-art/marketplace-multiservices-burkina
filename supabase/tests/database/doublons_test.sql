begin;
select plan(10);

-- Structure : une seule règle de lecture par rôle, un seul index sur returns(order_item_id).
select is((select count(*)::int from pg_policies p, unnest(p.roles) r
           where p.schemaname = 'public' and p.tablename = t and p.cmd = 'SELECT'
             and p.permissive = 'PERMISSIVE' and r = 'authenticated'), 1,
          t || ' : une seule règle de lecture pour les connectés')
from unnest(array['product_attributes', 'product_images', 'product_variants']) t;
select is((select count(*)::int from pg_policies p, unnest(p.roles) r
           where p.schemaname = 'public' and p.tablename = t and p.cmd = 'SELECT'
             and p.permissive = 'PERMISSIVE' and r = 'anon'), 1,
          t || ' : une seule règle de lecture pour les visiteurs')
from unnest(array['product_attributes', 'product_images', 'product_variants']) t;
select is((select count(*)::int from pg_indexes where schemaname = 'public' and tablename = 'returns'
           and indexdef like '%(order_item_id)'), 1, 'returns(order_item_id) : un seul index');

-- Droits : un article non publié reste visible par sa boutique, pas par un autre compte ni par un visiteur.
update public.profiles set status = 'ACTIVE'::public.account_status
where id in ('10000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002');
create temp table cible on commit drop as
  select p.id as product_id
  from public.products p join public.shops sh on sh.id = p.shop_id join public.sellers s on s.id = sh.seller_id
  where s.user_id = '10000000-0000-4000-8000-000000000002' order by p.created_at limit 1;
grant select on cible to authenticated, anon;
update public.products set status = 'DRAFT' where id = (select product_id from cible);
insert into public.product_images (product_id, storage_path, sort_order)
select product_id, 'test/doublons.jpg', 99 from cible;

select set_config('request.jwt.claims', json_build_object('sub', '10000000-0000-4000-8000-000000000002', 'role', 'authenticated')::text, true);
set local role authenticated;
select ok(exists(select 1 from public.product_images where product_id = (select product_id from cible)),
          'la boutique voit les photos de son article non publié');
reset role;

select set_config('request.jwt.claims', json_build_object('sub', '10000000-0000-4000-8000-000000000001', 'role', 'authenticated')::text, true);
set local role authenticated;
select ok(not exists(select 1 from public.product_images where product_id = (select product_id from cible)),
          'un autre compte ne voit pas les photos d''un article non publié');
reset role;

set local role anon;
select ok(not exists(select 1 from public.product_images where product_id = (select product_id from cible)),
          'un visiteur ne voit pas les photos d''un article non publié');
reset role;

select * from finish();
rollback;
