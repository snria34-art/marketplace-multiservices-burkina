import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/core/format/status_text.dart';
import 'package:marketplace_multiservices_burkina/core/geo/ewkb_point.dart';
import 'package:marketplace_multiservices_burkina/features/checkout/presentation/orders_page.dart';
import 'package:marketplace_multiservices_burkina/features/seller/presentation/agent_page.dart';

void main() {
  test('position du livreur envoyée par la base (geography en hexadécimal)', () {
    // SRID=4326;POINT(-1.522 12.37), tel que renvoyé par la base.
    final p = parseEwkbPoint('0101000020E6100000273108AC1C5AF8BF3D0AD7A370BD2840');
    expect(p, isNotNull);
    expect(p!.lat, closeTo(12.37, 1e-6));
    expect(p.lng, closeTo(-1.522, 1e-6));
    expect(parseEwkbPoint('pas un point'), isNull);
  });

  test('commande avec retour ou litige : « Retours et litiges »', () {
    final rows = markClaims([
      {'order_id': 'a', 'status': 'DELIVERED'},
      {'order_id': 'b', 'status': 'DELIVERED'},
    ], {'a'});
    expect(OrderBucket.of(rows[0]), OrderBucket.refund);
    expect(OrderBucket.of(rows[1]), OrderBucket.review);
  });

  test('agent : choix du client et note pour la cuisine', () {
    final line = agentItemLine({'quantity': 1, 'name': 'Riz gras', 'choices': 'Sans piment', 'note': 'Bien cuit'});
    expect(line, contains('Sans piment'));
    expect(line, contains('Bien cuit'));
  });

  test('statuts de devis, réservations et remboursements traduits', () {
    expect(quoteStatusLabel('PENDING'), 'En attente');
    expect(bookingStatusLabel('IN_PROGRESS'), 'En cours');
    expect(refundStatusLabel('REQUESTED'), 'Demandé');
    expect(evidenceTypeLabel('PHOTO'), 'Photo');
  });
}
