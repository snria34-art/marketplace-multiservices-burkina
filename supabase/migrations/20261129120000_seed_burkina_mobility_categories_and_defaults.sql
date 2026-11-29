-- Seed Burkina Faso mobility/service categories and safe platform defaults.
-- Existing category/configuration rows are never overwritten.
-- No payment configuration, production data, or external credentials are changed.
begin;

insert into public.service_categories (name, slug, active, sort_order)
values
  ('Taxi', 'taxi', true, 110),
  ('Moto-taxi', 'moto-taxi', true, 120),
  ('VTC et chauffeur privé', 'vtc-chauffeur', true, 130),
  ('Location de véhicules', 'location-vehicule', true, 140),
  ('Compagnies de transport', 'compagnie-transport', true, 150),
  ('Transport interurbain et bus', 'transport-bus', true, 160),
  ('Fret et logistique', 'fret-logistique', true, 170),
  ('Coursier et livraison', 'coursier-livraison', true, 180),
  ('Mécanicien automobile', 'mecanicien-auto', true, 190),
  ('Mécanicien moto', 'mecanicien-moto', true, 200),
  ('Garage et réparation', 'garage-reparation', true, 210),
  ('Dépannage routier', 'depannage-routier', true, 220)
on conflict (slug) do nothing;

insert into public.platform_settings (key, value)
values
  ('platform_country', to_jsonb('BF'::text)),
  ('platform_currency', to_jsonb('XOF'::text)),
  ('platform_locale', to_jsonb('fr-BF'::text)),
  ('platform_timezone', to_jsonb('Africa/Ouagadougou'::text))
on conflict (key) do nothing;

commit;
