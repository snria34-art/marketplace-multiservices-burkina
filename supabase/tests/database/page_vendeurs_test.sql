-- Page Vendeurs façon 1688 : liste des fournisseurs et conditions (1er janv. 2027).
begin;
select plan(16);

create temporary table t as
select gen_random_uuid() as product_id, gen_random_uuid() as other_id,
       (select sh.id from public.shops sh join public.sellers s on s.id = sh.seller_id
         where s.user_id = '10000000-0000-4000-8000-000000000002' limit 1) as shop_id,
       (select sh.id from public.shops sh where sh.normalized_name = 'restaurant démo') as restaurant_id;

-- Boutique publique à Ouagadougou, deux articles, un palier de gros.
update public.shops sh
   set status = 'ACTIVE', verification_status = 'VERIFIED',
       address = 'Ouagadougou, Gounghin', handling_hours = 48
  from t where sh.id = t.shop_id;
update public.shops sh
   set status = 'ACTIVE', verification_status = 'VERIFIED', address = 'Ouagadougou, Zogona'
  from t where sh.id = t.restaurant_id;

alter table public.products disable trigger user;
insert into public.products(id, shop_id, name, slug, price, status, min_order_qty)
select product_id, shop_id, 'Pagne wax test', 'pagne-wax-test-' || left(product_id::text, 8), 5000, 'ACTIVE', 3 from t;
insert into public.products(id, shop_id, name, slug, price, status, min_order_qty)
select other_id, shop_id, 'Savon test', 'savon-test-' || left(other_id::text, 8), 1000, 'ACTIVE', 6 from t;
insert into public.products(shop_id, name, slug, price, status)
select restaurant_id, 'Plat test', 'plat-test-' || left(product_id::text, 8), 1500, 'ACTIVE' from t;
alter table public.products enable trigger user;
insert into public.product_price_tiers(product_id, min_qty, discount_percent)
select product_id, 10, 10 from t;

-- 1. Droits : lecture publique, fonctions internes fermées.
select ok(has_function_privilege('anon', 'public.list_suppliers(text,uuid,text,boolean,integer,integer)', 'EXECUTE')
      and has_function_privilege('authenticated', 'public.list_suppliers(text,uuid,text,boolean,integer,integer)', 'EXECUTE')
      and has_function_privilege('anon', 'public.supplier_conditions(uuid)', 'EXECUTE'),
  'anyone can read the supplier list');
select ok(not has_function_privilege('anon', 'private.supplier_rows()', 'EXECUTE')
      and not has_function_privilege('authenticated', 'private.supplier_featured_products(uuid,integer)', 'EXECUTE'),
  'internal helpers stay closed');

-- 2. La boutique est listée, le restaurant non.
select ok(exists (select 1 from jsonb_array_elements(public.list_suppliers()->'items') i, t
                   where (i->>'id')::uuid = t.shop_id), 'the public shop is listed');
select ok(not exists (select 1 from jsonb_array_elements(public.list_suppliers()->'items') i, t
                       where (i->>'id')::uuid = t.restaurant_id), 'restaurants are not listed');

-- 3. Carte : ville, quartier, commande minimum, articles phares, prix de gros.
create temporary table card as
select i as item from jsonb_array_elements(public.list_suppliers()->'items') i, t
 where (i->>'id')::uuid = t.shop_id;
select is((select item->>'city' from card), 'Ouagadougou', 'city is the start of the address');
select is((select item->>'area' from card), 'Gounghin', 'area is the rest of the address');
select is((select (item->>'min_order_qty')::int from card), 3, 'shop minimum is the smallest product minimum');
select is((select jsonb_array_length(item->'products') from card), 2, 'featured products are shown');
select is((select (p->>'wholesale_price')::numeric from card, jsonb_array_elements(item->'products') p
            where p->>'name' = 'Pagne wax test'), 4500::numeric, 'wholesale price uses the best tier');
select ok((select not (item ? 'phone') and not (item ? 'seller_id') from card), 'no private data on the card');

-- 4. Filtres.
select is((public.list_suppliers(p_query => 'savon')->>'total')::int >= 1, true, 'keyword finds a product name');
select is((public.list_suppliers(p_query => 'zzz-introuvable')->>'total')::int, 0, 'unknown keyword finds nothing');
select ok(not exists (select 1 from jsonb_array_elements(public.list_suppliers(p_city => 'Bobo-Dioulasso')->'items') i, t
                       where (i->>'id')::uuid = t.shop_id), 'city filter');
select ok(not exists (select 1 from jsonb_array_elements(public.list_suppliers(p_verified_only => true)->'items') i, t
                       where (i->>'id')::uuid = t.shop_id), 'verified filter needs a verified business');

-- 5. Pagination bornée.
select is((public.list_suppliers(p_page => 0, p_limit => 500)->>'limit')::int, 50, 'page size is capped');

-- 6. Conditions du fournisseur.
select is((select public.supplier_conditions(shop_id)->>'handling_hours' from t), '48', 'conditions give the shipping delay');

select * from finish();
rollback;
