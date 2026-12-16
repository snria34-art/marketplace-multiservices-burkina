/// QR de livraison : il ne contient que le code à 6 chiffres du client.
///
/// Le client le présente sur sa commande ; le livreur ou le point relais le scanne.
/// Tout QR qui ne suit pas ce format est refusé avant tout appel au serveur.
const _deliveryQrPrefix = 'LIVRAISON:';
final _deliveryCodePattern = RegExp(r'^[0-9]{6}$');

/// Contenu encodé dans le QR affiché au client.
String deliveryQrPayload(String code) => '$_deliveryQrPrefix$code';

/// Renvoie le code à 6 chiffres d’un QR scanné, ou null si ce n’est pas un QR de livraison.
String? parseDeliveryQr(String? raw) {
  if (raw == null) return null;
  final value = raw.trim();
  if (!value.startsWith(_deliveryQrPrefix)) return null;
  final code = value.substring(_deliveryQrPrefix.length);
  return _deliveryCodePattern.hasMatch(code) ? code : null;
}
