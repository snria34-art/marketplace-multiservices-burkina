-- Robes de démonstration : quand la boutique de démo existe, la catégorie
-- Femme > Robes contient les 4 robes, chacune avec 4 tailles en stock et une photo.
begin;
select plan(3);

select ok(
  not exists (select 1 from public.shops where id = 'de300000-0000-4000-8000-000000000102')
  or (select count(*) from public.products p join public.categories c on c.id = p.category_id
      where c.slug = 'mode-femme--robes' and p.status = 'ACTIVE'
        and p.id::text like 'de300000-0000-4000-8001-00000000002%') = 4,
  'les 4 robes de démo sont dans Femme > Robes');
select ok(
  not exists (
    select 1 from public.products p
    where p.id::text like 'de300000-0000-4000-8001-00000000002%' and p.id::text > 'de300000-0000-4000-8001-000000000024'
      and (select count(*) from public.product_variant_inventory i where i.product_id = p.id and i.quantity > 0) <> 4),
  'chaque robe a 4 tailles en stock');
select ok(
  not exists (
    select 1 from public.products p
    where p.id::text > 'de300000-0000-4000-8001-000000000024' and p.id::text like 'de300000-0000-4000-8001-%'
      and not exists (select 1 from public.product_images i where i.product_id = p.id)),
  'chaque robe a une photo d''exemple');

select * from finish();
rollback;
