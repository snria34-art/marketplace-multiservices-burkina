# Audit étape 0 — Inventaire du HEAD au regard du cahier des charges A→Z

**Commit audité :** `e2e8118` (main, 27/11/2026) · **Date :** 02/12/2026
**Méthode :** lecture statique du code et des migrations versionnées. Ni Flutter, ni Supabase en direct, ni GitHub Actions
n'ont pu être exécutés ou consultés : pas de SDK Flutter dans l'environnement d'audit, pas d'accès API GitHub, et les
extensions PostGIS, pg_cron, pg_net et vector sont absentes en local. Les statuts ci-dessous valent pour le code, pas
pour la base déployée.

## 1. Inventaire mesuré

| Élément | Mesure sur le HEAD | Écart avec le cahier des charges |
|---|---|---|
| Fichiers Dart (`lib/`) | 79 | L'audit antérieur en comptait 76 |
| Tests Flutter | 8 fichiers, **29 cas** `test`/`testWidgets` | Le cahier mentionne « 104 tests » : chiffre non retrouvé |
| Tests base de données | 8 fichiers dans `supabase/tests/database` | — |
| Migrations | 347 | Identique |
| Tables créées par migration | 186 ; RLS activée sur toutes, sauf `spatial_ref_sys`, créée par l'extension | Conforme aux rapports |
| Fonctions SQL distinctes | 192 | « 112 fonctions à examiner » dans un audit antérieur |
| Edge Functions | 22, dont **3 versions** (v1, v2, v3) de chaque webhook ou session Wave/CinetPay | À rationaliser |
| Workflows CI | 8 | Statut des derniers runs non vérifiable sans accès API |
| Référence Supabase | Le runbook AUD-02 cite `dzhhsoikzxibmngjzcch`, que le cahier déclare **obsolète** | Documentation à mettre à jour |

## 2. Classement des modules critiques

| Module | Statut | Constat (preuve dans le code) |
|---|---|---|
| Remboursements multi-vendeurs | **Défectueux (P0)** | `complete_refund`, version de `20260921224022_v133…`, répartit encore au prorata de **tous** les vendeurs. Le runbook AUD-02 le confirme. Aucune table `refund_allocations` n'existe. |
| Remises au checkout | **Partiel** | La remise est stockée seulement dans `orders.discount_total`, sans ventilation par ligne. Le montant exact à rembourser pour un article est impossible à retrouver (AUD-02 §2.5). |
| Commande groupée | **Défectueux** | `join_group_buy` (v83) compte une **quantité au moment de l'inscription, sans paiement**. Il n'y a ni objectif « 4 acheteurs payants », ni expiration à 24 h avec remboursement. Un groupe complet **refuse** les nouveaux acheteurs, ce qui est contraire au §6. Aucun message « il manque N personnes ». |
| Choix Wave/CinetPay au checkout | **Non conforme** | `checkout_page.dart`, lignes 436 à 456 : un menu déroulant « Opérateur » est affiché au client. Le §14 du cahier l'exclut pour le moment. |
| Webhooks de paiement | **Partiel (bon socle)** | `process_payment_event` (05/11) : index unique d'idempotence sur `payment_events`, verrous, file de remboursement si le paiement arrive après une annulation. Il reste à tester les signatures, le rejeu horodaté et l'écart de montant. |
| Checkout et stock | **Partiel** | `checkout_cart` (v88) : clé d'idempotence et verrous présents. Les tests de concurrence sur la base réelle restent à prouver. |
| Avis (7 jours, vidéo de 10 s) | **Présent, à tester** | `review_deadline_at = livraison + 7 jours` ; la vidéo de 10 s est imposée (migration du 03/11). |
| Billets et QR | **Présent, à tester** | `validate_transport_ticket` sécurisée (24/09). Le double scan hors ligne reste à démontrer. |
| Secrets | **Aucun secret trouvé** dans le dépôt (recherche de motifs JWT, `service_role`, `sk_live`) | L'historique Git et les secrets CI ne sont pas couverts. |
| Plans vendeurs, B2B, fiscalité, anti-gaspillage | **Absents ou partiels** | Conforme aux constats de l'annexe 4 du cahier. |

## 3. Correctifs proposés, par ordre

1. **AUD-02 — remboursement par ligne** : ajouter `refund_allocations` et une ventilation des remises au checkout. Réécrire `complete_refund` pour qu'il ne débite que les vendeurs concernés. La logique est déjà prouvée par 93 tests dans le module de référence `mp`, et sera portée sur `orders`, `order_groups`, `order_items`, `refunds` et `seller_ledger`.
2. **Commande groupée conforme au §6** : un membre n'est compté qu'après paiement confirmé par `process_payment_event`. Objectif de 4 acheteurs distincts, expiration à 24 h par `pg_cron` avec remboursement automatique, achat au prix groupé possible une fois l'objectif atteint, statut public anonymisé.
3. **Checkout** : retirer le menu « Opérateur » et faire router le paiement côté serveur (`check-payment-provider-config` existe déjà).
4. Supprimer les Edge Functions v1 et v2 inutilisées, **après vérification** de celles qui sont réellement déployées.

Chaque correctif passera par une branche, une pull request, une migration non destructive et des tests pgTAP. Aucun ne sera appliqué en production sans validation écrite du propriétaire.
