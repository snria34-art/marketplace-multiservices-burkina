/// Textes juridiques affichés dans l'App.
/// Les informations de l'exploitant se remplissent en un seul endroit :
/// [LegalInfo] ci-dessous. Tant qu'un champ est vide, le texte garde
/// le repère entre crochets. Le texte doit être relu par un juriste.
library;

/// Informations de l'exploitant et délais, à compléter dès validation.
abstract final class LegalInfo {
  static const raisonSociale = '';
  static const formeJuridique = '';
  static const capitalFcfa = '';
  static const rccm = '';
  static const ifu = '';
  static const adresseSiege = '';
  static const emailContact = '';
  static const telephone = '';
  static const dpoNom = '';
  static const dpoEmail = '';
  static const conservationGps = '';
  static const conservationMessages = '';
  static const delaiRemiseEspeces = '';
  static const delaiRemboursement = '';
  static const delaiDecisionLitige = '';
}

/// Valeur renseignée, ou le repère « [à compléter] » tant qu'elle est vide.
String legalField(String value, String placeholder) =>
    value.trim().isEmpty ? '[$placeholder]' : value.trim();

/// Vrai tant qu'au moins une information de l'exploitant manque.
bool get legalInfoIncomplete => [
      LegalInfo.raisonSociale, LegalInfo.formeJuridique, LegalInfo.capitalFcfa,
      LegalInfo.rccm, LegalInfo.ifu, LegalInfo.adresseSiege,
      LegalInfo.emailContact, LegalInfo.telephone, LegalInfo.dpoNom,
      LegalInfo.dpoEmail, LegalInfo.conservationGps, LegalInfo.conservationMessages,
      LegalInfo.delaiRemiseEspeces, LegalInfo.delaiRemboursement, LegalInfo.delaiDecisionLitige,
    ].any((v) => v.trim().isEmpty);

const kTermsVersion = '2026-12-18';

final kCompanyPlaceholders = '''
Exploitant : ${legalField(LegalInfo.raisonSociale, 'Raison sociale')}, ${legalField(LegalInfo.formeJuridique, 'forme juridique')} au capital de ${legalField(LegalInfo.capitalFcfa, 'montant')} FCFA
RCCM : ${legalField(LegalInfo.rccm, 'numéro')} — IFU : ${legalField(LegalInfo.ifu, 'numéro')}
Siège : ${legalField(LegalInfo.adresseSiege, 'adresse complète')}, Burkina Faso
Contact : ${legalField(LegalInfo.emailContact, 'e-mail')} — ${legalField(LegalInfo.telephone, 'téléphone')}''';

final kTermsText = '''
CONDITIONS GÉNÉRALES D’UTILISATION ET DE VENTE
Version du 18 décembre 2026

$kCompanyPlaceholders

1. Objet
Marketplace Multiservices Burkina (« la Plateforme ») met en relation des acheteurs et des vendeurs indépendants (« Boutiques ») et organise le paiement, la livraison et le service après-vente des commandes passées en ligne. La Plateforme n’est pas le vendeur des produits proposés par les Boutiques, sauf mention contraire.

2. Compte
L’utilisateur doit être majeur ou disposer de l’accord de son représentant légal. Il fournit des informations exactes et protège ses identifiants et son code personnel. Toute action réalisée avec son compte est réputée faite par lui. La Plateforme peut suspendre un compte en cas de fraude, d’abus ou de non-respect des présentes conditions.

3. Commandes et prix
Les prix sont affichés en francs CFA (XOF), toutes taxes applicables comprises. Les prix de gros (paliers), minimums de commande et coupons s’appliquent selon les conditions affichées au moment du paiement. La commande est ferme une fois le mode de paiement proposé validé (paiement à la livraison ou autre moyen disponible dans l’application).

4. Achats groupés
Un achat groupé dure 24 heures. Il est réussi lorsque le nombre d’acheteurs ayant payé atteint l’objectif. S’il échoue, la commande de chaque participant n’est pas exécutée ; les modalités éventuelles de remboursement sont communiquées par la Plateforme.

5. Paiement
Lorsque des paiements en ligne sont proposés, ils sont traités par des prestataires agréés ; la Plateforme ne conserve pas les données complètes de carte ou de compte Mobile Money. Les sommes dues aux Boutiques leur sont reversées après la livraison, selon les conditions en vigueur.

6. Livraison
Le délai de préparation indiqué par la Boutique et le délai de livraison sont donnés à titre indicatif. La remise du colis est confirmée par un code de livraison communiqué à l’acheteur : ne le donnez au livreur qu’à réception du colis.

7. Annulation, retours, remboursements
Une Boutique peut refuser une commande en indiquant le motif. L’acheteur peut demander le retour d’un article dans les 7 jours suivant la livraison, à condition que l’article soit en bon état. Un article retourné en mauvais état n’est pas accepté. Les frais de retour sont à la charge de l’acheteur, sauf si l’article est défectueux, non conforme ou erroné : ils sont alors à la charge de la Boutique. Les détails figurent dans le Règlement de la marketplace. Les modalités de remboursement sont confirmées par la Plateforme après examen de la demande. En cas de problème, contactez l’assistance depuis l’application.

8. Litiges
En cas de désaccord, l’acheteur ouvre un litige depuis sa commande. L’administration examine les échanges et les preuves, peut associer la Boutique, puis rend une décision motivée. Cette procédure ne prive pas les parties de leurs recours légaux.

9. Obligations des Boutiques
Les Boutiques garantissent la légalité, la conformité et la description exacte de leurs produits, respectent les prix affichés, préparent les commandes dans le délai annoncé et répondent aux messages des clients. Les produits interdits par la loi burkinabè ou par la charte de la Plateforme sont refusés. Les Boutiques sont responsables de leurs employés et des actions faites avec leurs comptes.

10. Messages et avis
Les échanges doivent rester courtois. Les avis doivent refléter une expérience réelle. La Plateforme peut retirer un contenu illicite, injurieux ou trompeur.

11. Responsabilité
La Plateforme fait ses meilleurs efforts pour assurer la disponibilité du service, sans garantie d’absence d’interruption. Sa responsabilité est limitée aux dommages directs résultant d’un manquement prouvé à ses obligations.

12. Données personnelles
Le traitement des données est décrit dans la Politique de confidentialité, qui fait partie des présentes conditions. Le Règlement de la marketplace en fait également partie.

13. Modification
Les présentes conditions peuvent évoluer ; la nouvelle version est présentée dans l’App et doit être acceptée pour continuer à commander.

14. Droit applicable
Les présentes conditions sont soumises au droit burkinabè. À défaut d’accord amiable, les tribunaux compétents de Ouagadougou sont saisis.
''';

