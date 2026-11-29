# Chantier unifié — mobilité, transport et prestataires (Burkina Faso)

Date de cadrage : 29 novembre 2026  
Dépôt audité : `snria34-art/marketplace-multiservices-burkina`  
Branche cible de référence : `main` (SHA observé : `e2e811854b2c618d3c1de10f74fd78420c3fcfdc`)  
Périmètre : état distant GitHub uniquement. Les modifications non commitées du Cloud Shell ne sont pas visibles par le connecteur et ne sont pas considérées comme intégrées.

## 1. Décision d'architecture

Ne pas recréer les verticales ni les tables existantes. La plateforme doit réutiliser les modules, profils, réservations, véhicules, trajets, missions et contrôles déjà en place, puis ajouter les workflows manquants de manière incrémentale.

Le chantier est organisé en domaines métier mais livré comme un programme coordonné :

- mobilité urbaine : taxi, moto-taxi, VTC, chauffeur privé ;
- location : propriétaires de véhicules, loueurs et agences ;
- transport interurbain : compagnies, opérateurs de bus, gares, trajets et billets ;
- fret/logistique : transporteurs, sociétés logistiques, marchandises ;
- livraison : coursiers, colis et suivi ;
- entretien/dépannage : mécaniciens auto/moto, garages et assistance ;
- gouvernance : configuration globale, catégories, zones, vérification, prix, commissions et annulations.

Les paiements actuels restent inchangés. Ne pas ajouter de sélecteur Wave/CinetPay, de nouveau fournisseur, de webhook ou de règle de remboursement dans ce chantier sans décision séparée. Ne pas appliquer les migrations à Supabase distant.

## 2. État distant confirmé

### Modules et navigation existants

- `VerticalModule.rides`, `rentals`, `freight` et `parcels` sont déjà déclarés dans `lib/features/verticals/data/vertical_repository.dart`.
- La page `VerticalDiscoveryPage` sait créer des demandes de trajet, des réservations de location, des demandes fret et colis.
- Les routes `/transport` et `/mechanics` sont déclarées dans `lib/core/routing/app_router.dart`.
- `TransportPage` et `TransportRepository` existent déjà ; ils listent les départs et les billets du client.
- `MechanicsPage` et `MechanicRepository` existent déjà ; la page liste des mécaniciens, envoie une demande avec localisation, lit les devis, accepte un devis et expose un contrôle de disponibilité/congé.
- Les verticales fret et colis ne doivent pas être dupliquées.

### Schéma et sécurité existants

- `platform_settings`, `feature_flags`, `service_categories` et `service_category_fields` existent dans la migration de configuration v4.
- `marketplace_modules` et la gestion admin d'activation des modules existent ; le tableau de bord appelle `admin_set_marketplace_module_enabled`.
- Le rôle enum initial comprend notamment `MECHANIC`, `TRANSPORT_COMPANY` et `DRIVER`.
- Le schéma comprend `transport_companies`, `transport_stations`, `transport_routes`, `transport_vehicles`, `transport_trips`, `transport_drivers`, `transport_bookings`, `transport_tickets`, `transport_checkins` et `transport_boarding_events`.
- Les tables mécanicien couvrent profils, services, disponibilités, congés, demandes, devis, interventions, évènements, avis et incidents.
- Les véhicules prestataires, inspections et incidents de sécurité disposent déjà de tables génériques.
- La validation serveur du billet vérifie le lien de la personne connectée avec la compagnie (propriétaire ou conducteur actif), refuse un billet non payable et verrouille le ticket avant le check-in afin de prévenir le double scan.
- Les contrôles de sécurité existants sont répartis entre RLS, RPC, helpers privés et migrations de durcissement. Toute nouvelle écriture doit suivre ce modèle et ne jamais s'appuyer uniquement sur l'interface.

### Lacunes visibles dans le dépôt distant

