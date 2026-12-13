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
| GB-01 | `join_group_buy` comptait un participant **sans paiement** et pouvait déclarer le groupe réussi | Achat groupé = commande payée (`checkout_group_buy`) ; compté à la confirmation du paiement ; groupe lancé invisible jusqu'au paiement de son créateur ; ancienne fonction fermée | `supabase/tests/manual/group_buy_paid_scenarios.sql` : 36/36 | Appliqué (migration `20261202191252`) |
| GB-02 | Aucun lien entre achat groupé, commande et paiement ; aucun remboursement si le groupe échoue | Trigger sur `orders` ; clôture toutes les 5 min ; demande de remboursement intégral pour chaque payé | idem | Appliqué |
| GB-03 | Un vendeur pouvait préparer/expédier une commande groupée avant que le groupe soit complet | Garde sur `orders` et `order_groups` (`group_buy_not_complete`) | tests 13, 14, 23, 29 | Appliqué |
| GB-04 | Pas de prix groupé par produit côté vendeur | `products.group_price / group_target / group_duration_hours` + `set_product_group_offer` (code personnel exigé) | tests 32–36 | Appliqué |
| GB-05 | Durée des groupes choisie par le vendeur | Décision du propriétaire : **24 h pour tous** (contrainte en base) | test 37 | Appliqué (`20261202191636`) |
| GB-06 | Personne n'était prévenu de l'état d'un groupe | Notifications : lancé, nouvel acheteur, réussi (clients + fournisseur), non complété | tests 38–41 | Appliqué (`20261202191841`) |
| GB-07 | Le fournisseur et ses agents voyaient les commandes groupées incomplètes comme « à préparer » | État du groupe par commande (`seller_group_buy_order_states`) ; préparateur et livreur ne voient que les groupes complets | essai local : préparateur 3, manager 7 | Appliqué (`20261202192025`, `20261202192112`) |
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

Vérification en ligne après application : 3 colonnes produit, 3 colonnes participants, 8 fonctions, 3 déclencheurs, tâche de clôture toutes les 5 min ; un visiteur non connecté ne peut pas commander et un client ne peut pas clore un groupe.


1. Premier administrateur : après l'inscription du propriétaire dans l'App.
2. Données de démonstration : elles ont besoin d'un compte vendeur réel (une boutique est liée à un utilisateur) ; à créer après l'inscription du propriétaire, marquées « Démo ».
3. Lien d'invitation cliquable : l'invitation est aujourd'hui un message copié ; un lien qui ouvre directement l'App demande un nom de domaine.
4. Compiler et tester l'App avec Flutter (aucun SDK n'était disponible pour cet audit : contrôle de syntaxe seulement).
5. Documents à fournir : signature des webhooks Wave et CinetPay, position fiscale TVA (CGI 2026 art. 334).

## 6. Audit externe et interne (2 décembre, 21 h 50)

### Externe (ce qu'un inconnu peut faire sans compte)
| Point | Résultat |
|---|---|
| Tables lisibles sans compte | Catalogue public uniquement (produits actifs de boutiques vérifiées, catégories, promotions, menus…) ; aucune donnée client |
| Écriture sans compte | Faille `spatial_ref_sys` modifiable et vidable → **corrigée et vérifiée en ligne** (écriture anonyme refusée : read_only_reference_table) |
| Webhook CinetPay | Signature HMAC + re-vérification auprès de CinetPay (montant, devise) : conforme |
| Webhook Wave | Signature HMAC horodatée (5 min) : conforme. Amélioration possible : contrôler que le paiement ciblé est bien un paiement Wave |
| Page de retour de paiement | Aucune donnée sensible, lien encodé : conforme |
| Stockage | Seul `avatars` est public ; documents et preuves privés |
| Secrets dans l'App | Aucun : clés passées par `--dart-define`, `.env` ignoré |
| Android | Signature de publication obligatoire, pas de trafic en clair. À justifier sur Google Play : localisation en arrière-plan (livreurs) |
| Codes promo | Les codes actifs sont lisibles par tous : acceptable s'ils sont publics ; ne pas créer de codes « privés » |

### Interne
| Point | Résultat |
|---|---|
| Fonctions de l'App (plpgsql_check) | 0 erreur |
| App ↔ base | 154 fonctions, 152 jeux de paramètres, 264 colonnes : conformes |
| Prix d'achat groupé modifiable sans code par l'API | **Corrigé (SEC-02)** |
| Document vendeur créé « vérifié » par le vendeur | **Corrigé (SEC-03)** : toujours « en attente » |
| Index en double sur les achats groupés | **Supprimé (SEC-04)** |
| Liens profonds `marketplaceburkina://orders/…` (retour de paiement) | Normalisés dans le routeur ; lien d'invitation `marketplaceburkina://product/<id>?groupe=<id>` ajouté |
| Règles de lecture restaurant en double | Surcoût léger, sans risque : à fusionner plus tard |

### 2e passe (22 h)
| Point | Résultat |
|---|---|
| Codes de retrait / livraison à 6 chiffres sans limite d'essais (un livreur pouvait deviner le code client) | **Corrigé et vérifié en ligne** : 5 essais faux → blocage 30 min, admins prévenus |
| L'admin ne pouvait pas ouvrir les pièces des vendeurs | **Corrigé** : lecture admin sur le stockage `documents` |
| Code personnel (agents, admin) | Déjà protégé contre les essais répétés |
| Stockage : produits, boutiques, preuves de livraison, ordonnances | Règles par propriétaire / admin : conformes |

### 3e passe (22 h 10) — fonctionnement en arrière-plan
| Point | Résultat |
|---|---|
| Tâches planifiées (24 h) | Toutes réussies ; moniteur de santé en échec jusqu'à 11 h 55 (secret manquant), réparé depuis |
| **Prestataires de paiement** | **CinetPay et Wave non configurés : aucun paiement possible** → voir `docs/mise-en-service.md` |
| **Notifications push** | **Jamais envoyées** : secret `push_dispatch_secret` absent, fonction `dispatch-push-notifications` non déployée, Firebase non configuré (App et serveur) |
| Démarrage sans Firebase | Sans plantage : le push est simplement désactivé |
| Compilation Android | Plugin Google Services ajouté, activé seulement si `google-services.json` est présent |
| OpenAI | Non configuré : la modération manuelle des produits fonctionne |
