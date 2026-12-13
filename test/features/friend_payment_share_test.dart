import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/checkout/friend_payment_share.dart';

void main() {
  group('safePaymentUri', () {
    test('accepte une adresse HTTPS et retire les espaces', () {
      final uri = safePaymentUri('  https://pay.example.com/s/123 ');
      expect(uri, isNotNull);
      expect(uri!.host, 'pay.example.com');
    });

    test('refuse HTTP, les identifiants intégrés et les valeurs vides', () {
      expect(safePaymentUri('http://pay.example.com/s/123'), isNull);
      expect(safePaymentUri('https://user:secret@pay.example.com/s'), isNull);
      expect(safePaymentUri(''), isNull);
      expect(safePaymentUri('   '), isNull);
      expect(safePaymentUri(null), isNull);
    });
  });

  test('le message contient la référence de commande et le lien', () {
    final message = friendPaymentMessage(
      orderRef: 'CMD-12',
      paymentUri: Uri.parse('https://pay.example.com/s/123'),
    );

    expect(message, contains('CMD-12'));
    expect(message, contains('https://pay.example.com/s/123'));
  });

  test('le lien WhatsApp encode le message et ne contient aucun numéro', () {
    const message = 'Peux-tu payer ma commande ? Lien : https://pay.example.com/a?b=1&c=2';
    final uri = whatsappShareUri(message);

    expect(uri.host, 'wa.me');
    expect(uri.path, '/');
    expect(uri.queryParameters['text'], message);
    expect(uri.queryParameters.containsKey('phone'), isFalse);
  });
}
