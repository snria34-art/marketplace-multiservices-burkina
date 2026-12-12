-- Même cause que 20261204055838 : calcul du prix d'un plat (lecture seule) exécuté côté serveur.
alter function public.quote_restaurant_menu_item(uuid, jsonb) security definer;
