import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/core/format/error_text.dart';
import 'package:marketplace_multiservices_burkina/features/notifications/presentation/notifications_page.dart';
import 'package:marketplace_multiservices_burkina/features/returns/return_labels.dart';

void main() {
  test('statuts de retour en français', () {
    expect(returnStatusLabel('REQUESTED'), 'Demandé');
    expect(returnStatusLabel('APPROVED'), 'Accepté');
    expect(returnStatusLabel('REJECTED'), 'Refusé');
    expect(returnStatusLabel('CLOSED'), 'Clos');
    expect(returnStatusLabel(null), '-');
  });

  test('le motif de la décision suit le statut', () {
    expect(returnStatusWithNote('REJECTED', ' Article porté '), 'Refusé\nMotif : Article porté');
    expect(returnStatusWithNote('APPROVED', null), 'Accepté');
    expect(returnStatusWithNote('APPROVED', '  '), 'Accepté');
  });

  test('seule une demande est à décider ; un retour accepté peut être clos', () {
    expect(returnCanBeDecided('REQUESTED'), isTrue);
    expect(returnCanBeDecided('APPROVED'), isFalse);
    expect(returnCanBeClosed('APPROVED'), isTrue);
    expect(returnCanBeClosed('REQUESTED'), isFalse);
    expect(returnCanBeClosed('REJECTED'), isFalse);
    expect(returnCanBeClosed('CLOSED'), isFalse);
  });

  test('notifications de retour : la boutique ouvre ses retours, le client sa commande', () {
    const data = {'order_id': 'abc', 'return_id': 'r1', 'seller': true};
    expect(notificationRouteFor({'type': 'seller_return_requested', 'data': data}), '/seller/retours');
    expect(notificationRouteFor({'type': 'seller_return_decided', 'data': data}), '/seller/retours');
    expect(
      notificationRouteFor({'type': 'return_decided', 'data': {'order_id': 'abc', 'status': 'APPROVED'}}),
      '/orders/abc',
    );
  });

  test('erreurs de retour lisibles', () {
    expect(friendlyError(Exception('return_note_required')), 'Indiquez le motif : le client le verra.');
    expect(friendlyError(Exception('return_already_decided')),
        'Cette demande de retour a déjà été traitée. Actualisez la page.');
    expect(friendlyError(Exception('return_not_found')), 'Demande de retour introuvable. Actualisez la page.');
  });
}
