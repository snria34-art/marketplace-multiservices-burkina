import 'package:flutter_test/flutter_test.dart';

import 'package:marketplace_multiservices_burkina/features/shop/presentation/shop_page.dart';

Map<String, dynamic> _product(int reviews, num? rating) => {
      'product_sales_stats': {'reviews_count': reviews, 'rating_avg': rating},
    };

void main() {
  test('l’en-tête de la boutique compte les avis de toute la boutique', () {
    // 60 articles chargés avec 1 avis chacun, mais 150 avis sur la boutique.
    final loaded = [for (var i = 0; i < 60; i++) _product(1, 4)];
    final summary = {'reviews_count': 150, 'rating_avg': 4.2};
    expect(shopHeaderReviewCount(summary, loaded), 150);
    expect(shopHeaderRating(summary, loaded), 4.2);
  });

  test('sans avis sur la boutique : aucune note', () {
    final summary = {'reviews_count': 0, 'rating_avg': null};
    expect(shopHeaderReviewCount(summary, const []), 0);
    expect(shopHeaderRating(summary, const []), isNull);
  });

  test('sans résumé serveur : repli sur les articles chargés', () {
    final loaded = [_product(1, 5), _product(3, 3)];
    expect(shopHeaderReviewCount(null, loaded), 4);
    expect(shopHeaderRating(null, loaded), closeTo(3.5, 0.001));
    expect(shopHeaderRating(const {}, loaded), closeTo(3.5, 0.001));
  });
}
