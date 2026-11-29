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
  'all mobility, transport, delivery and mechanic categories are seeded'
);

select is(
  (select value from public.platform_settings where key = 'platform_country'),
  to_jsonb('BF'::text),
  'Burkina Faso country default is present'
);

select is(
  (select value from public.platform_settings where key = 'platform_currency'),
  to_jsonb('XOF'::text),
  'XOF currency default is present'
);

select is(
  (select value from public.platform_settings where key = 'platform_locale'),
  to_jsonb('fr-BF'::text),
  'French Burkina Faso locale default is present'
);

select is(
  (select value from public.platform_settings where key = 'platform_timezone'),
  to_jsonb('Africa/Ouagadougou'::text),
  'Ouagadougou timezone default is present'
);

select * from finish();
rollback;
