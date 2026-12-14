/// Annuaire des partenaires (admin) : filtres et libellés.
/// Les lignes viennent de la fonction admin_partner_directory : une ligne par
/// boutique (kind = SELLER) ou par livreur (kind = COURIER), avec la liste des
/// pièces manquantes (champ « missing »).
library;

bool isApprovedSeller(Map<String, dynamic> row) =>
    row['kind'] == 'SELLER' && row['status'] == 'VERIFIED';

bool isSellerMissingDocs(Map<String, dynamic> row) =>
    row['kind'] == 'SELLER' && missingLabels(row).isNotEmpty;

bool isApprovedCourier(Map<String, dynamic> row) =>
    row['kind'] == 'COURIER' && row['status'] == 'APPROVED';

bool isCourierMissingDocs(Map<String, dynamic> row) =>
    row['kind'] == 'COURIER' && missingLabels(row).isNotEmpty;

bool isRejectedSeller(Map<String, dynamic> row) =>
    row['kind'] == 'SELLER' && row['status'] == 'REJECTED';

bool isRejectedCourier(Map<String, dynamic> row) =>
    row['kind'] == 'COURIER' && row['status'] == 'REJECTED';

/// Pièces manquantes d'une ligne, en libellés lisibles.
List<String> missingLabels(Map<String, dynamic> row) {
  final raw = row['missing'];
  if (raw is! List) return const [];
  return raw.map((e) => '$e').where((e) => e.trim().isNotEmpty).toList();
}

/// Libellé d'un statut de validation (boutique ou livreur).
String verificationLabel(Object? status) => switch ('$status') {
      'VERIFIED' || 'APPROVED' => 'Validé',
      'PENDING' => 'En attente',
      'UNVERIFIED' => 'Non vérifié',
      'REJECTED' => 'Refusé',
      _ => status?.toString() ?? '—',
    };

/// Libellé du statut d'une boutique.
String shopStatusLabel(Object? status) => switch ('$status') {
      'ACTIVE' => 'active',
      'PENDING_REVIEW' => 'en attente',
      'DRAFT' => 'brouillon',
      'SUSPENDED' => 'suspendue',
      'CLOSED' => 'fermée',
      _ => status?.toString() ?? '—',
    };
