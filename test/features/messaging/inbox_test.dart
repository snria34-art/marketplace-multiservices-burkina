import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/messaging/presentation/inbox.dart';
import 'package:marketplace_multiservices_burkina/features/notifications/presentation/notifications_page.dart';

void main() {
  test('chaque notification va dans le bon fil officiel', () {
    expect(notificationCategory('announcement', {}), 'promo');
    expect(notificationCategory('coupon_granted', {}), 'promo');
    expect(notificationCategory('group_buy_success', {}), 'promo');
    expect(notificationCategory('price_drop', {}), 'promo');
    expect(notificationCategory('order_paid', {'order_id': 'x'}), 'orders');
    expect(notificationCategory('dispute_opened', {}), 'orders');
    expect(notificationCategory('ORDER_STATUS', {}), 'orders');
    expect(notificationCategory('delivery_assigned', {'order_id': 'x'}), 'delivery');
    expect(notificationCategory('product_answer', {}), 'interactions');
    expect(notificationCategory('ad_approved', {}), 'seller');
    expect(notificationCategory('low_stock', {}), 'seller');
    expect(notificationCategory('shop_message', {}), 'chat');
    expect(notificationCategory('welcome', {}), 'other');
  });

  test('heure comme Pinduoduo', () {
    final now = DateTime(2026, 12, 3, 23, 0); // jeudi
    expect(formatInboxTime(DateTime(2026, 12, 3, 11, 4), now), '11:04');
    expect(formatInboxTime(DateTime(2026, 12, 2, 9, 0), now), 'hier');
    expect(formatInboxTime(DateTime(2026, 11, 30, 9, 0), now), 'lundi');
    expect(formatInboxTime(DateTime(2026, 11, 23, 9, 0), now), '23/11/26');
    expect(formatInboxTime(null, now), '');
  });

  test('lien d’annonce : seules les pages connues', () {
    expect(notificationRouteFor({'type': 'announcement', 'data': {'link': '/top-ventes'}}), '/top-ventes');
    expect(notificationRouteFor({'type': 'announcement', 'data': {'link': '/admin'}}), isNull);
  });
}
