/// Étiquettes positives qu'un acheteur peut cocher en laissant un avis.
/// Mêmes codes que la contrainte `reviews_praise_tags_check` de la base.
library;

import '../../../core/format/error_text.dart';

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

/// Message lisible quand l'envoi d'un avis est refusé par le serveur.
String reviewErrorMessage(Object error) {
  final text = '$error';
  if (text.contains('cannot_review_own_shop')) {
    return 'Vous ne pouvez pas noter votre propre boutique ni ses articles.';
  }
  if (text.contains('review_already_exists')) {
    return 'Vous avez déjà donné votre avis sur cet article.';
  }
  if (text.contains('review_window_expired_or_product_not_delivered') ||
      text.contains('review_requires_delivered_purchase')) {
    return 'Seuls les clients qui ont reçu l’article peuvent le noter, '
        'dans les 7 jours après la livraison.';
  }
  if (text.contains('invalid_rating')) {
    return 'Choisissez une note de 1 à 5 étoiles.';
  }
  return 'Avis non envoyé. ${friendlyError(error)}';
}
