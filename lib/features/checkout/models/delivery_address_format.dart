/// Adresse de livraison lisible, pour les écrans de commande.
///
/// La commande garde l'adresse au format JSON : l'afficher telle quelle donne
/// des champs techniques (`id: …, is_default: …`). Le téléphone n'est pas
/// repris ici : une vue vendeur ne doit jamais l'afficher.
String deliveryAddressText(Object? raw) {
  if (raw == null) return '';
  if (raw is! Map) return raw.toString().trim();
  final address = Map<String, dynamic>.from(raw);
  final parts = <String>[];
  final seen = <String>{};
  for (final key in _addressKeys) {
    final value = address[key]?.toString().trim() ?? '';
    if (value.isNotEmpty && seen.add(value.toLowerCase())) parts.add(value);
  }
  return parts.join('\n');
}

const _addressKeys = [
  'recipient_name',
  'address_line',
  'sector',
  'city',
  'province',
  'region',
];
