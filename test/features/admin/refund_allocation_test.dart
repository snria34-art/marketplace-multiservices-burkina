import 'package:flutter_test/flutter_test.dart';

import 'package:marketplace_multiservices_burkina/features/admin/models/refund_allocation.dart';

void main() {
  const itemA = RefundAllocationCandidate(
    orderItemId: 'item-a',
    orderGroupId: 'group-a',
    sellerId: 'seller-a',
    orderedQuantity: 3,
    lineTotal: 10000,
    productName: 'Pagne',
  );
  const itemB = RefundAllocationCandidate(
    orderItemId: 'item-b',
    orderGroupId: 'group-b',
    sellerId: 'seller-b',
    orderedQuantity: 1,
    lineTotal: 70000,
  );

  group('RefundAllocationCandidate', () {
    test('parses numeric strings from Postgres', () {
      final c = RefundAllocationCandidate.fromRow({
        'order_item_id': 'x',
        'order_group_id': 'g',
        'seller_id': 's',
        'ordered_quantity': 2,
        'line_total': '5000.00',
      });
      expect(c.lineTotal, 5000);
    });

    test('rejects fractional or missing values', () {
      expect(
        () => RefundAllocationCandidate.fromRow({
          'order_item_id': 'x',
          'order_group_id': 'g',
          'ordered_quantity': 1,
          'line_total': '10.5',
        }),
        throwsFormatException,
      );
    });

    test('suggested amount never exceeds the line total', () {
      expect(itemA.suggestedAmount(1), 3333);
      expect(itemA.suggestedAmount(2), 6666);
      expect(itemA.suggestedAmount(3), 10000);
      expect(itemA.suggestedAmount(0), 0);
    });
  });

  group('RefundAllocationDraft', () {
    test('seller-funded item debits only the seller, net of commission', () {
      final d = RefundAllocationDraft.item(
        orderItemId: 'item-a',
        quantity: 1,
        customerAmount: 3333,
        commissionReversalAmount: 333,
      );
      expect(d.toJson(), {
        'allocation_type': 'ITEM',
        'order_item_id': 'item-a',
        'quantity': 1,
        'customer_amount': 3333,
        'seller_net_debit': 3000,
        'commission_reversal_amount': 333,
        'platform_funded_amount': 0,
      });
    });

    test('platform-funded item never debits the seller', () {
      final d = RefundAllocationDraft.item(
        orderItemId: 'item-a',
        quantity: 1,
        customerAmount: 3333,
        funding: RefundFunding.platform,
        commissionReversalAmount: 500,
      );
      expect(d.sellerNetDebit, 0);
      expect(d.commissionReversalAmount, 0);
      expect(d.platformFundedAmount, 3333);
    });

    test('platform adjustment has no item reference', () {
      final json = RefundAllocationDraft.platformAdjustment(1000).toJson();
      expect(json.containsKey('order_item_id'), isFalse);
      expect(json.containsKey('quantity'), isFalse);
      expect(json['platform_funded_amount'], 1000);
    });
  });

  group('validateRefundAllocations', () {
    test('accepts a single-shop partial refund without touching shop B', () {
      final drafts = [
        RefundAllocationDraft.item(orderItemId: 'item-a', quantity: 1, customerAmount: 3333),
      ];
      final errors = validateRefundAllocations(
        refundAmount: 3333,
        drafts: drafts,
        candidates: const [itemA, itemB],
      );
      expect(errors, isEmpty);
      expect(drafts.where((d) => d.orderItemId == 'item-b'), isEmpty);
    });

    test('accepts item + delivery fee charged to the platform', () {
      final errors = validateRefundAllocations(
        refundAmount: 4333,
        drafts: [
          RefundAllocationDraft.item(orderItemId: 'item-a', quantity: 1, customerAmount: 3333),
          RefundAllocationDraft.platformAdjustment(1000),
        ],
        candidates: const [itemA, itemB],
      );
      expect(errors, isEmpty);
    });

    test('rejects a total that differs from the refund amount', () {
      final errors = validateRefundAllocations(
        refundAmount: 5000,
        drafts: [RefundAllocationDraft.item(orderItemId: 'item-a', quantity: 1, customerAmount: 3333)],
        candidates: const [itemA],
      );
      expect(errors.single, contains('différent du remboursement'));
    });

    test('rejects quantity above ordered and amount above line total', () {
      final errors = validateRefundAllocations(
        refundAmount: 12000,
        drafts: [RefundAllocationDraft.item(orderItemId: 'item-a', quantity: 4, customerAmount: 12000)],
        candidates: const [itemA],
      );
      expect(errors, hasLength(2));
    });

    test('rejects unknown items, duplicates and empty lists', () {
      expect(
        validateRefundAllocations(refundAmount: 1, drafts: const [], candidates: const [itemA]),
        isNotEmpty,
      );
      final unknown = validateRefundAllocations(
        refundAmount: 100,
        drafts: [RefundAllocationDraft.item(orderItemId: 'other', quantity: 1, customerAmount: 100)],
        candidates: const [itemA],
      );
      expect(unknown.first, contains('inconnu'));
      final dup = validateRefundAllocations(
        refundAmount: 200,
        drafts: [
          RefundAllocationDraft.item(orderItemId: 'item-a', quantity: 1, customerAmount: 100),
          RefundAllocationDraft.item(orderItemId: 'item-a', quantity: 1, customerAmount: 100),
        ],
        candidates: const [itemA],
      );
      expect(dup, contains(contains('qu\'une fois')));
    });

    test('rejects commission reversal larger than the customer amount', () {
      final errors = validateRefundAllocations(
        refundAmount: 100,
        drafts: [
          RefundAllocationDraft.item(
            orderItemId: 'item-a',
            quantity: 1,
            customerAmount: 100,
            commissionReversalAmount: 150,
          ),
        ],
        candidates: const [itemA],
      );
      expect(errors, contains(contains('négatifs')));
    });
  });
}
