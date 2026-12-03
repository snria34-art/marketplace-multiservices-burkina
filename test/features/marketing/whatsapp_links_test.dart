import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/marketing/data/whatsapp_links.dart';
import 'package:marketplace_multiservices_burkina/features/marketing/presentation/seller_marketing_pages.dart';
import 'package:marketplace_multiservices_burkina/features/notifications/presentation/notifications_page.dart';

void main() {
  test('numéro burkinabè à 8 chiffres : indicatif 226 ajouté', () {
    expect(waNumber('70 00 00 00'), '22670000000');
    expect(waNumber('+226 70-00-00-00'), '22670000000');
    expect(waNumber('0022670000000'), '22670000000');
    expect(waNumber('12'), isNull);
    expect(waNumber(null), isNull);
  });

  test('lien de discussion WhatsApp avec message', () {
    final uri = whatsappChatUri('70000000', text: 'Bonjour')!;
    expect(uri.host, 'wa.me');
    expect(uri.path, '/22670000000');
    expect(uri.queryParameters['text'], 'Bonjour');
    expect(whatsappShareUri('Riz gras').queryParameters['text'], 'Riz gras');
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
