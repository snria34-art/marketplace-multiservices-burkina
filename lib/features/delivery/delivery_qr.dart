/// Code QR de livraison à usage unique (client -> livreur).
///
/// Le serveur fabrique le code (fonction my_delivery_qr) et le valide (fonction
/// courier_confirm_delivery_qr) : l'App ne fait qu'afficher et lire.
library;

/// Préfixe et forme du contenu du code QR : `MPBF1.colis.secret`.
final RegExp _payloadPattern = RegExp(
  r'^MPBF1\.([0-9a-fA-F-]{36})\.([A-Za-z0-9_-]{43})$',
);

final RegExp _backupCodePattern = RegExp(r'^[0-9]{6}$');

/// Un code QR valable pour un colis de la commande.
class DeliveryQrTicket {
  const DeliveryQrTicket({
    required this.packageId,
    required this.shopName,
    required this.atRelay,
    required this.qr,
    required this.backupCode,
    required this.expiresAt,
  });

  final String packageId;
  final String shopName;
  final bool atRelay;
  final String qr;
  final String backupCode;
  final DateTime expiresAt;

  static DeliveryQrTicket? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final packageId = raw['package_id']?.toString() ?? '';
    final qr = raw['qr']?.toString() ?? '';
    final expiresAt = DateTime.tryParse(raw['expires_at']?.toString() ?? '');
    if (packageId.isEmpty || expiresAt == null) return null;
    final parsed = parseDeliveryQrPayload(qr);
    if (parsed == null || parsed.packageId != packageId.toLowerCase()) {
      return null;
    }
    return DeliveryQrTicket(
      packageId: packageId,
      shopName: raw['shop_name']?.toString() ?? '',
      atRelay: raw['at_relay'] == true,
      qr: qr,
      backupCode: raw['backup_code']?.toString() ?? '',
      expiresAt: expiresAt.toUtc(),
    );
  }
}

/// Réponse de my_delivery_qr : la liste des codes QR, et l'heure du serveur
/// (pour que le compte à rebours ne dépende pas de l'horloge du téléphone).
class DeliveryQrBatch {
  const DeliveryQrBatch({required this.tickets, required this.clockOffset});

  final List<DeliveryQrTicket> tickets;

  /// Heure du serveur moins heure du téléphone, au moment de la réponse.
  final Duration clockOffset;

  static DeliveryQrBatch fromResponse(Object? raw, {DateTime? receivedAt}) {
    final local = (receivedAt ?? DateTime.now()).toUtc();
    if (raw is! Map) {
      return const DeliveryQrBatch(tickets: [], clockOffset: Duration.zero);
    }
    final server = DateTime.tryParse(raw['server_time']?.toString() ?? '');
    final list = raw['packages'];
    final tickets = <DeliveryQrTicket>[
      if (list is List)
        for (final item in list) ?DeliveryQrTicket.fromJson(item),
    ];
    return DeliveryQrBatch(
      tickets: tickets,
      clockOffset: server == null ? Duration.zero : server.toUtc().difference(local),
    );
  }
}

/// Lit le contenu d'un code QR de livraison. null si ce n'en est pas un.
({String packageId, String secret})? parseDeliveryQrPayload(String? raw) {
  final match = _payloadPattern.firstMatch((raw ?? '').trim());
  if (match == null) return null;
  return (packageId: match.group(1)!.toLowerCase(), secret: match.group(2)!);
}

/// Vrai si le texte ressemble à un code de secours (6 chiffres).
bool isDeliveryBackupCode(String? raw) =>
    _backupCodePattern.hasMatch((raw ?? '').trim());

/// Ce que le livreur peut envoyer au serveur pour ce colis : le code QR du colis
/// ou un code de secours. Message à afficher sinon (null = on peut envoyer).
String? deliveryScanLocalProblem(String? raw, String packageId) {
  final text = (raw ?? '').trim();
  if (isDeliveryBackupCode(text)) return null;
  final parsed = parseDeliveryQrPayload(text);
  if (parsed == null) {
    return 'Ce n’est pas un code QR de livraison. Demandez au client d’ouvrir sa commande dans l’App.';
  }
  if (parsed.packageId != packageId.toLowerCase()) {
    return 'Ce code QR est celui d’une autre commande.';
  }
  return null;
}

/// Message pour le livreur selon la réponse du serveur.
String deliveryScanStatusMessage(String? status) {
  return switch (status) {
    'delivered' => 'Livraison confirmée. Merci !',
    'invalid' =>
      'Code refusé. Après 5 essais faux, la remise est bloquée 30 minutes.',
    'expired' =>
      'Ce code QR a expiré ou a été remplacé. Demandez au client d’actualiser son code QR.',
    'used' || 'already_delivered' =>
      'Ce colis est déjà livré : ce code a déjà servi.',
    _ => 'Validation impossible pour le moment. Réessayez.',
  };
}

/// Temps restant avant expiration, vu avec l'heure du serveur.
Duration deliveryQrRemaining(
  DeliveryQrTicket ticket, {
  required DateTime now,
  Duration clockOffset = Duration.zero,
}) {
  final left = ticket.expiresAt.difference(now.toUtc().add(clockOffset));
  return left.isNegative ? Duration.zero : left;
}

/// Quand redemander un code neuf : une minute avant l'expiration (au moins 5 s).
Duration deliveryQrRefreshDelay(
  DeliveryQrTicket ticket, {
  required DateTime now,
  Duration clockOffset = Duration.zero,
}) {
  final left = deliveryQrRemaining(ticket, now: now, clockOffset: clockOffset) -
      const Duration(minutes: 1);
  return left < const Duration(seconds: 5) ? const Duration(seconds: 5) : left;
}

/// « 9 min 05 s », « 45 s ».
String formatDeliveryQrRemaining(Duration left) {
  final minutes = left.inMinutes;
  final seconds = left.inSeconds % 60;
  if (minutes <= 0) return '$seconds s';
  return '$minutes min ${seconds.toString().padLeft(2, '0')} s';
}

/// La commande attend encore sa livraison : on annonce le code QR à venir.
bool orderAwaitsDeliveryQr(String? orderStatus) {
  return const {
    'PAID',
    'CONFIRMED',
    'PREPARING',
    'READY_FOR_PICKUP',
    'IN_TRANSIT',
    'PARTIALLY_FULFILLED',
  }.contains(orderStatus);
}
