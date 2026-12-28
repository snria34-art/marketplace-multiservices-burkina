import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/checkout/presentation/orders_page.dart';

void main() {
  test('photo de commande : copie de l’article, sinon photo du produit', () {
    final groups = [
      {
        'order_id': 'A',
        'order_items': [
          {'product_id': 'p1', 'product_image_path': 'orders/a.jpg'},
        ],
      },
      {
        'order_id': 'B',
        'order_items': [
          {'product_id': 'p2', 'product_image_path': null},
        ],
      },
      {
        'order_id': 'C',
        'order_items': [
          {'product_id': 'p9', 'product_image_path': ''},
        ],
      },
    ];
    final images = [
      {'product_id': 'p2', 'storage_path': 'products/p2-1.jpg'},
      {'product_id': 'p2', 'storage_path': 'products/p2-2.jpg'},
    ];
    final thumbs = pickOrderThumbs(groups, images);
    expect(thumbs['A'], 'orders/a.jpg');
    expect(thumbs['B'], 'products/p2-1.jpg');
    expect(thumbs.containsKey('C'), isFalse);
  });
}
