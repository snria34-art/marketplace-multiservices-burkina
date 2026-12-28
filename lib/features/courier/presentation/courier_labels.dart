import 'package:latlong2/latlong.dart';

import '../../../core/format/date_text.dart';
import '../../../core/format/fcfa_text.dart';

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
  if (text.contains('delivery_qr_wrong_package')) {
    return 'Ce code QR est celui d’une autre commande.';
  }
  if (text.contains('delivery_qr_expired')) {
    return 'Ce code QR a expiré ou a été remplacé. Demandez au client d’actualiser son code QR.';
  }
  if (text.contains('delivery_already_done')) {
    return 'Ce colis est déjà livré : ce code a déjà servi.';
  }
  if (text.contains('delivery_code_invalid')) {
    return 'Ce n’est pas un code de livraison valable.';
  }
  if (text.contains('delivery_not_authorized_or_code_invalid')) {
    return 'Seul le livreur désigné, en cours de livraison de ce colis, peut valider la remise.';
  }
  if (text.contains('pickup_photo_required') ||
      text.contains('delivery_photo_required')) {
    return 'La photo du colis est obligatoire avant le code.';
  }
  if (text.contains('relay_drop_not_allowed')) {
    return 'Ce colis est déjà déposé au point relais, en attente de confirmation du relais.';
  }
  if (text.contains('assignment_not_releasable')) {
    return 'Cette mission ne peut plus être rendue : le colis a déjà été pris.';
  }
  if (text.contains('return_not_ordered')) {
    return 'L’équipe n’a pas demandé le retour de ce colis à la boutique.';
  }
  if (text.contains('return_photo_required')) {
    return 'La photo du colis rendu à la boutique est obligatoire.';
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
  if (text.contains('assignment_not_available')) {
    return 'Cette mission n’est plus disponible. Actualisez la liste.';
  }
  if (text.contains('package_not_in_courier_possession')) {
    return 'Prenez d’abord le colis à la boutique (code de retrait) avant de démarrer la livraison.';
  }
  if (text.contains('package_not_ready')) {
    return 'Le colis n’est pas encore prêt à la boutique. Attendez que le vendeur le prépare.';
  }
  if (text.contains('La preuve doit faire au maximum 5 Mo')) {
    return 'La photo est trop lourde (5 Mo au maximum). Reprenez une photo.';
  }
  if (text.contains('Format de preuve non pris en charge')) {
    return 'Format de photo non pris en charge. Utilisez une photo JPG ou PNG.';
  }
  if (text.contains('Authentification requise')) {
    return 'Votre session a expiré. Reconnectez-vous puis réessayez.';
  }
  return 'Action impossible pour le moment. Réessayez.';
}

String _part(Map<String, dynamic> row, List<String> keys) {
  for (final k in keys) {
    final v = row[k]?.toString().trim() ?? '';
    if (v.isNotEmpty) return v;
  }
  return '';
}

/// Lieu de retrait : « Boutique, adresse ».
String pickupPlaceLabel(Map<String, dynamic> row) {
  final parts = [
    _part(row, ['shop_name']),
    _part(row, ['shop_address']),
  ].where((p) => p.isNotEmpty);
  return parts.isEmpty ? 'Boutique' : parts.join(', ');
}

/// Lieu de livraison : « Secteur, ville, province » (+ adresse précise si [withLine]).
String deliveryPlaceLabel(Map<String, dynamic> row, {bool withLine = false}) {
  final parts = <String>[
    if (withLine) _part(row, ['delivery_address_line']),
    _part(row, ['delivery_sector']),
    _part(row, ['delivery_city', 'city']),
    _part(row, ['delivery_province']),
  ].where((p) => p.isNotEmpty).toList();
  // Évite « Ouagadougou, Ouagadougou ».
  final seen = <String>{};
  final unique = parts.where((p) => seen.add(p.toLowerCase())).toList();
  return unique.isEmpty ? 'adresse du client' : unique.join(', ');
}

/// Texte « De X à Y » affiché avant d'accepter, démarrer ou livrer.
String missionRouteSummary(Map<String, dynamic> row) =>
    'De : ${pickupPlaceLabel(row)}\nÀ : ${deliveryPlaceLabel(row, withLine: true)}';

/// « Aujourd'hui : 2 courses — Ce mois : 14 courses » (aucun prix automatique).
String deliveriesSummaryLine(Map<String, dynamic> row) {
  int n(String k) => int.tryParse('${row[k]}') ?? 0;
  String course(int c) => '$c course${c > 1 ? 's' : ''}';
  return 'Aujourd’hui : ${course(n('today_count'))}\n'
      'Ce mois : ${course(n('month_count'))}';
}

/// Ligne de gains : « 2 courses · 2 000 FCFA ».
String earningsLine(Object? count, Object? amount) {
  final c = int.tryParse('$count') ?? 0;
  return '$c course${c > 1 ? 's' : ''} · ${fcfaText(amount)}';
}

