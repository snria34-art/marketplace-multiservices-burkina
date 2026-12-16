import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/checkout/models/delivery_qr.dart';

void main() {
  test('le QR encode le préfixe et le code à 6 chiffres', () {
    expect(deliveryQrPayload('402917'), 'LIVRAISON:402917');
  });

  test('le code se relit à l’identique depuis le QR', () {
    expect(parseDeliveryQr(deliveryQrPayload('402917')), '402917');
  });

  test('les espaces et retours autour du QR sont tolérés', () {
    expect(parseDeliveryQr('  LIVRAISON:402917 \n'), '402917');
  });

  test('un QR qui n’est pas de livraison est refusé', () {
    expect(parseDeliveryQr('https://example.com/produit/12'), isNull);
    expect(parseDeliveryQr('402917'), isNull);
    expect(parseDeliveryQr(''), isNull);
    expect(parseDeliveryQr(null), isNull);
  });

  test('un code mal formé est refusé', () {
    expect(parseDeliveryQr('LIVRAISON:4029'), isNull);
    expect(parseDeliveryQr('LIVRAISON:4029170'), isNull);
    expect(parseDeliveryQr('LIVRAISON:40291A'), isNull);
  });
}
