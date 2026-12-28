// Codes de la base traduits pour les écrans : jamais « VERIFIED » ou
// « CASH_ON_DELIVERY » affichés tels quels.

/// Vérification d'un compte, d'un vendeur ou d'un prestataire.
String verificationLabel(Object? value) {
  switch (value?.toString().toUpperCase()) {
    case 'VERIFIED':
    case 'APPROVED':
      return 'Vérifié';
    case 'PENDING':
    case 'PENDING_REVIEW':
      return 'En attente de vérification';
    case 'REJECTED':
      return 'Refusé';
    case 'UNVERIFIED':
    case null:
    case '':
      return 'Non vérifié';
    default:
      return value.toString();
  }
}

/// État d'un compte (profil).
String accountStatusLabel(Object? value) {
  switch (value?.toString().toUpperCase()) {
    case 'ACTIVE':
      return 'Actif';
    case 'SUSPENDED':
      return 'Suspendu';
    case 'BLOCKED':
    case 'BANNED':
      return 'Bloqué';
    case 'DELETED':
      return 'Supprimé';
    case 'PENDING':
      return 'En attente';
    default:
      return value?.toString() ?? '-';
  }
}

/// Moyen de paiement.
String paymentMethodLabel(Object? value) {
  switch (value?.toString().toUpperCase()) {
    case 'CASH_ON_DELIVERY':
    case 'COD':
      return 'Paiement à la livraison';
    case 'ORANGE_MONEY':
      return 'Orange Money';
    case 'MOOV_MONEY':
      return 'Moov Money';
    case 'WAVE':
      return 'Wave';
    case 'CINETPAY':
      return 'Mobile Money (CinetPay)';
    case 'WALLET':
      return 'Portefeuille';
    case 'COUNTER':
    case 'CASH':
      return 'Espèces en boutique';
    default:
      return value?.toString().replaceAll('_', ' ').toLowerCase() ?? '-';
  }
}

/// Réparations automatiques (surveillance de la plateforme).
String repairLabel(Object? code) {
  switch (code?.toString()) {
    case 'RELEASE_STALE_AI_SCAN_LOCK':
      return 'Déblocage des vérifications de photos restées en cours';
    case 'SAFE_PLATFORM_REPAIR':
      return 'Réparation sûre de la plateforme';
    default:
      return code?.toString().replaceAll('_', ' ').toLowerCase() ?? 'Réparation';
  }
}

String repairStatusLabel(Object? status) {
  switch (status?.toString()) {
    case 'APPLIED':
      return 'Faite';
    case 'SKIPPED':
      return 'Rien à faire';
    case 'FAILED':
      return 'Échec';
    case 'ROLLED_BACK':
      return 'Annulée';
    default:
      return status?.toString() ?? '';
  }
}

/// Rôles des professionnels (connexions, équipes).
const proRoleLabels = <String, String>{
  'CUSTOMER': 'Client',
  'SELLER': 'Fournisseur',
  'RESTAURANT': 'Restaurant',
  'COURIER': 'Livreur',
  'SERVICE_PROVIDER': 'Prestataire',
  'MECHANIC': 'Mécanicien',
  'TRANSPORT_COMPANY': 'Transporteur',
  'DRIVER': 'Chauffeur',
  'SUPPORT': 'Support',
  'MODERATOR': 'Modérateur',
  'FINANCE': 'Finance',
  'LOGISTICS_ADMIN': 'Logistique',
  'ADMIN': 'Admin',
  'SUPER_ADMIN': 'Super admin',
  'DELIVERY_CHIEF': 'Chef des livreurs',
  'AGENT_MANAGER': 'Agent gérant',
  'AGENT_VENDEUR': 'Agent vendeur',
  'AGENT_CAISSIER': 'Agent caissier',
  'AGENT_PREPARATEUR': 'Agent préparateur',
  'AGENT_LIVREUR': 'Agent livreur',
};

String proRoleLabel(Object? role) {
  final key = role?.toString() ?? '';
  return proRoleLabels[key] ??
      (key.startsWith('AGENT_') ? 'Agent' : key.replaceAll('_', ' ').toLowerCase());
}

/// « 27/12/2026 » à partir de « 2026-12-27 ».
String frDate(Object? value) {
  final date = DateTime.tryParse(value?.toString() ?? '');
  if (date == null) return value?.toString() ?? '';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(date.day)}/${two(date.month)}/${date.year}';
}

/// Devis (mécanicien, professionnels…).
String quoteStatusLabel(Object? status) {
  switch (status?.toString().toUpperCase()) {
    case 'PENDING':
      return 'En attente';
    case 'ACCEPTED':
      return 'Accepté';
    case 'REJECTED':
      return 'Refusé';
    case 'EXPIRED':
      return 'Expiré';
    case 'CANCELLED':
      return 'Annulé';
    default:
      return status?.toString() ?? '';
  }
}

/// Réservations de services (créatifs, etc.).
String bookingStatusLabel(Object? status) {
  switch (status?.toString().toUpperCase()) {
    case 'REQUESTED':
    case 'PENDING':
      return 'Demandée';
    case 'CONFIRMED':
      return 'Confirmée';
    case 'IN_PROGRESS':
      return 'En cours';
    case 'COMPLETED':
      return 'Terminée';
    case 'CANCELLED':
      return 'Annulée';
    case 'REJECTED':
      return 'Refusée';
    default:
      return status?.toString() ?? '-';
  }
}

/// Demandes de remboursement.
String refundStatusLabel(Object? status) {
  switch (status?.toString().toUpperCase()) {
    case 'REQUESTED':
      return 'Demandé';
    case 'APPROVED':
      return 'Accepté';
    case 'PROCESSING':
      return 'En cours';
    case 'SUCCEEDED':
    case 'COMPLETED':
      return 'Remboursé';
    case 'PARTIALLY_REFUNDED':
      return 'Remboursé en partie';
    case 'PENDING':
      return 'En attente';
    case 'FAILED':
      return 'Échec';
    case 'REJECTED':
      return 'Refusé';
    case 'CANCELLED':
      return 'Annulé';
    default:
      return status?.toString() ?? '';
  }
}

/// Type de preuve jointe à un litige.
String evidenceTypeLabel(Object? type) {
  switch (type?.toString().toUpperCase()) {
    case 'PHOTO':
    case 'IMAGE':
      return 'Photo';
    case 'VIDEO':
      return 'Vidéo';
    case 'DOCUMENT':
    case 'PDF':
      return 'Document';
    case 'AUDIO':
      return 'Audio';
    case null:
    case '':
      return 'Fichier';
    default:
      return 'Fichier';
  }
}

/// Accord d'un nombre avec ses mots marqués « (s) » :
/// `countText(1, 'commande(s) livrée(s)')` → « 1 commande livrée »,
/// `countText(3, 'commande(s) livrée(s)')` → « 3 commandes livrées ».
/// En français, 0 et 1 restent au singulier.
String countText(Object? value, String phrase) {
  final n = value is num ? value : num.tryParse('${value ?? ''}') ?? 0;
  final words = phrase.replaceAll('(s)', n.abs() < 2 ? '' : 's');
  final shown = n == n.roundToDouble() ? n.toInt().toString() : n.toString();
  return '$shown $words';
}
