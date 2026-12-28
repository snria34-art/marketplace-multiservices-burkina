import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/checkout/presentation/orders_page.dart';

void main() {
  test('photos de commande : une par article, 3 au plus, avec le total', () {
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
          {'product_id': 'p1', 'product_image_path': 'orders/b1.jpg'},
        ],
      },
      {
        'order_id': 'B',
        'order_items': [
          {'product_id': 'p3', 'product_image_path': 'orders/b3.jpg'},
          {'product_id': 'p4', 'product_image_path': 'orders/b4.jpg'},
          {'product_id': 'p5', 'product_image_path': 'orders/b5.jpg'},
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
    expect(thumbs['A']!.paths, ['orders/a.jpg']);
    expect(thumbs['A']!.items, 1);
    expect(thumbs['B']!.paths, ['products/p2-1.jpg', 'orders/b1.jpg', 'orders/b3.jpg']);
    expect(thumbs['B']!.items, 5);
    expect(thumbs.containsKey('C'), isFalse);
  });
}
