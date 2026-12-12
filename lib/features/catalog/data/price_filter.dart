/// Tri et budget choisis par le client pour la liste de produits.
enum PriceSort { recent, cheapest, priciest, popular }

class PriceFilter {
  const PriceFilter({this.sort = PriceSort.recent, this.min, this.max});

  final PriceSort sort;
  final num? min;
  final num? max;

  bool get isDefault => sort == PriceSort.recent && min == null && max == null;
  bool get hasBudget => min != null || max != null;

  PriceFilter copyWith({PriceSort? sort, num? min, num? max, bool clearBudget = false}) =>
      PriceFilter(
        sort: sort ?? this.sort,
        min: clearBudget ? null : (min ?? this.min),
        max: clearBudget ? null : (max ?? this.max),
      );
}

num _price(Map<String, dynamic> p) => num.tryParse('${p['price']}') ?? 0;

/// Applique le filtre sur une liste déjà chargée (utilisé pour la recherche
/// par mots, dont l'ordre de pertinence vient de la base).
List<Map<String, dynamic>> applyPriceFilter(
  List<Map<String, dynamic>> rows,
  PriceFilter f,
) {
  final out = rows.where((p) {
    final v = _price(p);
    if (f.min != null && v < f.min!) return false;
    if (f.max != null && v > f.max!) return false;
    return true;
  }).toList();
  switch (f.sort) {
    case PriceSort.cheapest:
      out.sort((a, b) => _price(a).compareTo(_price(b)));
    case PriceSort.priciest:
      out.sort((a, b) => _price(b).compareTo(_price(a)));
    case PriceSort.popular:
    case PriceSort.recent:
      break;
  }
  return out;
}

extension PriceSortApi on PriceSort {
  /// Valeur attendue par les fonctions SQL de la base.
  String get apiName => switch (this) {
        PriceSort.recent => 'recent',
        PriceSort.cheapest => 'cheapest',
        PriceSort.priciest => 'priciest',
        PriceSort.popular => 'popular',
      };
}

String priceSortLabel(PriceSort s) => switch (s) {
      PriceSort.recent => 'Nouveautés',
      PriceSort.cheapest => 'Moins chers',
      PriceSort.priciest => 'Plus chers',
      PriceSort.popular => 'Populaires',
    };
