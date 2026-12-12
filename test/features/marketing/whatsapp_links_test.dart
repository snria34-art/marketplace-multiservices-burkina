import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/marketing/data/whatsapp_links.dart';
import 'package:marketplace_multiservices_burkina/features/marketing/presentation/seller_marketing_pages.dart';
import 'package:marketplace_multiservices_burkina/features/notifications/presentation/notifications_page.dart';

void main() {
  test('partage d’un produit dans WhatsApp (sans numéro)', () {
    final uri = whatsappShareUri('Riz gras');
    expect(uri.host, 'wa.me');
    expect(uri.path, '/');
    expect(uri.queryParameters['text'], 'Riz gras');
    expect(productShareText('Riz', 'abc'), contains('product/abc'));
  });

  test('liens de réseaux : même règle que la base', () {
    expect(isValidSocialUrl('https://whatsapp.com/channel/0029Va'), isTrue);
    expect(isValidSocialUrl('https://chat.whatsapp.com/AbC123'), isTrue);
    expect(isValidSocialUrl('https://wa.me/22670000000'), isTrue);
    expect(isValidSocialUrl('https://www.facebook.com/marketplace.bf'), isTrue);
    expect(isValidSocialUrl('http://chat.whatsapp.com/AbC123'), isFalse);
    expect(isValidSocialUrl('https://evil.com/whatsapp.com/channel/x'), isFalse);
  });

  test('taux de clic et montants', () {
    expect(clickRate(0, 0), '—');
    expect(clickRate(1000, 32), '3,2 %');
    expect(formatFcfa(1500), '1 500 FCFA');
  });

  test('notifications de publicité et d’annonces', () {
    expect(notificationRouteFor({'type': 'ad_requested', 'data': {}}), '/admin/publicites');
    expect(notificationRouteFor({'type': 'ad_approved', 'data': {}}), '/seller/publicite');
    expect(notificationRouteFor({'type': 'announcement', 'data': {'link': '/promotions'}}), '/promotions');
    expect(notificationRouteFor({'type': 'announcement', 'data': {'link': null}}), isNull);
    expect(
      notificationRouteFor({'type': 'shop_post', 'data': {'product_id': 'abc'}}),
      '/product/abc',
    );
  });
}