1. `TransportPage` reste minimaliste : choix du départ et saisie d'un nom ; elle n'expose pas un vrai formulaire de recherche par ville, compagnie, mois, jour, heure, passagers et siège.
2. `TransportRepository.create_transport_booking_secure` est appelé par Flutter, mais la dernière définition SQL observée crée une réservation sans insérer les lignes `transport_tickets`. La page « Mes billets » interroge précisément cette table : le billet durable ne peut donc pas être présenté par ce parcours dans cet état.
3. Le package Flutter ne déclare pas de bibliothèque QR ni de scanner caméra. Il n'y a pas de preuve d'une présentation QR/scanner opérationnelle dans l'application distante.
4. La validation RPC existe mais son intégration dans un écran de scan de gare, l'habilitation des agents par gare et l'expérience hors ligne ne sont pas établies.
5. Aucun workflow client d'annulation de billet de transport n'a été trouvé. Le remboursement générique actuel s'appuie sur les commandes e-commerce et ne constitue pas à lui seul un remboursement de billet de bus.
6. La table `platform_settings` existe, mais la recherche de code sur `main` n'a pas trouvé de vraie console administrateur de modification des réglages globaux. Le dashboard admin expose surtout les métriques et l'activation des modules ; `seller_settings_page.dart` reste un réglage du vendeur.
7. Le schéma fournit des profils de compagnie, conducteurs, mécaniciens, véhicules et documents vendeur ; les parcours complets d'inscription, dépôt de documents, décision d'administration et activation par type de prestataire ne sont pas démontrés par les écrans actuellement audités.
8. Les verticales taxi/moto et location utilisent une base existante, mais un catalogue prestataire unifié (type de conducteur, véhicule, zone, disponibilité, documents, offres, tarifs, mission et avis) reste à structurer.

## 3. Catégories métier à prendre en charge

Utiliser un référentiel de catégories indépendant du code de navigation :

| Domaine | Catégories |
|---|---|
| Rides | `taxi`, `moto_taxi`, `vtc_driver`, `private_chauffeur` |
| Rentals | `vehicle_owner`, `vehicle_rental_agency`, `self_drive_rental`, `chauffeur_rental` |
| Transport | `transport_company`, `bus_operator`, `intercity_carrier` |
| Freight | `freight_carrier`, `logistics_company`, `heavy_vehicle_operator` |
| Parcels | `courier`, `last_mile_delivery`, `pickup_point` |
| Mechanics | `auto_mechanic`, `motorcycle_mechanic`, `garage`, `roadside_assistance` |

Ne pas créer un nouveau rôle PostgreSQL pour chaque sous-catégorie. Conserver les rôles larges existants et associer des catégories métier vérifiées au profil. Une personne peut avoir plusieurs habilitations si l'administration les a validées.

## 4. Onboarding et conformité prestataires

Créer un parcours commun et réutilisable :

1. sélectionner un ou plusieurs types d'activité ;
2. créer ou compléter le profil professionnel ;
3. fournir identité, téléphone, zone d'activité et informations commerciales ;
4. déclarer les véhicules ou moyens opérationnels ;
5. téléverser les justificatifs dans un bucket privé ;
6. accepter les conditions applicables ;
7. soumettre à vérification ;
8. recevoir une décision motivée (validé, à compléter, rejeté, suspendu) ;
9. publier uniquement lorsque le profil et les documents requis sont valides.

Documents à configurer par catégorie, sans exiger un document non pertinent :

- conducteur : permis correspondant à la classe, pièce d'identité, photo/profil ;
- véhicule : carte grise, assurance, visite/contrôle technique lorsque requis, photos et immatriculation ;
- compagnie : documents d'existence légale et informations d'exploitation ;
- mécanicien/garage : identité, adresse/zone, spécialités, justificatifs professionnels disponibles ;
- livreur/coursier : identité, moyen de transport, justificatifs de conduite selon le véhicule.

Les documents doivent rester privés, avec accès par propriétaire et personnel administratif autorisé. Ne pas stocker de scans de pièces dans des colonnes JSON ou exposer des chemins signés en public. L'administration doit journaliser qui a validé/rejeté quoi et quand.

## 5. Billetterie bus : parcours cible

### Achat

