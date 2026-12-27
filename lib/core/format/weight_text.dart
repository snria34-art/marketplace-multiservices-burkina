// Poids des articles, stocké en grammes.
/// Poids lisible : « 250 g », « 1,5 kg », ou « à indiquer ».
String formatWeight(Object? grams) {
  final g = int.tryParse('$grams');
  if (g == null || g <= 0) return 'à indiquer';
  if (g < 1000) return '$g g';
  final kg = g / 1000;
  final text = kg == kg.roundToDouble()
      ? kg.toStringAsFixed(0)
      : kg.toStringAsFixed(kg * 10 == (kg * 10).roundToDouble() ? 1 : 2);
  return '${text.replaceAll('.', ',')} kg';
}

/// Lit un poids saisi (virgule ou point) et le rend en grammes,
/// ou null s'il est vide ou hors limites (1 g à 2 000 kg).
int? parseWeightGrams(String input, {required bool kilos}) {
  final value = double.tryParse(input.trim().replaceAll(',', '.'));
  if (value == null || value <= 0) return null;
  final grams = (kilos ? value * 1000 : value).round();
  if (grams < 1 || grams > 2000000) return null;
  return grams;
}


/// Quantité d'une ligne de commande ou de caisse : « 3 », ou pour un article
/// vendu au poids (part de [weightGrams]) « 1,5 kg (3 × 500 g) ».
String lineQuantityLabel(Object? quantity, Object? weightGrams) {
  final q = int.tryParse('${quantity ?? ''}') ?? 0;
  final g = int.tryParse('${weightGrams ?? ''}');
  if (g == null || g <= 0 || q <= 0) return '$q';
  if (q == 1) return formatWeight(g);
  return '${formatWeight(q * g)} ($q × ${formatWeight(g)})';
}

/// Ligne de reçu : « 3 × Tomates », ou « 3 × Tomates (1,5 kg) » pour un
/// article vendu au poids.
String receiptLineLabel(Object? quantity, Object? name, Object? weightGrams) {
  final q = int.tryParse('${quantity ?? ''}') ?? 0;
  final g = int.tryParse('${weightGrams ?? ''}');
  final base = '$q × ${name ?? ''}';
  if (g == null || g <= 0 || q <= 0) return base;
  return '$base (${formatWeight(q * g)})';
}
