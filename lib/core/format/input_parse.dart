// Lecture des montants et des numéros tapés par les utilisateurs.
//
// Au Burkina, on écrit souvent « 2 500 », « 2.500 » ou « 2 500 F » : ce sont
// des milliers, jamais des décimales (le franc CFA n'a pas de centimes).

/// Montant en FCFA tapé au clavier → entier, ou `null` si ce n'est pas un
/// montant valable.
///
/// « 2 500 », « 2.500 », « 2,500 », « 2500 F », « 2 500 FCFA » → 2500.
/// « 2,5 », « abc », « -100 » → null. [allowZero] accepte « 0 ».
int? parseFcfa(String? raw, {bool allowZero = false}) {
  if (raw == null) return null;
  var text = raw.trim().toUpperCase();
  text = text.replaceAll(RegExp(r'\s*(FCFA|CFA|F)\s*$'), '');
  // Espaces ordinaires, insécables et fines.
  text = text.replaceAll(RegExp(r'[\s\u00A0\u202F]'), '');
  if (text.isEmpty) return null;
  if (!RegExp(r'^\d{1,3}([.,]\d{3})*$|^\d+$').hasMatch(text)) return null;
  final value = int.tryParse(text.replaceAll(RegExp(r'[.,]'), ''));
  if (value == null) return null;
  if (value < 0 || (value == 0 && !allowZero)) return null;
  return value;
}

/// Comme [parseFcfa] mais un champ vide donne [empty] (facultatif).
/// Renvoie `-1` quand le texte n'est pas vide et n'est pas un montant.
int? parseOptionalFcfa(String? raw, {bool allowZero = true, int? empty}) {
  if (raw == null || raw.trim().isEmpty) return empty;
  return parseFcfa(raw, allowZero: allowZero) ?? -1;
}

/// Nombre entier simple (quantité, stock, jours) : « 1 000 » → 1000.
int? parseWholeNumber(String? raw, {int min = 0}) {
  if (raw == null) return null;
  final text = raw.replaceAll(RegExp(r'[\s\u00A0\u202F]'), '');
  final value = int.tryParse(text);
  if (value == null || value < min) return null;
  return value;
}

/// « 70 12 34 56 », « 0022670123456 », « +226 70123456 » → « +22670123456 ».
/// `null` si ce n'est pas un numéro du Burkina (8 chiffres).
String? normalizeBurkinaPhone(String raw) {
  var d = raw.replaceAll(RegExp(r'\D'), '');
  if (d.startsWith('00')) d = d.substring(2);
  if (d.length == 8) d = '226$d';
  if (!RegExp(r'^226\d{8}$').hasMatch(d)) return null;
  return '+$d';
}

/// Message à mettre sous un champ téléphone invalide.
const phoneHelpText = 'Numéro du Burkina à 8 chiffres, ex. 70 12 34 56.';
