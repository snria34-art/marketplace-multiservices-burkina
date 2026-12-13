-- Exporté depuis la base en ligne (supabase_migrations.schema_migrations) le 2026-12-02.
-- Migration déjà appliquée en production mais absente du dépôt : ne pas la rejouer à la main.

-- Défense en profondeur : seules tables private sans RLS (2 décembre 2026).
-- Aucun droit direct n'est accordé à anon/authenticated ; l'accès passe par
-- des fonctions SECURITY DEFINER appartenant à postgres, propriétaire des
-- tables, qui ne sont pas soumises à la RLS (pas de FORCE). Comportement
-- inchangé, mais un futur GRANT accidentel n'exposerait plus de lignes.
alter table private.seller_access_requests enable row level security;
alter table private.seller_access_audit enable row level security;
;
