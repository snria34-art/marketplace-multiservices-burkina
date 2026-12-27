# Mise en service — ce qui reste à fournir par le propriétaire

État relevé le 2 décembre 2026 à 22 h par le moniteur de santé de la plateforme
(projet Supabase `piojnvhpqbyvaijzhatm`).

| Service | État | Conséquence |
|---|---|---|
| Base, authentification, stockage, fonctions | OK | — |
| **CinetPay** | **Non configuré** | Aucun paiement Orange Money / Moov Money possible |
| **Wave** | **Non configuré** | Aucun paiement Wave possible |
| **Firebase (FCM)** | **Non configuré** | Pas de notifications push (elles restent visibles dans l'App) |
| OpenAI | Non configuré | Pas d'analyse automatique des photos produits (la modération manuelle fonctionne) |
| Premier administrateur | Absent | Personne ne peut valider vendeurs, livreurs, produits, remboursements |
| Taux de commission global | Absent | Ventes réglées à 0 % (signalé chaque nuit par le contrôle des comptes) |

## 1. Paiements (bloquant)

Les clés se mettent **dans Supabase, jamais dans l'App ni dans une conversation** :
Supabase → projet → *Edge Functions* → *Secrets*.

| Secret | Où le trouver |
|---|---|
| `CINETPAY_API_KEY` | Espace marchand CinetPay → Intégration |
| `CINETPAY_SITE_ID` | Espace marchand CinetPay → Intégration |
| `CINETPAY_SECRET_KEY` | Espace marchand CinetPay → clé secrète (signature des notifications) |
| `WAVE_API_KEY` | Wave Business → Développeurs → clé API |
| `WAVE_WEBHOOK_SECRET` | Wave Business → Développeurs → Webhooks |

Adresses à déclarer chez les prestataires :

| Usage | Adresse |
|---|---|
| Notification CinetPay | `https://piojnvhpqbyvaijzhatm.supabase.co/functions/v1/cinetpay-webhook-v3` |
| Webhook Wave | `https://piojnvhpqbyvaijzhatm.supabase.co/functions/v1/wave-payment-webhook-v3` |
| Retour après paiement | `https://piojnvhpqbyvaijzhatm.supabase.co/functions/v1/payment-return` |

Après l'ajout des secrets, le moniteur de santé (toutes les 5 min) doit passer CINETPAY et WAVE à « UP ».

## 2. Notifications push (Firebase)

1. Créer un projet sur console.firebase.google.com, ajouter une App Android
   `com.marketplaceburkina.marketplace_multiservices_burkina` et une App iOS
   `com.marketplaceburkina.marketplaceMultiservicesBurkina`.
2. Télécharger `google-services.json` → `android/app/` ; `GoogleService-Info.plist` → `ios/Runner/`.
   (La compilation Android active Firebase automatiquement quand le fichier est présent.)
3. Firebase → Paramètres → Comptes de service → *Générer une clé privée* : mettre le contenu
   JSON dans le secret Supabase `FCM_SERVICE_ACCOUNT_JSON` et l'identifiant du projet dans `FCM_PROJECT_ID`.
4. Ensuite (à faire par l'assistant, avec accord) : déployer la fonction `dispatch-push-notifications`
   et créer le secret interne `push_dispatch_secret` utilisé par la base pour l'appeler.

## 3. Administration

1. S'inscrire dans l'App, puis communiquer l'e-mail ou le numéro utilisé : il sera nommé administrateur.
2. Dans l'App : Admin → *Finances et commissions* → fixer le taux de commission global.
3. Admin → *Valider vendeurs et livreurs* pour ouvrir les premières boutiques.

## 4. Publication Google Play

- Localisation : l'App ne demande plus la localisation en arrière-plan sur Android (`ACCESS_BACKGROUND_LOCATION` retiré). Le suivi GPS des livreurs passe par un service au premier plan avec notification ; déclarer ce service de type « localisation » dans la Play Console si elle le demande.
- Fournir le fichier `android/key.properties` et la clé de signature (voir `key.properties.example`).
