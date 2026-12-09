import 'package:latlong2/latlong.dart';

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

/// Raison de livraison impossible -> libellé.
const deliveryIssueReasons = {
  'CUSTOMER_ABSENT': 'Client absent',
  'ADDRESS_NOT_FOUND': 'Adresse introuvable',
  'CUSTOMER_REFUSED': 'Colis refusé par le client',
  'OTHER': 'Autre problème',
};

/// Message lisible pour une erreur de signalement.
String deliveryIssueError(Object error) {
  final text = error.toString();
  if (text.contains('issue_already_reported')) {
    return 'Un problème a déjà été signalé pour ce colis il y a moins de 10 minutes.';
  }
  if (text.contains('active_courier_assignment_required')) {
    return 'Cette mission n’est plus active.';
  }
  return 'Signalement impossible pour le moment.';
}

/// Estimation du trajet boutique > client : distance à vol d'oiseau et durée
/// approximative en moto (25 km/h, détours de 30 % inclus). Null sans coordonnées.
String? missionTripLabel(Map<String, dynamic> row) {
  double? n(String key) => double.tryParse('${row[key]}');
  final a = n('shop_latitude'), b = n('shop_longitude');
  final c = n('delivery_latitude'), d = n('delivery_longitude');
  if (a == null || b == null || c == null || d == null) return null;
  final meters = const Distance()(LatLng(a, b), LatLng(c, d));
  final km = meters / 1000;
  final minutes = (km * 1.3 / 25 * 60).ceil().clamp(1, 600);
  final distance = meters < 1000
      ? '${meters.round()} m'
      : '${km.toStringAsFixed(1).replaceAll('.', ',')} km';
  return 'Trajet environ $distance · $minutes min';
}

/// « À 1,2 km de vous » : distance à vol d'oiseau jusqu'à la boutique de la mission.
String? distanceFromMeLabel(LatLng? me, Map<String, dynamic> row) {
  final lat = double.tryParse('${row['shop_latitude']}');
  final lng = double.tryParse('${row['shop_longitude']}');
  if (me == null || lat == null || lng == null) return null;
  final meters = const Distance()(me, LatLng(lat, lng));
  final text = meters < 1000
      ? '${meters.round()} m'
      : '${(meters / 1000).toStringAsFixed(1).replaceAll('.', ',')} km';
  return 'Boutique à $text de vous';
}

/// Message lisible pour une action de livraison qui échoue.
String courierActionError(Object error) {
  final text = error.toString();
  if (text.contains('code_attempts_locked')) {
    return 'Trop d’essais faux : ce code est bloqué 30 minutes. L’administration est prévenue.';
  }
  if (text.contains('pickup_photo_required') ||
      text.contains('delivery_photo_required')) {
    return 'La photo du colis est obligatoire avant le code.';
  }
  final lower = text.toLowerCase();
  if (lower.contains('socketexception') ||
      lower.contains('clientexception') ||
      lower.contains('failed host lookup') ||
      lower.contains('timeout') ||
      lower.contains('connection')) {
    return 'Pas de connexion. Réessayez quand le réseau revient.';
  }
  if (text.contains('active_courier_assignment_required') ||
      text.contains('assignment_not_found')) {
    return 'Cette mission n’est plus active. Actualisez la liste.';
  }
  return 'Action impossible pour le moment. Réessayez.';
}
