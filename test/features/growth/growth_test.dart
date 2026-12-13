import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/ai/presentation/ai_pages.dart';
import 'package:marketplace_multiservices_burkina/features/checkout/presentation/order_details_page.dart';
import 'package:marketplace_multiservices_burkina/features/growth/presentation/growth_pages.dart';
import 'package:marketplace_multiservices_burkina/features/notifications/presentation/notifications_page.dart';

void main() {
  test('compte à rebours des ventes flash', () {
    final now = DateTime(2026, 12, 4, 10, 0, 0);
    expect(countdownLabel(DateTime(2026, 12, 4, 12, 13, 45), now), '02:13:45');
    expect(countdownLabel(DateTime(2026, 12, 4, 9, 0, 0), now), '00:00:00');
  });

  test('libellé du paiement à la livraison', () {
    expect(paymentLabel('CASH_ON_DELIVERY', 'PROCESSING'), 'Paiement à la livraison • à payer au livreur');
    expect(paymentLabel('CASH_ON_DELIVERY', 'SUCCEEDED'), 'Paiement à la livraison • payé');
    expect(paymentLabel('CINETPAY', 'PENDING'), 'Mobile Money (CinetPay) • en attente');
  });

  test('messages d’erreur clairs', () {
    expect(growthError('flash_price_out_of_range'), contains('10 %'));
    expect(growthError('already_checked_in'), contains('demain'));
    expect(aiErrorMessage('FunctionException(status: 429, details: {error: ai_quota_exceeded})'), contains('demain'));
    expect(aiErrorMessage('ai_not_configured'), contains('OpenAI'));
  });

  test('notifications des devis', () {
    expect(notificationRouteFor({'type': 'rfq_new', 'data': {'seller': true}}), '/seller/devis');
    expect(notificationRouteFor({'type': 'rfq_quote', 'data': {}}), '/devis');
    expect(notificationRouteFor({'type': 'rfq_awarded', 'data': {'seller': true}}), '/discussions');
  });

  test('montants', () {
    expect(fcfa(4500000), '4 500 000 FCFA');
  });
}
