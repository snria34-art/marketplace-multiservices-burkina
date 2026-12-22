/// Note en étoiles d'un article ou d'une boutique, toujours avec le nombre
/// d'avis : « ★★★★☆ 4,0 · 1 avis », ou « Pas encore d'avis » quand aucun
/// client n'a noté. On n'affiche jamais d'étoiles sans avis publiés derrière.
library;

import 'package:material_ui/material_ui.dart';
import '../../../../core/theme/app_colors.dart';

/// Texte affiché quand personne n'a encore noté.
const String noReviewsLabel = 'Pas encore d’avis';

/// Note utilisable, ou null s'il n'y a aucun avis publié ou pas de moyenne.
double? ratingOrNull(Object? rating, Object? count) {
  final n = count is num ? count.toInt() : int.tryParse('$count') ?? 0;
  if (n <= 0) return null;
  final r = rating is num ? rating.toDouble() : double.tryParse('$rating');
  if (r == null || r.isNaN || r <= 0) return null;
  return r.clamp(1, 5).toDouble();
}

/// « 4,0 » : une décimale, virgule française.
String formatRating(double rating) =>
    rating.toStringAsFixed(1).replaceAll('.', ',');

/// « 1 avis », « 12 avis », « 1,2 k avis ».
String reviewCountLabel(int count) {
  if (count >= 10000) {
    return '${(count / 1000).toStringAsFixed(0)} k avis';
  }
  if (count >= 1000) {
    return '${(count / 1000).toStringAsFixed(1).replaceAll('.', ',')} k avis';
  }
  return '$count avis';
}

/// « 4,0 · 1 avis », ou « Pas encore d'avis ».
String ratingSummaryLabel(Object? rating, Object? count) {
  final n = count is num ? count.toInt() : int.tryParse('$count') ?? 0;
  final r = ratingOrNull(rating, n);
  if (r == null) return noReviewsLabel;
  return '${formatRating(r)} · ${reviewCountLabel(n)}';
}

/// Les cinq étoiles d'une moyenne : pleine, demi ou vide (au demi près).
List<IconData> starIconsFor(double rating) {
  final halves = (rating.clamp(0, 5) * 2).round();
  return [
    for (var i = 1; i <= 5; i++)
      if (halves >= i * 2)
        Icons.star
      else if (halves == i * 2 - 1)
        Icons.star_half
      else
        Icons.star_border,
  ];
}

/// Étoiles + « 4,0 · 1 avis », ou « Pas encore d'avis » sans étoiles.
class RatingSummary extends StatelessWidget {
  const RatingSummary({
    super.key,
    required this.rating,
    required this.count,
    this.color = AppColors.red,
    this.size = 15,
    this.textStyle,
  });

  final Object? rating;
  final Object? count;
  final Color color;
  final double size;
  final TextStyle? textStyle;

  @override
  Widget build(BuildContext context) {
    final style = textStyle ??
        TextStyle(fontSize: size * 0.9, color: const Color(0xFF555555));
    final r = ratingOrNull(rating, count);
    if (r == null) {
      return Text(noReviewsLabel, style: style, maxLines: 1);
    }
    // Wrap : sur un écran étroit, « 4,0 · 12 avis » passe sous les étoiles
    // au lieu de déborder.
    return Wrap(
      spacing: 4,
      runSpacing: 2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final icon in starIconsFor(r))
              Icon(icon, size: size, color: color),
          ],
        ),
        Text(ratingSummaryLabel(r, count), maxLines: 1, style: style),
      ],
    );
  }
}

/// Libellé sous les étoiles à choisir : rien n'est choisi d'avance.
String starPickerLabel(int? value) => switch (value) {
      null => 'Touchez une étoile pour noter',
      1 => '1 sur 5 : très déçu',
      2 => '2 sur 5 : déçu',
      3 => '3 sur 5 : correct',
      4 => '4 sur 5 : bien',
      _ => '5 sur 5 : excellent',
    };

/// Cinq étoiles à toucher. La note part de zéro : le client doit choisir
/// lui-même, aucune note n'est envoyée par défaut.
class StarRatingPicker extends StatelessWidget {
  const StarRatingPicker({
    super.key,
    required this.value,
    required this.onChanged,
    this.size = 34,
    this.color = AppColors.star,
  });

  final int? value;
  final ValueChanged<int> onChanged;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final v = value ?? 0;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 1; i <= 5; i++)
              IconButton(
                key: ValueKey('star-$i'),
                tooltip: '$i sur 5',
                onPressed: () => onChanged(i),
                icon: Icon(
                  i <= v ? Icons.star : Icons.star_border,
                  color: color,
                  size: size,
                ),
              ),
          ],
        ),
        Text(
          starPickerLabel(value),
          style: const TextStyle(color: Color(0xFF777777)),
        ),
      ],
    );
  }
}
