# Migrations jamais appliquées en production

Ces 16 fichiers de fin novembre 2026 n'ont jamais été appliqués à la base en
ligne. Les migrations de décembre ont été écrites et appliquées sans eux, et
certaines entrent en conflit avec eux (politiques de lecture des boutiques,
achat groupé refait autrement). Les garder dans `supabase/migrations`
empêchait de reconstruire la base de test depuis zéro.

Ce dont l'application a encore besoin est repris, adapté au schéma actuel,
dans :

- `20261217230000_provider_onboarding_and_publishing.sql` (prestataires)
- `20261217240000_restore_customer_order_functions.sql` (suivi de livraison,
  confirmation de réception, annulation avant ramassage, réglages de la
  plateforme, état d'un achat groupé)

Ils restent ici pour mémoire. Ne pas les remettre dans `supabase/migrations`.

Le dossier `tests/` contient les tests pgTAP qui vérifiaient ces migrations
(achat groupé par campagne, gestion restaurant, annulation de billets,
réglages de mobilité…). Ils décrivent des fonctions absentes de la base en
ligne ; ils sont sortis de `supabase/tests/database` pour que la suite reflète
la base réelle.
