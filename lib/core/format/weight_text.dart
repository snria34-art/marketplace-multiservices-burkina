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

