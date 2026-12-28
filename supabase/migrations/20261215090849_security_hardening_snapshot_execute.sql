-- Suite de la sécurisation du 15 décembre 2026.
-- snapshot_restaurant_item_customizations recevait l'exécution par PUBLIC, donc aussi par anon.
-- On retire PUBLIC et anon, puis on redonne l'exécution aux comptes connectés et au service,
-- pour que rien ne change pour eux.

revoke execute on function public.snapshot_restaurant_item_customizations() from public, anon;
grant execute on function public.snapshot_restaurant_item_customizations() to authenticated, service_role;