final kPrivacyText = '''
POLITIQUE DE CONFIDENTIALITÉ
Version du 3 décembre 2026

$kCompanyPlaceholders
Délégué à la protection des données : ${legalField(LegalInfo.dpoNom, 'nom')} — ${legalField(LegalInfo.dpoEmail, 'e-mail')}

Cette politique décrit comment la Plateforme traite vos données personnelles, conformément à la loi n° 037-2026/ALP portant protection des personnes à l’égard du traitement des données à caractère personnel. L’autorité de contrôle est l’Autorité de régulation de la communication et du traitement des données à caractère personnel (ARCOD).

1. Données collectées
• Compte : e-mail, téléphone, nom, photo de profil, code personnel (conservé sous forme chiffrée).
• Commandes : adresses de livraison (avec position GPS si vous la donnez), produits achetés, montants, références de paiement fournies par le prestataire.
• Messages : échanges avec les Boutiques, le support et dans les litiges ; photos et preuves envoyées.
• Fournisseurs et livreurs (vérification d’identité) : nom, type et numéro de pièce, photos recto et verso de la pièce et photo du visage prises avec l’appareil photo. Ces photos sont stockées dans un espace privé et ne sont visibles que par vous et les administrateurs de la Plateforme.
• Fournisseurs : informations de la boutique, registre de commerce, coordonnées de versement.
• Livreurs : pièces justificatives et position GPS pendant les missions, y compris lorsque l’App est en arrière-plan, uniquement pendant une mission en cours.
• Technique : identifiant de l’appareil pour les notifications (Firebase Cloud Messaging), journaux de sécurité.

2. Finalités et bases légales
Exécuter les commandes, paiements, livraisons et remboursements (contrat) ; prévenir la fraude et sécuriser les comptes (intérêt légitime) ; tenir la comptabilité (obligation légale) ; envoyer des notifications de service et, avec votre accord, des offres.

3. Destinataires
La Boutique concernée (votre nom et ce qui est nécessaire pour préparer la commande ; votre numéro de téléphone n’est jamais communiqué aux boutiques ni à leurs vendeurs), le livreur assigné, les prestataires de paiement (CinetPay, Wave), l’hébergeur des données (Supabase), le service de notifications (Google Firebase), et les autorités lorsque la loi l’exige. Aucune donnée n’est vendue.

4. Transferts hors du Burkina Faso
Certains prestataires hébergent les données hors du Burkina Faso. Ces transferts sont encadrés par des garanties contractuelles et effectués dans le respect de la loi et des formalités auprès de l’ARCOD.

5. Durées de conservation
Compte : tant qu’il est actif. Commandes et pièces comptables : 10 ans (anonymisées après suppression du compte). Positions GPS des livreurs : ${legalField(LegalInfo.conservationGps, 'durée, par exemple 90 jours')}. Messages : ${legalField(LegalInfo.conservationMessages, 'durée')}. Journaux de sécurité : 12 mois.

6. Vos droits
Accès, rectification, opposition, effacement et limitation. Vous pouvez demander la suppression de votre compte depuis l’App (Moi → Paramètres → Supprimer mon compte) ou par e-mail à ${legalField(LegalInfo.dpoEmail.isEmpty ? LegalInfo.emailContact : LegalInfo.dpoEmail, 'e-mail')}. Vous pouvez saisir l’ARCOD si vous estimez que vos droits ne sont pas respectés.

7. Sécurité
Chiffrement des échanges, contrôle d’accès par rôle, code personnel pour les actions sensibles, journalisation et notification des violations de données à l’ARCOD et aux personnes concernées dans les conditions prévues par la loi.

8. Mineurs
Le service n’est pas destiné aux mineurs sans l’accord de leur représentant légal.

9. Modification
Toute modification importante est signalée dans l’App.
''';

