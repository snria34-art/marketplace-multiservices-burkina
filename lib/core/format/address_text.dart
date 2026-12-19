/// Adresse de livraison lisible pour le client.
///
/// La commande garde l'adresse sous forme d'objet (identifiants, coordonnées
/// GPS…) : on n'affiche que ce qui parle à une personne, une partie par ligne.
String deliveryAddressText(Object? value) {
  if (value == null) return '';
  if (value is! Map) return value.toString();
  String part(String key) => (value[key] ?? '').toString().trim();
  final who = [part('recipient_name'), part('phone')]
      .where((s) => s.isNotEmpty)
      .join(' · ');
  final place = [part('sector'), part('city'), part('province'), part('region')]
      .where((s) => s.isNotEmpty)
      .toSet()
      .join(', ');
  final lines = [
    if (part('label').isNotEmpty) part('label'),
    if (who.isNotEmpty) who,
    if (part('address_line').isNotEmpty) part('address_line'),
    if (place.isNotEmpty) place,
  ];
  return lines.join('\n');
}
