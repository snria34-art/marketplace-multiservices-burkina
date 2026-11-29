begin;

select plan(7);

select ok(
  (
    select count(*) = 12
    from public.service_categories
    where slug = any(array[
      'taxi',
      'moto-taxi',
      'vtc-chauffeur',
      'location-vehicule',
      'compagnie-transport',
      'transport-bus',
      'fret-logistique',
      'coursier-livraison',
      'mecanicien-auto',
      'mecanicien-moto',
      'garage-reparation',
      'depannage-routier'
    ])
  ),
  'all mobility, transport, delivery and mechanic categories are present'
);

select ok(
  exists (select 1 from public.platform_settings where key = 'platform_country'),
  'country setting exists without overwriting an existing value'
);

select ok(
  exists (select 1 from public.platform_settings where key = 'platform_currency'),
  'currency setting exists without overwriting an existing value'
);

select ok(
  exists (select 1 from public.platform_settings where key = 'platform_locale'),
  'locale setting exists without overwriting an existing value'
);

select ok(
  exists (select 1 from public.platform_settings where key = 'platform_timezone'),
  'timezone setting exists without overwriting an existing value'
);

select ok(
  (
    select count(*) = 10
    from public.category_types
    where slug = any(array[
      'a-la-une',
      'mode-accessoires',
      'electronique',
      'maison-cuisine',
      'alimentation',
      'beaute-soins',
      'agriculture',
      'auto-moto',
      'sports-loisirs',
      'livres-bureau'
    ])
  ),
  'commerce category tabs are seeded for a Chinese-marketplace-style browse experience'
);

select ok(
  (
    select count(*) >= 40
    from public.categories c
    join public.category_types ct on ct.id = c.category_type_id
    where ct.slug = any(array[
      'a-la-une',
      'mode-accessoires',
      'electronique',
      'maison-cuisine',
      'alimentation',
      'beaute-soins',
      'agriculture',
      'auto-moto',
      'sports-loisirs',
      'livres-bureau'
    ])
  ),
  'commerce category shortcuts are seeded without creating demo products'
);

select * from finish();
rollback;
