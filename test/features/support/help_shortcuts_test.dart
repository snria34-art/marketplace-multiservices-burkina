import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/support/presentation/support_pages.dart';

Map<String, dynamic> _o(String id, String status) => {'order_id': id, 'status': status};

void main() {
  group('Aide façon libre-service Pinduoduo', () {
    test('libellés des raccourcis', () {
      expect(helpShortcuts(const []).map((e) => e.$2), [
        'Rembourser',
        'Suivre mon colis',
        'Retours et litiges',
        'Mes commandes',
      ]);
    });

    test('chaque raccourci ouvre une commande où son action existe', () {
      final orders = [
        _o('a-payer', 'PENDING_PAYMENT'),
        _o('en-route', 'IN_TRANSIT'),
        _o('livree', 'DELIVERED'),
      ];
      final s = helpShortcuts(orders);
      expect(s[0].$3, '/orders/livree', reason: 'remboursement : commande livrée');
      expect(s[1].$3, '/delivery/en-route', reason: 'suivi : pas une commande à payer');
      expect(s[2].$3, '/orders?etape=refund');
      expect(s[3].$3, '/orders');
    });

    test("la commande choisie dans l'encadré passe en premier si elle convient", () {
      final orders = [_o('livree-1', 'DELIVERED'), _o('livree-2', 'DELIVERED')];
      expect(helpShortcuts(orders, picked: orders[1])[0].$3, '/orders/livree-2');
      final annulee = _o('annulee', 'CANCELLED');
      final s = helpShortcuts([annulee, ...orders], picked: annulee);
      expect(s[0].$3, '/orders/livree-1');
      expect(s[1].$3, '/delivery/livree-1');
    });

    test('sans commande qui convient, les raccourcis ouvrent une liste', () {
      final s = helpShortcuts([_o('x', 'PENDING_PAYMENT'), _o('y', 'CANCELLED')]);
      expect(s[0].$3, '/orders?etape=review');
      expect(s[1].$3, '/orders');
    });

    test('nom de la commande : référence, sinon début du numéro', () {
      expect(helpOrderTitle({'order_ref': 'CMD-0042', 'order_id': 'x'}), 'CMD-0042');
      expect(helpOrderTitle({'order_id': 'abcdef1234567'}), 'Commande ABCDEF12');
    });
  });
}
