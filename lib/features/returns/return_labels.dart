/// Libellés et règles d'affichage des retours clients.
library;

/// Statut d'un retour, en français.
String returnStatusLabel(String? status) => switch (status) {
      'REQUESTED' => 'Demandé',
      'APPROVED' => 'Accepté',
      'REJECTED' => 'Refusé',
      'PICKUP' => 'Enlèvement prévu',
      'RECEIVED' => 'Article reçu par la boutique',
      'REFUNDED' => 'Remboursé',
      'CLOSED' => 'Clos',
      _ => status ?? '-',
    };

/// Une demande « Demandé » attend la décision de la boutique ou de l'équipe.
bool returnCanBeDecided(String? status) => status == 'REQUESTED';

/// Un retour accepté (ou en cours) peut être clos par l'équipe une fois réglé.
bool returnCanBeClosed(String? status) =>
    const {'APPROVED', 'PICKUP', 'RECEIVED', 'REFUNDED'}.contains(status);

/// Statut suivi du motif de la décision, s'il y en a un :
/// « Refusé\nMotif : article porté ».
String returnStatusWithNote(String? status, Object? note) {
  final text = note?.toString().trim() ?? '';
  final label = returnStatusLabel(status);
  return text.isEmpty ? label : '$label\nMotif : $text';
}
