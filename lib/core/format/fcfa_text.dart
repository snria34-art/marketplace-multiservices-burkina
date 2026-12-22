// Montants et pourcentages affichés aux utilisateurs.
//
// La base renvoie souvent des nombres décimaux (« 9000.0 », « 3.0 ») : on les
// affiche comme en français, sans décimales inutiles.

/// « 9 000 FCFA ». Accepte un nombre ou une chaîne ; valeur absente ou
/// invalide : « 0 FCFA ».
String fcfaText(Object? value) {
  final parsed = num.tryParse('$value') ?? 0;
  // NaN ou infini : jamais d'arrondi, sinon l'écran plante.
  final amount = parsed.isFinite ? parsed.round() : 0;
  final digits = amount.abs().toString();
  final buffer = StringBuffer(amount < 0 ? '−' : '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(' ');
    buffer.write(digits[i]);
  }
  return '$buffer FCFA';
}

/// « 3 » ou « 3,5 » : pas de « .0 », virgule pour les décimales.
String percentText(Object? value) {
  final v = num.tryParse('$value') ?? 0;
  if (!v.isFinite) return '0';
  if (v == v.roundToDouble()) return v.round().toString();
  return v.toStringAsFixed(1).replaceAll('.', ',');
}

/// Comme [fcfaText], mais « - » quand la valeur est absente : on n’affiche
/// jamais un faux « 0 FCFA ».
String fcfaOrDash(Object? value) {
  if (value == null || '$value'.trim().isEmpty) return '-';
  return fcfaText(value);
}

/// Le nombre seul, avec l’espace des milliers : « 5 000 » (pour « 5 000 F »).
String amountText(Object? value) => fcfaText(value).replaceFirst(' FCFA', '');
