/// Libellé français de l'état d'une livraison côté livreur.
String courierStatusLabel(String? status) => switch (status) {
      'ASSIGNED' => 'À accepter',
      'ACCEPTED' => 'Acceptée : aller à la boutique',
      'PICKED_UP' => 'Colis récupéré : à démarrer',
      'IN_TRANSIT' => 'En route vers le client',
      'DELIVERED' => 'Livrée',
      'COMPLETED' => 'Livrée',
      'CANCELLED' => 'Annulée',
      'RETURNED' => 'Retournée à la boutique',
      'DAMAGED' => 'Colis endommagé',
      'LOST' => 'Colis perdu',
      _ => status ?? '-',
    };

/// Code court d'un colis, à dire au téléphone (8 premiers caractères).
String shortPackageCode(String? id) {
  final value = id ?? '';
  return value.length > 8 ? value.substring(0, 8).toUpperCase() : value.toUpperCase();
}

/// Date lisible « 09/12/2026 16:44 » (heure locale) ou chaîne vide.
String courierDate(Object? raw) {
  final d = DateTime.tryParse('$raw')?.toLocal();
  if (d == null) return '';
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)}/${d.year} ${two(d.hour)}:${two(d.minute)}';
}
