import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/notifications/presentation/notifications_page.dart';

Map<String, dynamic> n(String type, String at, {String? order}) => {
      'type': type,
      'created_at': at,
      'data': {if (order != null) 'order_id': order, 'type': type},
    };

void main() {
  test('Une commande se lit dans l’ordre : créée, colis, confirmée, livrée', () {
    final items = [
      n('order_delivered', '2026-12-19T23:26:10Z', order: 'A'),
      n('order_paid', '2026-12-19T23:25:30Z', order: 'A'),
      n('delivery_update', '2026-12-19T23:25:00Z'),
      n('order_created', '2026-12-19T23:25:00Z', order: 'A'),
    ];
    expect(orderStepsInOrder(items).map((e) => e['type']), [
      'order_created',
      'delivery_update',
      'order_paid',
      'order_delivered',
    ]);
  });

  test('La commande la plus récente reste en haut, les autres notifications à leur place', () {
    final items = [
      n('coupon_granted', '2026-12-20T10:00:00Z'),
      n('order_paid', '2026-12-20T09:00:10Z', order: 'B'),
      n('order_created', '2026-12-20T09:00:00Z', order: 'B'),
      n('order_paid', '2026-12-19T08:00:10Z', order: 'A'),
      n('order_created', '2026-12-19T08:00:00Z', order: 'A'),
    ];
    final out = orderStepsInOrder(items);
    expect(out.map((e) => '${e['type']}:${(e['data'] as Map)['order_id'] ?? '-'}'), [
      'coupon_granted:-',
      'order_created:B',
      'order_paid:B',
      'order_created:A',
      'order_paid:A',
    ]);
  });
}