1. choisir compagnie ou « toutes les compagnies » ;
2. sélectionner départ et destination ;
3. sélectionner date (mois, jour) et heure ;
4. filtrer les départs et voir les places restantes ;
5. choisir nombre de voyageurs et, si la compagnie gère les sièges, les sièges disponibles ;
6. saisir les noms des passagers ;
7. afficher le récapitulatif et le prix serveur ;
8. poursuivre le paiement par le parcours de paiement déjà en place, sans changement de fournisseur ;
9. ne marquer le billet comme payé/émis qu'après confirmation de paiement par le flux serveur faisant autorité.

### Billet et embarquement

- générer un ticket par passager/siège avec un identifiant aléatoire non devinable ;
- QR code contenant uniquement un identifiant de validation opaque (pas de nom, téléphone ou détail de paiement) ;
- afficher la compagnie liée au billet dans les communications ;
- présenter les informations compagnie, itinéraire, gare, jour, heure, passager, siège et statut ;
- à la gare, l'agent autorisé scanne le code ; la RPC vérifie compagnie, trajet, paiement, fenêtre d'embarquement et absence d'utilisation antérieure ;
- l'opération est atomique et journalise l'agent, le ticket, la gare, l'heure et le résultat ;
- un second scan retourne « déjà utilisé » et ne recrée pas un check-in ;
- après un scan accepté, afficher « Votre billet a été validé avec succès ! BON VOYAGE ! Que Dieu vous accompagne tout au long de votre voyage. Merci d'avoir choisi [nom de la compagnie]. Bon voyage à vous ! ».

Le nom affiché doit toujours provenir de `transport_companies.name` relié au billet, jamais du nom Marketplace.

### Annulations

La politique doit être affichée avant paiement, figée en snapshot au moment de l'achat et appliquée côté serveur. Proposition de valeurs de départ à confirmer par la plateforme et les compagnies : plus de 48 h : 100 % ; 24–48 h : 90 % ; 6–24 h : 75 % ; moins de 6 h : 50 % ; après départ ou après check-in : aucun remboursement automatique. Ces valeurs sont une proposition produit, non une règle légale ni une configuration active.

Ne pas invalider immédiatement un billet payé et ne pas promettre un remboursement tant qu'une opération de remboursement de transport n'est pas intégrée au registre financier et au fournisseur actuel. Concevoir un workflow explicite de demande, décision, réservation de siège, remboursement en attente, preuve de remboursement et audit. Bloquer toute double demande et tout double remboursement. Les annulations par compagnie doivent informer tous les passagers et fournir un flux de remboursement ou de reprogrammation correctement tracé.

## 6. Paramètres globaux administrateur

Réutiliser `platform_settings` comme stockage générique JSONB et `service_categories`/`service_category_fields` comme référentiel dynamique. Ne pas créer une deuxième table de paramètres concurrente.

La future console `/admin/platform-settings` doit fournir des écrans séparés et des RPC typées/allowlistées pour :

- identité plateforme, langue, devise et pays ;
- activation, ordre et configuration des modules ;
- catégories et champs de profil ;
- villes, zones de service et rayons ;
- documents requis et échéances ;
- paramètres d'acceptation et validation ;
- méthodes de tarification (forfait, distance, durée, devis, prix par siège/kg/km) ;
- commissions par module/catégorie, minimum/maximum et règle de calcul ;
- politiques de réservation, délai de confirmation, no-show et annulation ;
- textes de notification et messages de service ;
- critères d'avis et modération.

Valeurs de base à proposer pour le Burkina Faso : locale `fr-BF`, devise `XOF`, fuseau `Africa/Ouagadougou`, pays `BF`. Les premières zones proposées sont Ouagadougou et Bobo-Dioulasso, mais aucune zone ne doit devenir disponible avant validation des capacités réelles des prestataires.

Éviter les écritures directes libres sur `platform_settings` depuis Flutter : exposer une RPC administrative qui vérifie le compte actif, l'autorisation admin, une allowlist de clés, un schéma JSON, les bornes numériques et qui écrit un événement d'audit.

## 7. Machines d'état communes

Les missions urbaines, demandes mécanicien, fret et livraisons doivent avoir un historique d'évènements, mais conserver les contraintes propres à chaque métier. Cycle proposé :

