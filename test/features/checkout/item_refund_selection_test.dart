import 'package:flutter_test/flutter_test.dart';

import 'package:marketplace_multiservices_burkina/features/checkout/models/item_refund_selection.dart';

void main() {
  final groups = <Map<String, dynamic>>[
    {
      'shops': {'name': 'Boutique A'},
      'order_items': [
        {'id': 'a1', 'product_name': 'Pagne', 'quantity': 3, 'total_price': '10000.00'},
        {'id': 'bad', 'product_name': 'Invalide', 'quantity': 0, 'total_price': 500},
      ],
    },
    {
      'shops': {'name': 'Boutique B'},
      'order_items': [
        {'id': 'b1', 'product_name': 'Radio', 'quantity': 1, 'total_price': 70000},
      ],
    },
    {'order_items': 'not-a-list'},
  ];

  test('builds refundable items from order groups and skips invalid lines', () {
    final items = RefundableItem.fromGroups(groups);
    expect(items.map((i) => i.orderItemId), ['a1', 'b1']);
    expect(items.first.shopName, 'Boutique A');
    expect(items.first.lineTotal, 10000);
  });

  test('estimates never exceed the line total', () {
    final pagne = RefundableItem.fromGroups(groups).first;
    expect(pagne.estimate(0), 0);
    expect(pagne.estimate(1), 3333);
    expect(pagne.estimate(3), 10000);
    expect(pagne.estimate(5), 10000);
  });

  test('selection clamps quantities and sends ids and quantities only', () {
    final selection = ItemRefundSelection(RefundableItem.fromGroups(groups));
    expect(selection.isEmpty, isTrue);

    selection.setQuantity('a1', 5);
    selection.setQuantity('unknown', 1);
    expect(selection.quantityOf('a1'), 3);
    expect(selection.quantityOf('unknown'), 0);

    selection.setQuantity('a1', 1);
    expect(selection.estimatedTotal, 3333);
    expect(selection.toPayload(), [
      {'order_item_id': 'a1', 'quantity': 1},
    ]);
    expect(selection.toPayload().single.containsKey('amount'), isFalse);

    selection.setQuantity('a1', 0);
    expect(selection.isEmpty, isTrue);
  });

  test('maps known server refusals to user messages', () {
    expect(describeItemRefundError(Exception('refund_quantity_exceeds_remaining')),
        contains('déjà'));
    expect(describeItemRefundError(Exception('refund_amount_exceeds_payment')),
        contains('remboursable'));
    expect(describeItemRefundError(Exception('boom')), contains('Réessayez'));
  });
}
