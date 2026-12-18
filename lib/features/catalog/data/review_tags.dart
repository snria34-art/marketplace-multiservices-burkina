/// Étiquettes positives qu'un acheteur peut cocher en laissant un avis.
/// Mêmes codes que la contrainte `reviews_praise_tags_check` de la base.
library;

const reviewPraiseTags = <String, String>{
  'GOOD_SERVICE': 'Service fiable',
  'GOOD_VALUE': 'Bon rapport qualité-prix',
  'GOOD_QUALITY': 'Bonne qualité',
  'EASY_TO_USE': 'Facile à utiliser',
  'AS_DESCRIBED': 'Conforme à la description',
  'FAST_DELIVERY': 'Livraison rapide',
  'WELL_PACKED': 'Bien emballé',
};

/// Libellé d'une étiquette ; null si le code est inconnu.
String? praiseTagLabel(Object? code) => reviewPraiseTags['$code'];

/// Nombre maximum d'étiquettes par avis.
const maxPraiseTags = 4;
