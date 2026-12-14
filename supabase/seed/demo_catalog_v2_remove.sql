-- Retire le lot 2 de données de démonstration (produits de0000…8002, variantes de0000…8003).
-- Échoue volontairement si des commandes réelles visent ces produits.
-- Ne touche ni aux boutiques ni au lot 1 (supabase/seed/demo_catalog_remove.sql).
do $rm$
begin
  if exists (select 1 from public.order_items where product_id::text like 'de300000-0000-4000-8002-%') then
    raise exception 'Des commandes visent des produits de démo du lot 2 : traitez-les d''abord.';
  end if;
  delete from public.product_price_tiers where product_id::text like 'de300000-0000-4000-8002-%';
  delete from public.product_variant_inventory where product_id::text like 'de300000-0000-4000-8002-%';
  delete from public.product_variants where product_id::text like 'de300000-0000-4000-8002-%';
  delete from public.inventory where product_id::text like 'de300000-0000-4000-8002-%';
  delete from public.products where id::text like 'de300000-0000-4000-8002-%';
end
$rm$;
