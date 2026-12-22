import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/support/presentation/support_pages.dart';

void main() {
  group('Aide façon libre-service Pinduoduo', () {
    test('les raccourcis mènent à la commande choisie', () {
      final s = helpShortcuts('abc-123');
      expect(s.map((e) => e.$2), [
        'Remboursement ou retour',
        'Suivre mon colis',
        'Retours et litiges',
        'Contacter le support',
      ]);
      expect(s[0].$3, '/orders/abc-123');
      expect(s[1].$3, '/delivery/abc-123');
      expect(s[2].$3, '/orders?etape=refund');
      expect(s[3].$3, isNull, reason: 'ouvre une demande au support');
    });

    test('sans commande, les raccourcis ouvrent « Mes commandes »', () {
      final s = helpShortcuts(null);
      expect(s[0].$3, '/orders');
      expect(s[1].$3, '/orders');
    });

    test('nom de la commande : référence, sinon début du numéro', () {
      expect(helpOrderTitle({'order_ref': 'CMD-0042', 'order_id': 'x'}), 'CMD-0042');
      expect(helpOrderTitle({'order_id': 'abcdef1234567'}), 'Commande ABCDEF12');
    });
  });
}
