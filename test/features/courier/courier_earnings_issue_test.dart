import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/core/navigation/app_navigation.dart';
import 'package:marketplace_multiservices_burkina/features/courier/presentation/courier_labels.dart';
import 'package:marketplace_multiservices_burkina/features/notifications/presentation/notifications_page.dart'
    show notificationRouteFor;

void main() {
  group('gains du livreur', () {
    test('le résumé montre les courses et les montants en FCFA', () {
      final text = earningsSummaryText({
        'today_count': 2,
        'today_amount': 2000,
        'month_count': 14,
        'month_amount': '15500.0',
        'pending_amount': 7500,
      });
      expect(text, contains('Aujourd’hui : 2 courses · 2 000 FCFA'));
      expect(text, contains('Ce mois : 14 courses · 15 500 FCFA'));
      expect(text, contains('À recevoir : 7 500 FCFA'));
    });

    test('une seule course reste au singulier, rien ne donne 0 FCFA', () {
      expect(earningsLine(1, 1000), '1 course · 1 000 FCFA');
      expect(earningsLine(null, null), '0 course · 0 FCFA');
    });

    test('état d’un gain : à recevoir ou payé', () {
      expect(earningStatusLabel({'status': 'PENDING'}), 'À recevoir');
      expect(earningStatusLabel({'status': 'PAID', 'paid_at': null}), 'Payé');
      expect(
        earningStatusLabel({'status': 'PAID', 'paid_at': '2026-12-22T10:15:00Z'}),
        startsWith('Payé le 22/12/2026'),
      );
    });
  });

  group('livraison ratée', () {
    test('sans problème signalé, aucun bandeau', () {
      expect(missionIssueLabel({'status': 'IN_TRANSIT'}), isNull);
    });

    test('problème en attente de l’équipe', () {
      expect(
        missionIssueLabel({'issue_reason': 'CUSTOMER_ABSENT'}),
        contains('Client absent'),
      );
    });

    test('décisions de l’équipe', () {
      expect(
        missionIssueLabel({'issue_reason': 'OTHER', 'issue_resolution': 'REDELIVER'}),
        contains('livrez de nouveau'),
      );
      expect(
        missionIssueLabel({'issue_reason': 'OTHER', 'issue_resolution': 'RETURN_TO_SHOP'}),
        contains('rapportez ce colis'),
      );
      expect(missionReturnOrdered({'issue_resolution': 'RETURN_TO_SHOP'}), isTrue);
      expect(missionReturnOrdered({'issue_resolution': 'REDELIVER'}), isFalse);
    });

    test('une mission se rend seulement avant le retrait du colis', () {
      expect(missionReleasable('ASSIGNED'), isTrue);
      expect(missionReleasable('ACCEPTED'), isTrue);
      expect(missionReleasable('PICKED_UP'), isFalse);
      expect(missionReleasable('IN_TRANSIT'), isFalse);
    });

    test('erreurs lisibles', () {
      expect(courierActionError('assignment_not_releasable'), contains('déjà été pris'));
      expect(courierActionError('return_not_ordered'), contains('n’a pas demandé'));
      expect(courierActionError('return_photo_required'), contains('photo'));
    });
  });

  group('alertes du livreur', () {
    test('une alerte de mission ouvre l’espace livreur', () {
      for (final type in [
        'courier_new_mission',
        'courier_mission_assigned',
        'courier_issue_update',
        'courier_paid',
      ]) {
        expect(notificationRoute({'type': type, 'package_id': 'abc'}), '/courier');
        expect(notificationRouteFor({'type': type}), '/courier');
      }
    });

    test('les autres alertes ne changent pas', () {
      expect(notificationRoute({'order_id': 'abc123'}), '/orders/abc123');
      expect(notificationRoute({'type': 'unknown'}), '/notifications');
    });
  });
}
