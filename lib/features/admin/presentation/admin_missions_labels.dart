/// Étape d'une mission en cours, pour l'équipe.
String adminMissionStatusLabel(String? status) => switch (status) {
      'ASSIGNED' => 'Confiée, pas encore acceptée',
      'ACCEPTED' => 'Acceptée, colis pas encore ramassé',
      'PICKED_UP' => 'Colis ramassé',
      'IN_TRANSIT' => 'En route vers le client',
      _ => 'En cours',
    };

/// Raison du retard d'une mission, ou null si elle est à l'heure.
String? adminMissionLateLabel(String? reason) => switch (reason) {
      'NOT_PICKED_UP' => 'En retard : acceptée il y a plus de 2 h sans ramassage',
      'NOT_DELIVERED' => 'En retard : ramassée il y a plus de 3 h, pas livrée',
      _ => null,
    };

/// Message clair quand l'équipe ne peut pas reprendre une mission.
String adminMissionError(Object error) {
  final t = error.toString();
  if (t.contains('mission_not_takeable')) {
    return 'Cette mission ne peut plus être reprise : le colis est déjà ramassé ou la mission est finie.';
  }
  if (t.contains('not_authorized')) return 'Réservé à l’équipe.';
  return 'Action impossible pour le moment. Réessayez.';
}

/// Message clair quand l'équipe ne peut pas confier un colis à un livreur.
/// null : erreur inconnue (l'écran affiche alors un message général).
String? adminDispatchError(Object error) {
  final t = error.toString();
  if (t.contains('cod_not_confirmed')) {
    return 'En attente de confirmation du client : il doit d’abord confirmer '
        'sa commande payée à la livraison. Sans confirmation, elle est annulée après 48 h.';
  }
  if (t.contains('package_already_assigned')) {
    return 'Ce colis est déjà confié à un livreur.';
  }
  if (t.contains('package_not_ready_for_assignment')) {
    return 'Ce colis n’est pas encore prêt à être confié.';
  }
  if (t.contains('courier_not_found')) {
    return 'Ce livreur n’est pas disponible (compte inactif ou pas livreur).';
  }
  if (t.contains('not_authorized')) return 'Réservé à l’équipe.';
  return null;
}
