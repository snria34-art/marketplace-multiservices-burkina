/// Date et heure lisibles en français : « 19/12/2026 à 18 h 05 ».
/// Accepte une chaîne ISO (venue de la base) ou un [DateTime] ; renvoie ''
/// si la valeur est vide ou illisible, jamais le texte brut.
String frDateTime(Object? value) {
  final date = value is DateTime
      ? value.toLocal()
      : DateTime.tryParse(value?.toString() ?? '')?.toLocal();
  if (date == null) return '';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(date.day)}/${two(date.month)}/${date.year} à '
      '${two(date.hour)} h ${two(date.minute)}';
}
