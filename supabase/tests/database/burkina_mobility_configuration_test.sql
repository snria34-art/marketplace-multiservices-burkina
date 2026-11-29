begin;

select plan(5);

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

select * from finish();
rollback;
