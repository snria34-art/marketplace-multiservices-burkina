/// Textes juridiques affichés dans l'App.
/// Les éléments entre crochets [ ] doivent être complétés par l'exploitant
/// (raison sociale, RCCM, IFU, adresse, contact) et le texte relu par un juriste.
const kTermsVersion = '2026-12-03';

const kCompanyPlaceholders = '''
Exploitant : [Raison sociale], [forme juridique] au capital de [montant] FCFA
RCCM : [numéro] — IFU : [numéro]
Siège : [adresse complète], Burkina Faso
Contact : [e-mail] — [téléphone]''';

const kTermsText = '''
CONDITIONS GÉNÉRALES D’UTILISATION ET DE VENTE
Version du 3 décembre 2026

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
Une Boutique peut refuser une commande en indiquant le motif. L’acheteur peut demander le retour d’un article dans les 7 jours suivant la livraison, à condition que l’article soit en bon état. Un article retourné en mauvais état n’est pas accepté. Les frais de retour sont à la charge de l’acheteur. Les modalités de remboursement sont confirmées par la Plateforme après examen de la demande. En cas de problème, contactez l’assistance depuis l’application.

8. Litiges
En cas de désaccord, l’acheteur ouvre un litige depuis sa commande. L’administration examine les échanges et les preuves, peut associer la Boutique, puis rend une décision motivée. Cette procédure ne prive pas les parties de leurs recours légaux.

9. Obligations des Boutiques
Les Boutiques garantissent la légalité, la conformité et la description exacte de leurs produits, respectent les prix affichés, préparent les commandes dans le délai annoncé et répondent aux messages des clients. Les produits interdits par la loi burkinabè ou par la charte de la Plateforme sont refusés. Les Boutiques sont responsables de leurs employés et des actions faites avec leurs comptes.

10. Messages et avis
Les échanges doivent rester courtois. Les avis doivent refléter une expérience réelle. La Plateforme peut retirer un contenu illicite, injurieux ou trompeur.

11. Responsabilité
La Plateforme fait ses meilleurs efforts pour assurer la disponibilité du service, sans garantie d’absence d’interruption. Sa responsabilité est limitée aux dommages directs résultant d’un manquement prouvé à ses obligations.

12. Données personnelles
Le traitement des données est décrit dans la Politique de confidentialité, qui fait partie des présentes conditions.

13. Modification
Les présentes conditions peuvent évoluer ; la nouvelle version est présentée dans l’App et doit être acceptée pour continuer à commander.

14. Droit applicable
Les présentes conditions sont soumises au droit burkinabè. À défaut d’accord amiable, les tribunaux compétents de Ouagadougou sont saisis.
''';

const kPrivacyText = '''
POLITIQUE DE CONFIDENTIALITÉ
Version du 3 décembre 2026

$kCompanyPlaceholders
Délégué à la protection des données : [nom] — [e-mail]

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
Compte : tant qu’il est actif. Commandes et pièces comptables : 10 ans (anonymisées après suppression du compte). Positions GPS des livreurs : [durée, par exemple 90 jours]. Messages : [durée]. Journaux de sécurité : 12 mois.

6. Vos droits
Accès, rectification, opposition, effacement et limitation. Vous pouvez demander la suppression de votre compte depuis l’App (Moi → Paramètres → Supprimer mon compte) ou par e-mail à [e-mail]. Vous pouvez saisir l’ARCOD si vous estimez que vos droits ne sont pas respectés.

7. Sécurité
Chiffrement des échanges, contrôle d’accès par rôle, code personnel pour les actions sensibles, journalisation et notification des violations de données à l’ARCOD et aux personnes concernées dans les conditions prévues par la loi.

8. Mineurs
Le service n’est pas destiné aux mineurs sans l’accord de leur représentant légal.

9. Modification
Toute modification importante est signalée dans l’App.
''';

/// Remplace les crochets des textes légaux par les mentions de l'exploitant
/// saisies par l'administration. Une mention absente est omise : aucun
/// crochet n'est montré aux utilisateurs.
String fillCompanyInfo(String text, Map<String, dynamic> info) {
  String? v(String key) {
    final value = info[key]?.toString().trim() ?? '';
    return value.isEmpty ? null : value;
  }

  String join(List<String?> parts, String sep) =>
      parts.whereType<String>().join(sep);

  final name = v('name');
  final capital = num.tryParse(v('capital') ?? '');
  final capitalText = capital == null
      ? null
      : 'au capital de ${capital.round().toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ' ')} FCFA';
  final lines = <String>[
    name == null
        ? 'Exploitant : Marketplace Multiservices Burkina (mentions légales en cours de publication)'
        : 'Exploitant : ${join([name, v('legal_form'), capitalText], ', ').replaceFirst(', au capital', ' au capital')}',
    if (v('rccm') != null || v('ifu') != null)
      join([
        if (v('rccm') != null) 'RCCM : ${v('rccm')}',
        if (v('ifu') != null) 'IFU : ${v('ifu')}',
      ], ' — '),
    if (v('address') != null) 'Siège : ${v('address')}, Burkina Faso',
    if (v('email') != null || v('phone') != null)
      'Contact : ${join([v('email'), v('phone')], ' — ')}',
  ];
  final email = v('email');
  final dpo = join([v('dpo_name'), v('dpo_email')], ' — ');
  var result = text.replaceAll(kCompanyPlaceholders, lines.join('\n'));
  result = result.replaceAll(
    'Délégué à la protection des données : [nom] — [e-mail]',
    dpo.isEmpty ? '' : 'Délégué à la protection des données : $dpo',
  );
  result = result.replaceAll(
    'par e-mail à [e-mail]',
    email == null ? 'en écrivant au service client' : 'par e-mail à $email',
  );
  return result.replaceAll(RegExp(r'\n{3,}'), '\n\n');
}
