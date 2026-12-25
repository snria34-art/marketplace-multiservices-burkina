import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/core/format/error_text.dart';
import 'package:marketplace_multiservices_burkina/features/admin/presentation/admin_orders_categories_pages.dart';
import 'package:marketplace_multiservices_burkina/features/checkout/presentation/cancel_reason_banner.dart';
import 'package:marketplace_multiservices_burkina/features/checkout/presentation/order_details_page.dart';
import 'package:marketplace_multiservices_burkina/features/notifications/presentation/notifications_page.dart';

void main() {
  group('annulation par le client (paiement à la livraison)', () {
    test('possible tant que rien n’est parti', () {
      expect(
        canCustomerCancelCod(
          orderStatus: 'PAID',
          paymentProvider: 'CASH_ON_DELIVERY',
          paymentStatus: 'PROCESSING',
          groupStatuses: const ['PAID'],
        ),
        isTrue,
      );
      expect(
        canCustomerCancelCod(
          orderStatus: 'READY_FOR_PICKUP',
          paymentProvider: 'CASH_ON_DELIVERY',
          paymentStatus: 'PROCESSING',
          groupStatuses: const ['READY_FOR_PICKUP', 'CANCELLED'],
        ),
        isTrue,
      );
    });

    test('impossible après le départ ou avec un paiement en ligne', () {
      expect(
        canCustomerCancelCod(
          orderStatus: 'IN_TRANSIT',
          paymentProvider: 'CASH_ON_DELIVERY',
          paymentStatus: 'PROCESSING',
          groupStatuses: const ['IN_TRANSIT'],
        ),
        isFalse,
      );
      expect(
        canCustomerCancelCod(
          orderStatus: 'PAID',
          paymentProvider: 'WAVE',
          paymentStatus: 'SUCCEEDED',
          groupStatuses: const ['PAID'],
        ),
        isFalse,
      );
      expect(
        canCustomerCancelCod(
          orderStatus: 'PAID',
          paymentProvider: 'CASH_ON_DELIVERY',
          paymentStatus: 'SUCCEEDED',
          groupStatuses: const ['PAID'],
        ),
        isFalse,
      );
    });

    test('raisons d’annulation en mots simples', () {
      expect(cancelReasonText('CUSTOMER_COD'), contains('rien à payer'));
      expect(cancelReasonText('SHOP_NO_ANSWER'), contains('boutique'));
      expect(cancelReasonText('SUPPORT'), contains('service client'));
      expect(friendlyError('PostgrestException(message: order_already_shipped, code: P0001)'),
          contains('déjà parti'));
      expect(friendlyError('PostgrestException(message: cancel_reason_required, code: P0001)'),
          'Indiquez un motif.');
    });
  });

  test('l’équipe ne voit « Annuler » que pour les boutiques pas parties', () {
    final order = {
      'groups': [
        {'id': 'g1', 'shop': 'A', 'status': 'PAID', 'cancellable': true},
        {'id': 'g2', 'shop': 'B', 'status': 'IN_TRANSIT', 'cancellable': false},
      ],
    };
    expect(cancellableGroups(order).map((g) => g['id']), ['g1']);
    expect(cancellableGroups(const {'groups': null}), isEmpty);
  });

  test('les messages d’annulation de la boutique ouvrent ses commandes', () {
    for (final type in sellerOrderNotificationTypes) {
      expect(
        notificationRouteFor({'type': type, 'data': {'order_id': 'abc', 'seller': true}}),
        '/seller/orders',
      );
    }
  });
}
