import 'package:flutter_test/flutter_test.dart';

import 'package:marketplace_multiservices_burkina/features/notifications/presentation/notifications_page.dart';

void main() {
  test('baisse de prix et réponse du vendeur ouvrent la fiche produit', () {
    expect(
      NotificationsPage.routeFor({
        'type': 'price_drop',
        'data': {'product_id': 'p1'},
      }),
      '/product/p1',
    );
    expect(
      NotificationsPage.routeFor({
        'type': 'product_answer',
        'data': {'product_id': 'p2'},
      }),
      '/product/p2',
    );
  });

  test('question client : ouvre la page vendeur des questions', () {
    expect(
      NotificationsPage.routeFor({'type': 'product_question', 'data': {}}),
      '/seller/questions',
    );
  });
}
