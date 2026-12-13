# Publication sur Google Play

Tout ce qui peut être préparé à l'avance est dans le dépôt :

| Élément | Emplacement |
|---|---|
| Icône 512 × 512 | `store/play/icone-512.png` |
| Bannière 1024 × 500 | `store/play/banniere-1024x500.png` |
| Textes de la fiche | ci-dessous |
| Réponses « Sécurité des données » | ci-dessous |
| Politique de confidentialité | `docs/legal/politique-de-confidentialite.md` (à compléter avec les infos de la société) |
| Construction de l'AAB signé | workflow GitHub « Publication Google Play (AAB signé) » |
| Création de la clé d'envoi | `mp cle-play` dans Cloud Shell |

## Étapes du propriétaire

1. **Compte développeur** : https://play.google.com/console (25 $ une seule fois, pièce d'identité demandée par Google).
2. **Clé d'envoi** : dans Cloud Shell, tapez `mp maj` puis `mp cle-play`. Téléchargez le dossier `~/cle-play-store` et gardez-le en lieu sûr (clé USB et Google Drive personnel).
3. **Secrets GitHub** : dépôt → Settings → Secrets and variables → Actions → New repository secret. Créez `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEY_ALIAS`, `ANDROID_KEYSTORE_PASSWORD` et `ANDROID_KEY_PASSWORD` avec les valeurs du dossier. Ne les envoyez jamais dans une discussion.
4. **Construire** : onglet Actions → « Publication Google Play (AAB signé) » → Run workflow → version `1.0.0`. Le fichier `.aab` se télécharge dans « Artifacts » en bas de la page du run.
5. **Play Console** : Créer une application → nom « Marketplace Burkina », langue Français, Application, Gratuite.
6. **Test interne d'abord** : Tester → Test interne → Créer une version → déposer le `.aab`. Ajoutez vos adresses e-mail de testeurs.
7. **Test fermé obligatoire** (comptes personnels créés après nov. 2023) : 12 testeurs pendant 14 jours avant de pouvoir publier en production.
8. **Production** : fiche remplie, questionnaires remplis, puis « Envoyer pour examen ».

## Fiche Play Store

**Nom (30 car.)** : Marketplace Burkina

**Description courte (80 car.)** :
Achetez local au Burkina : achat groupé, restaurants et livraison à domicile.

**Description complète** :

Marketplace Multiservices Burkina réunit les fournisseurs, les restaurants et les livreurs du Burkina Faso dans une seule application.

🛒 Achat en ligne
• Produits du Faso et du quotidien : alimentation, mode, karité, téléphonie, solaire…
• Prix dégressifs selon la quantité et achat groupé : plus on est nombreux, moins on paie.
• Paiement Mobile Money ou à la livraison, selon la boutique.

🍽️ Restaurants
• Commandez vos plats et choisissez vos accompagnements, suppléments et boissons.
• Plat du jour, horaires d'ouverture et note pour la cuisine.

🛵 Livraison
• Suivi de la commande jusqu'à votre porte.
• Litiges arbitrés par la plateforme.

🔒 Confiance
• Fournisseurs et livreurs vérifiés (pièce d'identité et photo).
• Votre numéro de téléphone n'est jamais communiqué aux boutiques.

Vous êtes fournisseur ? Ouvrez votre boutique depuis l'application, ajoutez vos produits et vos vendeurs.

**Catégorie** : Shopping
**Coordonnées** : e-mail de contact obligatoire, site web facultatif.
**Captures d'écran** : 2 à 8 captures de téléphone (accueil, page produit, panier, restaurant). Elles peuvent être prises sur le téléphone avec l'APK de test.

## Questionnaire « Sécurité des données »

- Données chiffrées en transit : **Oui** (HTTPS).
- L'utilisateur peut demander la suppression de son compte : **Oui** (Moi → Paramètres, ou par e-mail au support).
- Données collectées :

| Type | Collecté | Partagé | Obligatoire | Finalité |
|---|---|---|---|---|
| Nom | Oui | Non | Oui | Fonctionnement, gestion du compte |
| Adresse e-mail | Oui | Non | Oui | Gestion du compte |
| Numéro de téléphone | Oui | Non | Non | Gestion du compte, livraison |
| Adresse | Oui | Oui (livreur) | Oui pour commander | Fonctionnement |
| Position précise | Oui | Oui (livreur) | Non (livreurs : oui) | Fonctionnement |
| Historique d'achat | Oui | Non | Oui | Fonctionnement |
| Informations de paiement | Non (traitées par CinetPay / Wave) | — | — | — |
| Photos (pièce d'identité, visage) | Oui, fournisseurs et livreurs | Non | Oui pour eux | Prévention de la fraude, sécurité |
| Messages dans l'app | Oui | Non | Non | Fonctionnement |
| Identifiants de l'appareil (notifications) | Oui | Non | Non | Fonctionnement |

- **Position en arrière-plan** : déclarer la fonctionnalité « suivi du livreur pendant une livraison en cours » et fournir une courte vidéo de démonstration (exigence Google).
- **Classification du contenu** : questionnaire IARC → Achats, pas de violence → classé « Tout public ».
- **Public cible** : 18 ans et plus.
- **Annonces** : Non.

## Apple (plus tard)

Compte Apple Developer 99 $/an et un Mac ou un service de build iOS. Le workflow `ios-build.yml` construit déjà la version de test simulateur.