`REQUESTED → QUOTED (si devis) → ACCEPTED → ASSIGNED → EN_ROUTE → ARRIVED → IN_PROGRESS → COMPLETED`

Transitions alternatives : `REJECTED`, `CANCEL_REQUESTED`, `CANCELLED`, `DISPUTED`, `EXPIRED`.

Les RPC côté serveur doivent valider la transition depuis l'état réel verrouillé et l'identité de l'acteur. Ne pas autoriser une mise à jour directe du statut depuis le client. La preuve de mission/livraison, horodatages, position géographique et motifs sont minimisés et limités aux personnes concernées.

## 8. Tarification et commissions

- Tous les montants sont exprimés en XOF et calculés côté serveur.
- Taxi/moto/VTC : tarif de base + distance + durée + éventuel minimum, avec devis serveur avant confirmation.
- Location : prix par jour/période, dépôt et options clairement séparés ; contrôle de chevauchement.
- Bus : prix par trajet/classe/siège ; capacité réservée atomiquement.
- Fret : devis basé sur poids/volume, distance, type de marchandise et contraintes.
- Coursier : zones, distance, taille/poids et délais.
- Mécanique : diagnostic/devis accepté avant intervention, puis montant final tracé.
- Commissions : règle explicite par module et catégorie, figée pour chaque réservation/transaction, et écriture idempotente au grand livre existant. Ne pas appliquer le grand livre vendeur aux billets sans cartographier leur flux financier.

Les valeurs de commission et tarifs doivent être configurables ; ne pas inventer de montants fixes nationaux.

## 9. Plan d'implémentation groupé

### Lot A — base et correction billetterie

Fichiers déjà ajoutés dans cette branche :
- `supabase/migrations/20261129113000_restore_transport_ticket_issuance.sql` : accepter le statut `RESERVED` et insérer un ticket par place au moment de la réservation ;
- `supabase/tests/database/transport_ticket_issuance_test.sql` : vérifier le statut, l'émission, le verrouillage de capacité et les privilèges.

À suivre :
- intégrer un état de paiement réel pour les réservations de transport uniquement après cartographie du paiement actuel ;
- générer/afficher les QR, puis ajouter le scanner de gare avec permission agent/compagnie ;
- ajouter les tests d'intégration paiement → billet et double scan.

### Lot B — Flutter transport/billets

- `lib/features/transport/data/transport_repository.dart` : recherche par route, compagnie, date, passagers ; détails billets ; demande d'annulation.
- `lib/features/transport/presentation/transport_page.dart` : recherche complète et réservation programmée.
- nouveau `transport_ticket_page.dart` : billet électronique, compagnie, QR, statut, conditions et action d'annulation.
- nouveau `transport_station_scanner_page.dart` : scanner réservé aux agents autorisés.
- packages QR/scanner à ajouter seulement après validation de leur compatibilité Flutter et mise à jour du lockfile sur un checkout local.

### Lot C — profils prestataires et mobilité

- nouveau référentiel SQL de catégories et exigences documentaires, réutilisant les profils existants ;
- migrations ciblées pour documents prestataires privés, revue administrative, habilitations conducteur et rattachement véhicule ;
- écran onboarding commun, puis vues adaptées Taxi/Moto/VTC, loueur, compagnie, fret, coursier et mécanicien ;
- enrichir les parcours existants sans dupliquer les tables `mechanics`, `transport_companies`, `transport_drivers`, `provider_vehicles`, `ride_requests` ou `vehicle_rentals`.

### Lot D — administration de plateforme

- nouveau `admin_platform_settings_page.dart` et route protégée `/admin/platform-settings` ;
- RPC d'écriture avec allowlist, validation stricte, compte actif et audit ;
- écrans pour modules, catégories, zones, pièces justificatives, horaires, tarifs, commissions et politiques de réservation ;
- conserver les contrôles d'administration et la gestion actuelle des modules.

### Lot E — sécurité, QA et finalisation

