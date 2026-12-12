-- Retire les données de démonstration (à lancer avant l'ouverture réelle).
-- Échoue volontairement si des commandes réelles visent les produits de démo.
do $rm$
begin
  if exists (select 1 from public.order_items where product_id::text like 'de300000-0000-4000-8001-%') then
    raise exception 'Des commandes visent des produits de démo : traitez-les d''abord.';
  end if;
  delete from public.product_price_tiers where product_id::text like 'de300000-0000-4000-8001-%';
  delete from public.product_variant_inventory where product_id::text like 'de300000-0000-4000-8001-%';
  delete from public.product_variants where product_id::text like 'de300000-0000-4000-8001-%';
  delete from public.inventory where product_id::text like 'de300000-0000-4000-8001-%';
  delete from public.products where id::text like 'de300000-0000-4000-8001-%';
  delete from public.shops where seller_id = 'de300000-0000-4000-8000-000000000002';
  delete from public.user_roles where user_id = 'de300000-0000-4000-8000-000000000001';
  delete from public.sellers where id = 'de300000-0000-4000-8000-000000000002';
  delete from auth.users where id = 'de300000-0000-4000-8000-000000000001';
end
$rm$;
