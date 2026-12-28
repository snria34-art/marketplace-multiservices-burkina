import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/admin/presentation/admin_orders_categories_pages.dart';
import 'package:marketplace_multiservices_burkina/features/catalog/presentation/widgets/product_grid.dart';
import 'package:marketplace_multiservices_burkina/features/messaging/presentation/inbox.dart';
import 'package:marketplace_multiservices_burkina/features/notifications/presentation/notifications_page.dart';
import 'package:marketplace_multiservices_burkina/features/seller/presentation/seller_vacation_page.dart';

void main() {
  test('messages clairs quand le panier refuse', () {
    expect(cartErrorMessage('PostgrestException(message: shop_on_vacation)'), contains('en pause'));
    expect(cartErrorMessage('insufficient_inventory'), 'Stock insuffisant pour cette quantité.');
    expect(cartErrorMessage('variant_required'), contains('taille'));
  });

  test('mode vacances', () {
    final now = DateTime(2026, 12, 4, 10);
    expect(shopOnVacation({'vacation_until': '2026-12-10T23:59:00Z'}, now: now), isTrue);
    expect(shopOnVacation({'vacation_until': '2026-12-01T23:59:00Z'}, now: now), isFalse);
    expect(shopOnVacation({'vacation_until': null}, now: now), isFalse);
    expect(shopOnVacation(null, now: now), isFalse);
  });

  test('nouvelle commande : le vendeur va à ses commandes', () {
    final n = {'type': 'new_order', 'data': {'order_id': 'abc', 'seller': true}};
    expect(notificationRouteFor(n), '/seller/orders');
    expect(notificationCategory('new_order', {'seller': true}), 'seller');
    expect(
      notificationRouteFor({'type': 'order_group_preparing', 'data': {'order_id': 'abc'}}),
      '/orders/abc',
    );
  });

  test('statuts traduits pour l’admin', () {
    expect(translateStatuses('Épicerie (PAID), Mode (READY_FOR_PICKUP)'), 'Épicerie (À accepter), Mode (Prête)');
  });
}