- RLS : propriétaire, client, prestataire, agent de gare, compagnie et admin strictement séparés ;
- tests pgTAP pour ownership, RPC, documents, statuts, capacité, annulation, idempotence et double scan concurrent ;
- tests Flutter widget/unitaires des formulaires, écrans, QR, scanner, annulation et navigation ;
- `flutter analyze`, `flutter test`, `supabase test db` sur environnement local isolé et builds CI ;
- audit final des migrations, policies, fonctions SECURITY DEFINER, journaux et secrets.

## 10. Critères d'acceptation

Le chantier ne peut être déclaré terminé que lorsque :

- chaque type de prestataire a un onboarding et un statut de vérification ;
- l'administration peut configurer zones, catégories, documents, tarifs, commissions et politiques sans édition SQL manuelle ;
- taxi, moto-taxi, VTC, location, bus, fret, coursier et mécanicien ont des parcours fonctionnels ;
- un billet de bus payé a exactement un ticket par passager, un QR opaque et un historique ;
- un agent autorisé peut scanner une seule fois ; les doubles scans et mauvais trajets sont refusés ;
- le nom de la compagnie est utilisé dans le message post-validation ;
- les demandes d'annulation respectent la politique snapshot et le remboursement est lié au flux financier vérifié ;
- aucun état ou montant financier ne peut être falsifié par le client ;
- toutes les migrations et tests passent en CI sur base locale ;
- aucun secret, données de production ou migration Supabase distante n'a été modifié.

## 11. Limites de cette PR

Cette PR est une livraison initiale en brouillon et non la finalisation de tous les lots. Elle ajoute le dossier de cadrage et corrige le défaut d'émission des lignes de billets dans le RPC de réservation. Elle ne prétend pas livrer le scanner caméra, l'interface QR, les annulations/remboursements bus, les écrans d'onboarding ni la console globale. Ces travaux nécessitent un checkout local pour les dépendances, les tests Flutter et la coordination avec les changements Cloud Shell inconnus.

La PR #6 reste séparée, ouverte et en brouillon ; elle n'est ni modifiée ni fusionnée. Aucune donnée Supabase distante, aucun secret, aucune configuration externe, aucun moyen de paiement et aucun déploiement n'est touché.


## 12. Extension ajoutée dans le second commit

La migration `20261129120000_seed_burkina_mobility_categories_and_defaults.sql` ajoute 12 catégories actives : taxi, moto-taxi, VTC/chauffeur privé, location de véhicules, compagnies de transport, bus/interurbain, fret/logistique, coursier/livraison, mécanicien auto, mécanicien moto, garage/réparation et dépannage routier.

Elle insère également, uniquement si les clés sont absentes, les valeurs de base `BF`, `XOF`, `fr-BF` et `Africa/Ouagadougou` dans `platform_settings`. Les valeurs existantes ne sont jamais écrasées. Aucune zone géographique n'est activée automatiquement et aucun réglage de paiement n'est touché.

Le test pgTAP associé vérifie la présence des 12 catégories et des quatre clés de configuration sans supposer que les valeurs d'une installation déjà configurée doivent être remplacées.


## 13. Extension ajoutée dans le troisième commit

Le backend dispose maintenant d'une première étape prudente pour l'annulation des billets : `transport_booking_cancellation_requests` et la RPC `request_transport_booking_cancellation`.

La RPC :
- exige un compte actif et l'identité du propriétaire de la réservation ;
- n'accepte que les réservations payées/émises dont le départ est futur ;
- refuse une demande si au moins un billet de la réservation a déjà été scanné ;
- empêche deux demandes actives pour la même réservation ;
- enregistre le motif et l'état de demande sans modifier le statut de réservation, les billets, les paiements ou les remboursements.

Cette étape ne vaut pas encore annulation effective ni remboursement. Il reste à ajouter l'écran client, la revue administrative/compagnie, la politique figée à l'achat et le raccordement au processus financier existant après audit. Le test associé est ajouté mais n'a pas été exécuté sur une base locale.


## 14. Correction du catalogue et évolution de l'accueil (29 novembre 2026)

