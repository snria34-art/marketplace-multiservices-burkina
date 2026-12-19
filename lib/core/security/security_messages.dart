/// Messages clairs pour les refus du bouclier anti-fraude (serveur).
String? securityErrorMessage(Object error) {
  final text = error.toString();
  if (text.contains('self_purchase_forbidden')) {
    return 'Vous ne pouvez pas acheter dans votre propre boutique.';
  }
  if (text.contains('too_many_unpaid_orders')) {
    return 'Vous avez trop de commandes impayées. Payez ou annulez-les '
        'depuis Mes commandes avant d’en passer une nouvelle.';
  }
  if (text.contains('kyc_id_already_used')) {
    return 'Cette pièce d’identité est déjà utilisée par un autre compte. '
        'Contactez le service client.';
  }
  if (text.contains('rate_limited')) {
    return 'Trop de tentatives en peu de temps. Patientez quelques minutes.';
  }
  if (text.contains('owner_account_protected')) {
    return 'Seule la propriétaire peut modifier le compte propriétaire.';
  }
  if (text.contains('personal_code_required')) {
    return 'Confirmez avec votre code personnel.';
  }
  if (text.contains('booking_status_locked') ||
      text.contains('booking_fields_locked')) {
    return 'Cette réservation ne peut être modifiée que par le prestataire.';
  }
  if (text.contains('account_not_active')) {
    return 'Votre compte est suspendu. Contactez le service client.';
  }
  return null;
}

/// Libellés des niveaux d'alerte.
String fraudSeverityLabel(String? severity) => switch (severity) {
      'CRITICAL' => 'Critique',
      'HIGH' => 'Élevé',
      'MEDIUM' => 'Moyen',
      _ => 'Faible',
    };
