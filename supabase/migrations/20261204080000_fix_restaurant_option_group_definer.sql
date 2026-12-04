-- Bug : un restaurant ne pouvait pas enregistrer ses ingrédients au choix.
-- La fonction s'exécutait avec les droits de l'utilisateur et les contrôles
-- RLS en chaîne (options → groupes → plats → menus → restaurant → boutique
-- → vendeur) dépassaient le délai (8 s). Elle vérifie déjà elle-même que le
-- plat appartient au vendeur : elle s'exécute désormais avec les droits du
-- serveur (7 ms au lieu de bloquer).
alter function public.save_restaurant_item_option_group(uuid, text, text, integer, integer, jsonb, uuid) security definer;
revoke all on function public.save_restaurant_item_option_group(uuid, text, text, integer, integer, jsonb, uuid) from public, anon;
grant execute on function public.save_restaurant_item_option_group(uuid, text, text, integer, integer, jsonb, uuid) to authenticated;

-- Même cause pour le calcul du prix d'un plat (lecture seule, sans risque).
alter function public.quote_restaurant_menu_item(uuid, jsonb) security definer;