Les policies historiques de lecture des produits et des boutiques interrogeaient directement `public.sellers` afin de vérifier la propriété d'une boutique. Avec les privilèges SQL minimaux des rôles API, cette dépendance peut provoquer `permission denied for table sellers (42501)` pendant le chargement du catalogue.

La migration `20261129133000_restore_public_catalog_after_seller_privilege_hardening.sql` remplace ces sous-requêtes par `private.auth_user_owns_shop(uuid)`, fonction `SECURITY DEFINER` limitée à l'utilisateur connecté, détenue par `postgres` et utilisant un `search_path` vide. Elle sépare la visibilité publique des boutiques et produits actifs/vérifiés de la lecture authentifiée du propriétaire ou d'un accès vendeur explicitement autorisé. Les opérations de création/modification utilisent le même contrôle propriétaire.

Les privilèges sur `public.sellers` sont limités par colonne : les clients anonymes peuvent uniquement référencer l'identifiant vendeur ; les utilisateurs authentifiés peuvent lire les colonnes de leur propre profil vendeur via RLS. Aucun accès anonyme à `user_id` ou au téléphone n'est accordé et aucune policy RLS n'est désactivée.

L'accueil Flutter ajoute une recherche par nom de produit, un bandeau promotionnel, des raccourcis avant la grille, une présentation plus dense des articles, les prix barrés/réductions lorsque `compare_at_price` est défini, et déplace les grands raccourcis de modules après le catalogue. Les détails SQL internes ne sont plus affichés tels quels au client.

Test associé : `supabase/tests/database/sellers_catalog_select_privileges_test.sql`. Il couvre l'activation RLS, les droits par colonne, le helper propriétaire et les policies lecture/écriture. Le test pgTAP et le build Flutter doivent encore être exécutés ; aucune migration n'a été appliquée à Supabase distant.


## 15. Achat groupé après paiement (29 novembre 2026)

### Règles de l'offre

- Le vendeur configure un prix groupé fixe, strictement inférieur au prix individuel, sur un produit actif.
- Le nombre minimum est de quatre acheteurs distincts au total ; le premier acheteur est comptabilisé.
- Les clics, vues, liens copiés et invitations ne sont jamais comptés comme des achats.
- Seules les commandes reliées à une offre groupée et confirmées payées par le webhook serveur sont comptabilisées.
- Le premier paiement confirmé initialise la fenêtre de 48 heures.
- Une offre existante qui a déjà atteint son seuil reste consultable et peut recevoir d'autres commandes au prix groupé.
- Le client peut commander sur une offre ouverte existante sans autorisation du créateur du groupe.
- Si le seuil n'est pas atteint à l'échéance, le traitement automatique annule les commandes non expédiées, libère les réservations de stock et crée une demande de remboursement intégral dans le ledger existant.

### Parcours client

1. Fiche produit : galerie, prix individuel, offre groupée fixe, nombre d'acheteurs confirmés et activité anonymisée.
2. Le client choisit « Commander au prix groupé » ; le panier doit contenir uniquement le produit de l'offre pour cette commande.
3. Le checkout crée la commande existante ; la RPC `prepare_group_buy_order` revalide le propriétaire, le produit, la campagne et le prix serveur, puis actualise les lignes et le total avant la création de la session de paiement.
4. Le webhook habituel confirme le paiement. Le trigger enregistre le véritable acheteur et démarre la fenêtre de 48 heures au premier paiement confirmé.
5. Dans les détails de la commande, l'état « Votre commande groupée est en attente » affiche les acheteurs payants, les places manquantes, l'échéance et le bouton « Partager le produit ».
6. L'activité publique renvoie uniquement l'étiquette générique « Acheteur confirmé » et l'heure ; elle ne révèle ni nom complet, ni téléphone, ni identifiant client.
7. Lorsque quatre acheteurs distincts sont confirmés, le regroupement passe à SUCCESS ; l'écran annonce « Regroupement réussi ».

### Annulation avant récupération par le livreur

