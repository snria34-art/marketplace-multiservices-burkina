# Audit complet — 2 décembre 2026

Projet Supabase en ligne : `piojnvhpqbyvaijzhatm` (eu-west-1, Postgres 17).
Ce document complète `audit-etape0-2026-12-02.md`, qui est en partie dépassé
(AUD-02 était déjà corrigé en ligne).

## 1. État des données

| Élément | Valeur |
|---|---|
| Comptes, vendeurs, boutiques, produits, commandes | 0 (base vide, App pas encore lancée) |
| Familles de catégories | 24 (annexe du cahier) |
| Sous-catégories | 210 |
| Barèmes de livraison | 3 |
| Modules activés | 25 |
| Tâches planifiées (pg_cron) | 6 |
| Fonctions serveur (paiement, remboursement, santé, IA) | 10, toutes actives |

## 2. Corrigé pendant cet audit

| Réf. | Défaut | Correction | Preuve | État en ligne |
|---|---|---|---|---|
| GB-01 | `join_group_buy` comptait un participant **sans paiement** et pouvait déclarer le groupe réussi | Achat groupé = commande payée (`checkout_group_buy`) ; compté à la confirmation du paiement ; groupe lancé invisible jusqu'au paiement de son créateur ; ancienne fonction fermée | `supabase/tests/manual/group_buy_paid_scenarios.sql` : 36/36 | **En attente d'accord** (migration `20261202220000`) |
| GB-02 | Aucun lien entre achat groupé, commande et paiement ; aucun remboursement si le groupe échoue | Trigger sur `orders` ; clôture toutes les 5 min ; demande de remboursement intégral pour chaque payé | idem | **En attente d'accord** |
| GB-03 | Un vendeur pouvait préparer/expédier une commande groupée avant que le groupe soit complet | Garde sur `orders` et `order_groups` (`group_buy_not_complete`) | tests 13, 14, 23, 29 | **En attente d'accord** |
| GB-04 | Pas de prix groupé par produit côté vendeur | `products.group_price / group_target / group_duration_hours` + `set_product_group_offer` (code personnel exigé) | tests 32–36 | **En attente d'accord** |
| CAT-01 | Catalogue vide | 24 familles / 210 sous-catégories, idempotent | comptage en ligne 24/210 | Appliqué |
| CAT-02 | L'App ne chargeait que 200 catégories (210 désormais) et les mélangeait | Limite 1000, tri par famille, libellé « Famille › Sous-catégorie » côté vendeur | revue de code | Dans l'App |
| DRIFT-01 | 17 migrations appliquées en ligne mais absentes du dépôt | Exportées telles quelles depuis `supabase_migrations.schema_migrations` | fichiers `20261115…` à `20261202115739…` | Dépôt aligné |
| DRIFT-02 | Les 5 migrations du 2 décembre portaient d'autres numéros que ceux en ligne | Renumérotées sur les versions réelles | `ls supabase/migrations` | Dépôt aligné |

## 3. Alertes Supabase restantes (sécurité)

| Niveau | Alerte | Analyse | Décision |
|---|---|---|---|
| ERROR | `public.spatial_ref_sys` sans RLS | Table de référence PostGIS (systèmes de coordonnées), aucune donnée client. Elle appartient à `supabase_admin` : notre rôle ne peut pas activer la RLS | Risque accepté, documenté |
| WARN | Extensions dans `public` (citext, pg_trgm, postgis, vector, pg_net) | PostGIS ne se déplace pas sans réinstallation ; les autres sont utilisées par des fonctions existantes | Ne pas toucher avant le lancement ; à planifier avec une sauvegarde |
| WARN | `st_estimatedextent` exécutable par `anon` | Fonction PostGIS appartenant à `supabase_admin` ; 4 migrations ont déjà tenté le retrait, sans effet | Risque faible (statistiques de table), accepté |
| WARN | `group_buy_public_previews` exécutable par `anon` | **Voulu** : aperçu public (prénom raccourci + photo), sans nom complet, téléphone ni identifiant | Conforme |
| WARN | 131 fonctions `SECURITY DEFINER` appelables par les comptes connectés | Ce sont les actions de l'App ; elles vérifient `auth.uid()` et le compte actif (`require_active_account`) | Revue fonction par fonction à poursuivre (priorité : finances) |
| INFO | 25 tables `private.*` en RLS sans règle | Voulu : accès uniquement par fonctions | Conforme |

Les règles `active_account_guard` (163) sont bien **restrictives**, donc aucun accès n'est ouvert par erreur.

## 4. Performances

- 390 index « jamais utilisés » : normal, la base est vide. À réévaluer après 30 jours d'usage réel.
- 5 tables restaurant ont deux règles de lecture permissives pour le même rôle : léger surcoût, à fusionner plus tard.

## 5. Ce qui reste à faire

1. **Appliquer la migration `20261202220000_group_buy_paid_participation`** en production (accord du propriétaire requis). Les écrans Flutter livrés lisent déjà `products.group_price` : sans cette migration, l'accueil et la fiche produit afficheront une erreur.
2. Premier administrateur : après l'inscription du propriétaire dans l'App.
3. Données de démonstration : elles ont besoin d'un compte vendeur réel (une boutique est liée à un utilisateur) ; à créer après l'inscription du propriétaire, marquées « Démo ».
4. Partage d'un achat groupé : écran « Mes achats groupés » + lien d'invitation (`my_group_buys` est prêt côté serveur ; le domaine du lien doit être choisi).
5. Compiler et tester l'App avec Flutter (aucun SDK n'était disponible pour cet audit : contrôle de syntaxe seulement).
6. Documents à fournir : signature des webhooks Wave et CinetPay, position fiscale TVA (CGI 2026 art. 334).
