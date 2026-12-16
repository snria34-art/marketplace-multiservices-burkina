-- Points relais : l'identifiant de l'opérateur n'est plus lisible par les clients anonymes
-- ni par les comptes ordinaires. Les colonnes utilisées par l'application restent accessibles.
revoke select on public.pickup_points from anon, authenticated;
grant select (id, name, address, latitude, longitude, active, created_at, city, opening_hours)
  on public.pickup_points to anon, authenticated;
