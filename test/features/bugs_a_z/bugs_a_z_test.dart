import 'package:flutter_test/flutter_test.dart';

import 'package:marketplace_multiservices_burkina/core/navigation/app_navigation.dart';
import 'package:marketplace_multiservices_burkina/core/routing/route_access.dart';
import 'package:marketplace_multiservices_burkina/features/notifications/presentation/notifications_page.dart';

/// Corrections de la revue complète des bugs (25 déc. 2026).
void main() {
  group('toucher une notification du téléphone', () {
    test('nouvelle commande d’une boutique : ses commandes, pas la page client', () {
      expect(pushNotificationRoute({'type': 'new_order', 'order_id': 'o1', 'seller': 'true'}), '/seller/orders');
    });

    test('message de litige : le litige, pas les discussions', () {
      expect(pushNotificationRoute({'type': 'dispute_message', 'dispute_id': 'd1'}), '/litiges/d1');
    });

    test('réponse du support : la demande d’aide', () {
      expect(pushNotificationRoute({'type': 'support_reply', 'ticket_id': 't1'}), '/aide/t1');
      expect(pushNotificationRoute({'type': 'admin_support_ticket', 'ticket_id': 't2'}), '/aide/t2');
    });

    test('course d’entreprise : espace livreur ou entreprise, pas une commande boutique', () {
      expect(pushNotificationRoute({'type': 'company_order_assigned', 'order_id': 'c1'}), '/courier');
      expect(pushNotificationRoute({'type': 'company_order_update', 'order_id': 'c1'}), '/entreprise-livraison');
    });

    test('un identifiant douteux n’est jamais mis dans le chemin', () {
      expect(pushNotificationRoute({'type': 'dispute_message', 'dispute_id': '../admin'}), '/messages');
    });

    test('les autres alertes gardent leur écran', () {
      expect(pushNotificationRoute({'type': 'ride_update'}), '/mes-transports');
      expect(pushNotificationRoute({'type': 'order_paid', 'order_id': 'o2'}), '/orders/o2');
      expect(pushNotificationRoute({'type': 'admin_transport_agent_request'}), '/admin/partenaires');
    });
  });

  test('liste des notifications : réponse du support ouvre la demande', () {
    expect(notificationRouteFor({'type': 'support_reply', 'data': {'ticket_id': 't1'}}), '/aide/t1');
    expect(notificationRouteFor({'type': 'support_reply', 'data': {}}), '/aide');
  });

  test('marché et agents : connexion demandée avant d’ouvrir la page', () {
    expect(routeRequiresAuthentication('/marche'), isTrue);
    expect(routeRequiresAuthentication('/agent-marche'), isTrue);
    expect(routeRequiresAuthentication('/agent-transport'), isTrue);
  });
}
