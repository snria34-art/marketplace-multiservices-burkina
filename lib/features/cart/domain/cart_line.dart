/// Prix actuel de l'article : celui de la variante, sinon celui du produit
/// (comme au paiement). À défaut, le prix noté lors de l'ajout au panier.
num cartLineBasePrice(Map<String, dynamic> item) {
  final variant = item['product_variants'];
  final product = item['products'];
  final current = (variant is Map ? num.tryParse('${variant['price']}') : null) ??
      (product is Map ? num.tryParse('${product['price']}') : null);
  return current ?? num.tryParse('${item['unit_price']}') ?? 0;
}

/// Le prix de l'article a changé depuis son ajout au panier.
bool cartLinePriceUpdated(Map<String, dynamic> item) {
  final saved = num.tryParse('${item['unit_price']}');
  return saved != null && saved != cartLineBasePrice(item);
}

/// Prix réel d'une ligne du panier : prix actuel + suppléments choisis
/// (fixés par le restaurant lui-même).
num cartLineUnitPrice(Map<String, dynamic> item) {
  final base = cartLineBasePrice(item);
  final r = item['restaurant'];
  final extra = r is Map ? (num.tryParse('${r['extra_per_unit']}') ?? 0) : 0;
  return base + extra;
}

num cartTotal(List items) => items.fold<num>(0, (sum, raw) {
      final item = Map<String, dynamic>.from(raw as Map);
      final q = int.tryParse('${item['quantity']}') ?? 0;
      return sum + cartLineUnitPrice(item) * q;
    });

/// « Poulet, Alloco » — vide si aucun choix.
String cartLineChoices(Map<String, dynamic> item) {
  final r = item['restaurant'];
  if (r is! Map) return '';
  final c = r['choices'];
  if (c is! List) return '';
  return c.map((e) => '$e').where((e) => e.isNotEmpty).join(', ');
}

String? cartLineNote(Map<String, dynamic> item) {
  final r = item['restaurant'];
  final n = r is Map ? r['note']?.toString().trim() : null;
  return (n == null || n.isEmpty) ? null : n;
}

bool cartLineIsRestaurant(Map<String, dynamic> item) {
  final r = item['restaurant'];
  return r is Map && r['restaurant'] == true;
}

/// Ligne de commande : « 🍽️ Poulet, Alloco » et « 📝 sans piment ».
/// Lit `restaurant_customizations` (instantané pris à la commande) et
/// `kitchen_note`. Vide pour un article non restaurant.
String orderItemDetails(Map<String, dynamic> item) {
  final lines = <String>[];
  final c = item['restaurant_customizations'];
  if (c is List && c.isNotEmpty) {
    final names = c
        .whereType<Map>()
        .map((e) => '${e['option_name'] ?? ''}'.trim())
        .where((e) => e.isNotEmpty)
        .join(', ');
    if (names.isNotEmpty) lines.add('🍽️ $names');
  }
  final note = item['kitchen_note']?.toString().trim();
  if (note != null && note.isNotEmpty) lines.add('📝 $note');
  return lines.join('\n');
}

String reorderMessage(int added, int skipped) {
  if (added == 0) return 'Aucun article disponible pour le moment (épuisé ou restaurant fermé).';
  final a = added == 1 ? '1 article remis au panier' : '$added articles remis au panier';
  if (skipped == 0) return '$a.';
  return '$a · $skipped indisponible${skipped > 1 ? 's' : ''}.';
}