const kRulesVersion = '2026-12-18';

final kRulesText = '''
RÈGLEMENT DE LA MARKETPLACE
Version du 18 décembre 2026

$kCompanyPlaceholders

Ce règlement complète les Conditions générales. Il fixe les règles que doivent respecter tous les utilisateurs : clients, fournisseurs et vendeurs (« Boutiques »), prestataires de services, livreurs et administrateurs. En utilisant l’App, vous l’acceptez.

1. Règles pour tous
• Un compte par personne ou par entreprise, avec des informations exactes et à jour.
• Rester courtois dans les messages, les avis, les appels et à la livraison. Les insultes, menaces, propos discriminatoires et le harcèlement sont interdits.
• Toute commande, tout paiement et tout échange liés à une offre vue sur la Plateforme passent par l’App. Proposer ou accepter de conclure la vente en dehors de l’App pour éviter la commission ou la protection de la Plateforme est interdit : vous perdez alors l’aide en cas de litige.
• Ne jamais communiquer son mot de passe, son code personnel ou un code reçu par SMS ou par e-mail. Le personnel de la Plateforme ne vous les demandera jamais.
• Les faux comptes, faux avis, fausses commandes et fausses réclamations sont interdits.
• Signalez tout abus depuis l’App (Aide) ou à l’adresse ${legalField(LegalInfo.emailContact, 'e-mail de contact')}.

2. Clients
• Passez commande uniquement si vous comptez la recevoir et la payer.
• Paiement à la livraison : soyez joignable et présent au créneau prévu, et payez le montant affiché dans l’App, ni plus ni moins. Ne payez jamais un livreur pour une commande que vous n’avez pas reçue.
• Remettez le code de livraison au livreur seulement après avoir reçu et vérifié le colis (état de l’emballage, nombre d’articles).
• Après trois refus de colis sans motif valable, la Plateforme peut retirer le paiement à la livraison sur le compte.
• Les avis doivent décrire votre propre expérience. Les photos doivent montrer l’article reçu.

3. Fournisseurs et vendeurs (Boutiques)
• La Boutique vérifie son identité (pièce et photo du visage) et, pour une entreprise, fournit son registre de commerce. Elle reste responsable de ses vendeurs et employés.
• Chaque produit est décrit honnêtement : vraies photos, prix, état (neuf, occasion), caractéristiques, origine, date de péremption pour les produits alimentaires et les cosmétiques.
• Le prix affiché, les prix de gros par paliers, les minimums de commande, les coupons et les achats groupés annoncés sont respectés. Le prix d’une commande ne change plus après sa validation.
• Le stock est tenu à jour. Une commande est acceptée ou refusée avec un motif dans les 24 heures, puis préparée dans le délai annoncé (48 heures au plus si rien n’est indiqué).
• La Boutique répond aux messages des clients dans les 24 heures.
• La Boutique choisit son forfait : commission sur chaque vente, ou abonnement mensuel. Les taux et prix en vigueur sont affichés dans l’Espace vendeur avant tout choix.
• Les sommes des ventes sont versées après la livraison et la fin du délai de retour, déduction faite de la commission ou des frais prévus. Elles peuvent être retenues pendant un litige ou une enquête pour fraude.
• Il est interdit de copier les photos ou textes d’une autre Boutique, de créer plusieurs boutiques pour contourner une sanction et de demander au client de retirer un avis.

4. Prestataires de services (location, beauté, services à domicile, transport, immobilier, formations…)
• Le prestataire a les diplômes, permis, autorisations et assurances exigés par la loi pour son activité, et peut les montrer à la Plateforme sur demande.
• Le tarif annoncé, ce qu’il comprend et la durée sont indiqués avant la réservation. Tout supplément doit être accepté par le client dans l’App avant d’être fait.
• Le prestataire est ponctuel. Une annulation de sa part se fait au moins 24 heures à l’avance, sauf cas de force majeure.
• Pour l’immobilier, seuls les propriétaires ou les agents qu’ils ont mandatés publient une annonce, et aucun frais de visite n’est demandé hors de l’App.

5. Livreurs
• Le livreur vérifie son identité et dispose d’un permis et d’un véhicule en règle lorsque la loi l’exige.
• Il prend uniquement les missions qu’il peut terminer, reste joignable pendant la mission et partage sa position seulement pendant la mission en cours.
• Il photographie le colis au retrait, ne l’ouvre jamais et ne le confie à personne d’autre que le destinataire ou le point relais prévu.
• La livraison n’est confirmée qu’avec le code donné par le client. Il est interdit de le demander avant la remise du colis.
• L’argent encaissé à la livraison appartient à la Plateforme et aux Boutiques. Il est remis selon les instructions de la Plateforme dans un délai de ${legalField(LegalInfo.delaiRemiseEspeces, 'délai, par exemple 24 heures')}.
• Il est interdit de réclamer au client un montant supérieur à celui affiché dans l’App.

6. Produits et services interdits
Sont interdits sur la Plateforme, en plus de tout ce que la loi burkinabè interdit :
• armes, munitions, explosifs, feux d’artifice et leurs pièces ;
• drogues, stupéfiants et matériel destiné à leur consommation ;
• médicaments, sauf par des pharmacies et établissements agréés et dans le respect de la réglementation ;
• produits contrefaits, piratés, volés ou d’origine douteuse ;
• espèces animales et végétales protégées, ivoire, peaux et trophées ;
• alcool et tabac vendus à des mineurs ;
• contenus et services à caractère sexuel ;
• faux documents, faux diplômes, pièces d’identité, cartes SIM déjà enregistrées au nom d’un autre ;
• produits périmés, rappelés ou dangereux pour la santé ;
• jeux d’argent, loteries et placements promettant des gains ;
• données personnelles, comptes et codes d’accès d’autres personnes ;
• tout service illégal ou qui porte atteinte à la dignité des personnes.
La Plateforme tient une liste de mots interdits et retire sans délai toute annonce qui ne respecte pas ces règles.

7. Retours et remboursements
• L’acheteur peut demander un retour depuis sa commande dans l’App, dans le délai affiché sur la fiche de l’article (7 jours après la livraison si rien d’autre n’est indiqué).
• L’article est rendu complet, dans son emballage d’origine et en bon état.
• Ne sont pas repris, sauf défaut ou erreur : denrées périssables et plats préparés, produits d’hygiène et cosmétiques ouverts, sous-vêtements, articles faits sur mesure, contenus numériques déjà téléchargés, cartes de recharge.
• Article défectueux, non conforme, abîmé ou erroné : les frais de retour sont à la charge de la Boutique. Dans les autres cas, ils sont à la charge de l’acheteur.
• Lorsqu’un remboursement est accordé après examen, il est fait dans les ${legalField(LegalInfo.delaiRemboursement, 'délai, par exemple 7 jours')} suivant la réception et la vérification de l’article retourné, par le même moyen que le paiement ou en avoir dans l’App si l’acheteur l’accepte.
• Colis jamais livré : l’acheteur ne paie rien s’il a choisi le paiement à la livraison ; s’il a payé en ligne, sa demande de remboursement est traitée en priorité.

8. Litiges
• L’acheteur ouvre un litige depuis sa commande, au plus tard à la fin du délai de retour, ou à tout moment si le colis n’est jamais arrivé. Il joint ses preuves (photos, messages).
• La Boutique, le prestataire ou le livreur concerné répond dans les 72 heures avec ses propres preuves. Le délai restant est affiché dans le litige.
• L’administration examine le dossier et rend une décision motivée dans les ${legalField(LegalInfo.delaiDecisionLitige, 'délai, par exemple 7 jours')}. Elle peut ordonner un remboursement total ou partiel, un échange ou le rejet de la demande.
• Pendant le litige, les sommes concernées ne sont pas versées à la Boutique.
• Cette procédure ne prive personne de ses recours devant les tribunaux.

9. Sanctions
Selon la gravité et la répétition, la Plateforme peut : adresser un avertissement, réduire la visibilité d’une boutique ou d’une annonce, retirer une annonce, suspendre temporairement un compte, le fermer définitivement, et retenir les sommes liées à une fraude prouvée. Sauf urgence (fraude, danger, produit illégal), la personne est prévenue et peut donner sa version avant la décision. Les faits pouvant constituer une infraction peuvent être signalés aux autorités.

10. Modification
Ce règlement peut évoluer. La nouvelle version est présentée dans l’App avec sa date ; la poursuite de l’utilisation vaut acceptation.
''';
