import 'package:material_ui/material_ui.dart';

import 'category_visuals.dart';

/// Image « fictive » d'un produit sans photo : fond pastel + grand pictogramme
/// tiré du nom (riz → 🍚, smartphone → 📱…). Dès que le vendeur ajoute une
/// vraie photo, elle la remplace automatiquement. Petite mention
/// « Illustration » pour ne pas tromper l'acheteur.
class ProductIllustration extends StatelessWidget {
  const ProductIllustration({
    super.key,
    required this.name,
    this.compact = false,
  });

  final String name;

  /// Vignette (panier, listes) : pas de mention, pictogramme plus petit.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final (top, bottom) = illustrationColors(name);
    return LayoutBuilder(
      builder: (context, constraints) {
        final side = constraints.biggest.shortestSide;
        final size = (side.isFinite ? side : 120) * (compact ? 0.5 : 0.42);
        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [top, bottom],
            ),
          ),
          child: Stack(
            children: [
              Center(
                child: Text(productEmoji(name), style: TextStyle(fontSize: size)),
              ),
              if (!compact)
                Positioned(
                  left: 6,
                  bottom: 6,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.75),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Text(
                      'Illustration',
                      style: TextStyle(fontSize: 9, color: Color(0xFF777777)),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

const _pastels = <(Color, Color)>[
  (Color(0xFFFFF1E6), Color(0xFFFFD9C2)),
  (Color(0xFFE8F5E9), Color(0xFFC8E6C9)),
  (Color(0xFFE3F2FD), Color(0xFFBBDEFB)),
  (Color(0xFFFFF8E1), Color(0xFFFFE082)),
  (Color(0xFFFCE4EC), Color(0xFFF8BBD0)),
  (Color(0xFFEDE7F6), Color(0xFFD1C4E9)),
  (Color(0xFFE0F7FA), Color(0xFFB2EBF2)),
];

/// Couleurs stables pour un même nom (le produit garde toujours son fond).
(Color, Color) illustrationColors(String name) {
  var h = 0;
  for (final c in name.toLowerCase().codeUnits) {
    h = (h * 31 + c) & 0x7fffffff;
  }
  return _pastels[h % _pastels.length];
}

const _productKeywords = <(String, String)>[
  ('riz', '🍚'),
  ('farine', '🌾'),
  ('mil', '🌾'),
  ('sorgho', '🌾'),
  ('mais', '🌽'),
  ('huile', '🫗'),
  ('tomate', '🍅'),
  ('bissap', '🧃'),
  ('jus', '🧃'),
  ('eau', '💧'),
  ('soumbala', '🫘'),
  ('savon', '🧼'),
  ('karite', '🧴'),
  ('chargeur', '🔌'),
  ('rallonge', '🔌'),
  ('multiprise', '🔌'),
  ('ecouteur', '🎧'),
  ('casque', '🎧'),
  ('smartphone', '📱'),
  ('telephone', '📱'),
  ('tablette', '📱'),
  ('ordinateur', '💻'),
  ('kit solaire', '☀️'),
  ('panneau', '☀️'),
  ('lampe', '🔦'),
  ('ampoule', '💡'),
  ('marmite', '🍲'),
  ('casserole', '🍲'),
  ('mixeur', '🥤'),
  ('ventilateur', '🌀'),
  ('climatiseur', '❄️'),
  ('refrigerateur', '🧊'),
  ('television', '📺'),
  ('pagne', '🧵'),
  ('wax', '🧵'),
  ('dan fani', '🧵'),
  ('tissu', '🧵'),
  ('robe', '👗'),
  ('chemise', '👔'),
  ('sac', '👜'),
  ('sandale', '🩴'),
  ('chaussure', '👟'),
  ('montre', '⌚'),
  ('poulet', '🍗'),
  ('poisson', '🐟'),
  ('viande', '🥩'),
  ('pain', '🍞'),
  ('lait', '🥛'),
  ('moto', '🏍️'),
  ('velo', '🚲'),
  ('livre', '📚'),
  ('cahier', '📒'),
  ('ballon', '⚽'),
  ('couche', '👶'),
  ('jouet', '🧸'),
];

String _plainText(String value) {
  const from = 'àâäéèêëîïôöùûüç';
  const to = 'aaaeeeeiioouuuc';
  final lower = value.toLowerCase();
  final buffer = StringBuffer();
  for (final ch in lower.split('')) {
    final i = from.indexOf(ch);
    buffer.write(i >= 0 ? to[i] : ch);
  }
  return buffer.toString();
}

/// Pictogramme d'un produit d'après son nom.
String productEmoji(String name) {
  final plain = _plainText(name);
  for (final (keyword, emoji) in _productKeywords) {
    if (RegExp('(^|[^a-z])$keyword').hasMatch(plain)) return emoji;
  }
  return categoryEmoji(name);
}