- Le client peut annuler les commandes encore en attente de paiement ou payées/préparées/prêtes à être récupérées, si aucun colis de la commande n'a été récupéré par le livreur.
- Le formulaire propose des motifs prédéfinis et un commentaire facultatif.
- Le serveur verrouille les lignes dans l'ordre paiement, affectation, colis puis commande et vérifie à nouveau l'état avant toute mutation.
- Après récupération (PICKED_UP), pendant le trajet (IN_TRANSIT) ou après livraison, l'annulation directe est interdite ; le parcours de retour/litige existant s'applique.
- Si le paiement a été confirmé, le système crée une demande de remboursement du solde dû dans `public.refunds`. Un statut REQUESTED/PROCESSING ne signifie pas que le prestataire de paiement a déjà restitué l'argent : le suivi doit attendre la confirmation externe existante.
- Les acheteurs annulés sont retirés du compteur actif. Une campagne qui avait déjà atteint SUCCESS conserve son succès historique pour ne pas annuler les commandes restantes du groupe.

### Sécurité et vérification

Les tests pgTAP associés sont :
- `supabase/tests/database/paid_group_buy_order_lifecycle_test.sql`
- `supabase/tests/database/group_buy_campaign_discovery_and_activity_test.sql`
- `supabase/tests/database/group_buy_waiting_status_and_expiry_worker_test.sql`
- `supabase/tests/database/customer_cancel_before_pickup_and_refund_queue_test.sql`

Ces tests ont été écrits mais doivent encore être exécutés sur une base locale isolée. Aucun déploiement Supabase distant, aucune migration de production et aucun remboursement réel ne sont effectués par cette branche.

## 16. Limites avant activation en production

- Appliquer les migrations dans l'ordre sur une base Supabase de test, puis exécuter tous les tests pgTAP.
- Vérifier sur sandbox les paiements, les callbacks idempotents, les achats groupés à plusieurs comptes et la remise à jour du compteur après annulation.
- Confirmer la configuration de `pg_cron` ; si l'extension n'est pas disponible, fournir un ordonnanceur fiable pour appeler le worker d'expiration.
- Raccorder le statut REQUESTED au processus de remboursement existant et tester la confirmation réelle par le prestataire ; ne pas marquer un remboursement COMPLETED sur simple insertion SQL.
- Valider la compilation et les tests Flutter sur le checkout de l'utilisateur avant fusion. Les changements locaux Cloud Shell non poussés ne sont pas visibles dans cette PR et devront être réconciliés.


### Garde-fou de préparation et de départ

La migration `20261129153000_block_group_buy_dispatch_until_success.sql` ajoute des triggers serveur sur les commandes, groupes de commandes, colis et affectations de livraison. Toute transition vers préparation, prêt à récupérer, affectation, prise en charge ou livraison est refusée pour une commande groupée tant que le lien de commande n'est pas PAID et que la campagne n'est pas SUCCESS. Ce garde-fou couvre les RPC habituelles et les mises à jour directes qui passeraient par ces tables.

Test associé : `supabase/tests/database/group_buy_dispatch_guard_test.sql`.


### Annulation des commandes non payées et expiration après confirmation vendeur

La migration `20261129154000_close_group_buy_slots_on_unpaid_order_cancellation.sql` ajoute un trigger de synchronisation : dès qu'une commande passe à CANCELLED, tout lien d'achat groupé encore PENDING_PAYMENT passe à CANCELLED. Cela couvre l'annulation client, l'échec du paiement et le worker d'expiration ; une capture tardive reste traitée par le webhook existant comme un remboursement à mettre en file, sans ressusciter le groupe.

Le worker d'expiration annule aussi le parent de commande quand il est dans l'un des états PENDING_PAYMENT, PAID, CONFIRMED, PREPARING ou READY_FOR_PICKUP, tant qu'aucun colis n'a été récupéré/expédié. Le test pgTAP vérifie explicitement les états CONFIRMED, PREPARING et READY_FOR_PICKUP.

Le workflow GitHub `Supabase database tests` est désormais déclenché automatiquement sur les PR qui touchent aux migrations, tests SQL ou configuration Supabase. Il lance Supabase local, applique les migrations et exécute les tests pgTAP ; il n'utilise aucune base distante.