/// Résumé des gains du livreur (marketplace), sur trois lignes.
String earningsSummaryText(Map<String, dynamic> row) =>
    'Aujourd’hui : ${earningsLine(row['today_count'], row['today_amount'])}\n'
    'Ce mois : ${earningsLine(row['month_count'], row['month_amount'])}\n'
    'À recevoir : ${fcfaText(row['pending_amount'])}';

/// État d'un gain : « À recevoir » ou « Payé le 22/12/2026 10:15 ».
String earningStatusLabel(Map<String, dynamic> row) => row['status'] == 'PAID'
    ? 'Payé${courierDate(row['paid_at']).isEmpty ? '' : ' le ${courierDate(row['paid_at'])}'}'
    : 'À recevoir';

/// Ce que le livreur doit faire après un problème signalé (null = aucun problème).
String? missionIssueLabel(Map<String, dynamic> row) {
  final reason = row['issue_reason']?.toString();
  if (reason == null || reason.isEmpty) return null;
  final label = deliveryIssueReasons[reason] ?? 'Problème';
  final note = row['issue_note']?.toString().trim() ?? '';
  final decision = switch (row['issue_resolution']?.toString()) {
    null || '' => 'Problème signalé ($label) : l’équipe décide de la suite. '
        'Gardez le colis et restez joignable.',
    'REDELIVER' => 'Décision de l’équipe : livrez de nouveau ce colis.',
    'RETURN_TO_SHOP' => 'Décision de l’équipe : rapportez ce colis à la boutique.',
    'CUSTOMER_CONTACTED' =>
      'Le service client a joint le client. Appelez-le avant de repasser.',
    _ => 'Le problème signalé est clos.',
  };
  return note.isEmpty ? decision : '$decision\nMessage de l’équipe : $note';
}

/// L'équipe a demandé de rapporter ce colis à la boutique.
bool missionReturnOrdered(Map<String, dynamic> row) =>
    row['issue_resolution']?.toString() == 'RETURN_TO_SHOP';

/// La mission peut encore être rendue (colis pas encore pris à la boutique).
bool missionReleasable(String? status) =>
    status == 'ASSIGNED' || status == 'ACCEPTED';

/// « Dans votre secteur » / « Dans votre ville » d'après le rang de zone (null ailleurs).
String? zoneRankLabel(Object? rank) => switch (int.tryParse('$rank') ?? 0) {
      2 => 'Dans votre secteur',
      1 => 'Dans votre ville',
      _ => null,
    };

/// Argent encaissé auprès des clients et pas encore remis (null s'il n'y a rien).
String? cashToRemitText(Map<String, dynamic> row) {
  final amount = num.tryParse('${row['amount']}') ?? 0;
  if (amount <= 0) return null;
  final orders = int.tryParse('${row['orders']}') ?? 0;
  final base = 'À remettre à l’équipe : ${fcfaText(amount)} '
      '($orders commande${orders > 1 ? 's' : ''} payée${orders > 1 ? 's' : ''} en espèces)';
  return row['overdue'] == true ? '$base. Encaissé il y a plus de 24 h : remettez-le vite.' : '$base.';
}

/// « Gain : 500 FCFA » pour une mission (null si inconnu).
String? courierGainLabel(Map<String, dynamic> row) {
  final gain = num.tryParse('${row['courier_gain']}');
  if (gain == null) return null;
  return 'Gain : ${fcfaText(gain)}';
}

/// « Livraison souhaitée : 27/12/2026 à 12 h 30 » quand le client a choisi
/// une heure de livraison (null sinon).
String? wishedDeliveryLabel(Map<String, dynamic> row) {
  final when = frDateTime(row['requested_delivery_at']);
  if (when.isEmpty) return null;
  return 'Livraison souhaitée : $when';
}

/// Moyens Mobile Money proposés pour recevoir les gains.
const payoutProviders = {
  'ORANGE_MONEY': 'Orange Money',
  'MOOV_MONEY': 'Moov Money',
  'WAVE': 'Wave',
  'CORIS_MONEY': 'Coris Money',
};

/// « Orange Money · 70 00 00 00 » ou null si aucun numéro.
String? payoutLabel(Map<String, dynamic> row) {
  final phone = row['payout_phone']?.toString() ?? '';
  if (phone.isEmpty) return null;
  final name = payoutProviders[row['payout_provider']?.toString()] ?? 'Mobile Money';
  return '$name · $phone';
}

/// Message lisible pour une erreur de profil livreur.
String courierProfileError(Object error) {
  final text = error.toString();
  if (text.contains('phone_invalid')) return 'Numéro de téléphone invalide.';
  if (text.contains('zone_required')) return 'Indiquez votre zone (ville, secteur ou quartier).';
  if (text.contains('payout_provider_invalid')) return 'Choisissez un moyen Mobile Money.';
  if (text.contains('application_not_found')) return 'Envoyez d’abord votre demande de livreur.';
  if (text.contains('personal_code_required')) return 'Confirmez avec votre code personnel pour changer de numéro.';
  return 'Enregistrement impossible pour le moment.';
}

