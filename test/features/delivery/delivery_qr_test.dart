import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:marketplace_multiservices_burkina/features/checkout/presentation/widgets_delivery_code.dart';
import 'package:marketplace_multiservices_burkina/features/delivery/delivery_qr.dart';
import 'package:marketplace_multiservices_burkina/features/delivery/qr_code_view.dart';

const _pkg = '3f1c2d4e-5a6b-4c7d-8e9f-0a1b2c3d4e5f';
const _secret = 'AbCdEfGhIjKlMnOpQrStUvWxYz0123456789-_AbCde'; // 43 caractères
const _qr = 'MPBF1.$_pkg.$_secret';

Map<String, Object?> _ticketJson({String? qr, String expires = '2026-12-19T10:10:00Z'}) => {
      'package_id': _pkg,
      'shop_name': 'Épicerie Démo',
      'at_relay': false,
      'qr': qr ?? _qr,
      'backup_code': '482913',
      'expires_at': expires,
    };

void main() {
  test('the test secret has the server length', () {
    expect(_secret.length, 43);
  });

  group('payload', () {
    test('reads a delivery QR code', () {
      final parsed = parseDeliveryQrPayload(_qr);
      expect(parsed, isNotNull);
      expect(parsed!.packageId, _pkg);
      expect(parsed.secret.length, 43);
    });

    test('refuses anything else', () {
      expect(parseDeliveryQrPayload(null), isNull);
      expect(parseDeliveryQrPayload('019568'), isNull);
      expect(parseDeliveryQrPayload('https://exemple.com'), isNull);
      expect(parseDeliveryQrPayload('MPBF1.$_pkg.court'), isNull);
    });

    test('local check before asking the server', () {
      expect(deliveryScanLocalProblem(_qr, _pkg), isNull);
      expect(deliveryScanLocalProblem(' 482913 ', _pkg), isNull);
      expect(
        deliveryScanLocalProblem(_qr, '00000000-0000-4000-8000-000000000000'),
        contains('autre commande'),
      );
      expect(deliveryScanLocalProblem('bonjour', _pkg), contains('pas un code QR'));
    });

    test('backup codes are exactly 6 digits', () {
      expect(isDeliveryBackupCode('482913'), isTrue);
      expect(isDeliveryBackupCode('48291'), isFalse);
      expect(isDeliveryBackupCode('48291a'), isFalse);
    });
  });

  group('server answer', () {
    test('keeps only well-formed tickets that match their package', () {
      final batch = DeliveryQrBatch.fromResponse({
        'server_time': '2026-12-19T10:00:00Z',
        'packages': [
          _ticketJson(),
          _ticketJson(qr: 'MPBF1.00000000-0000-4000-8000-000000000000.$_secret'),
          'pas un objet',
        ],
      }, receivedAt: DateTime.utc(2026, 12, 19, 10, 0, 30));
      expect(batch.tickets, hasLength(1));
      expect(batch.tickets.single.backupCode, '482913');
      // Le téléphone avance de 30 s sur le serveur.
      expect(batch.clockOffset, const Duration(seconds: -30));
    });

    test('empty or unexpected answers give no ticket', () {
      expect(DeliveryQrBatch.fromResponse(null).tickets, isEmpty);
      expect(DeliveryQrBatch.fromResponse({'packages': []}).tickets, isEmpty);
    });
  });

  group('countdown', () {
    final ticket = DeliveryQrTicket.fromJson(_ticketJson())!;

    test('remaining time follows the server clock', () {
      final now = DateTime.utc(2026, 12, 19, 10, 0, 30);
      expect(
        deliveryQrRemaining(ticket, now: now, clockOffset: const Duration(seconds: -30)),
        const Duration(minutes: 10),
      );
      expect(deliveryQrRemaining(ticket, now: DateTime.utc(2026, 12, 19, 11)), Duration.zero);
    });

    test('a new code is asked one minute before expiry, never in a tight loop', () {
      expect(
        deliveryQrRefreshDelay(ticket, now: DateTime.utc(2026, 12, 19, 10)),
        const Duration(minutes: 9),
      );
      expect(
        deliveryQrRefreshDelay(ticket, now: DateTime.utc(2026, 12, 19, 10, 9, 50)),
        const Duration(seconds: 5),
      );
    });

    test('readable remaining time', () {
      expect(formatDeliveryQrRemaining(const Duration(minutes: 9, seconds: 5)), '9 min 05 s');
      expect(formatDeliveryQrRemaining(const Duration(seconds: 45)), '45 s');
    });
  });

  test('courier messages for each server answer', () {
    expect(deliveryScanStatusMessage('delivered'), contains('confirmée'));
    expect(deliveryScanStatusMessage('expired'), contains('actualiser'));
    expect(deliveryScanStatusMessage('used'), contains('déjà servi'));
    expect(deliveryScanStatusMessage('already_delivered'), contains('déjà servi'));
    expect(deliveryScanStatusMessage('invalid'), contains('5 essais'));
  });

  test('the QR code is announced only while the order waits for delivery', () {
    expect(orderAwaitsDeliveryQr('PAID'), isTrue);
    expect(orderAwaitsDeliveryQr('IN_TRANSIT'), isTrue);
    expect(orderAwaitsDeliveryQr('DELIVERED'), isFalse);
    expect(orderAwaitsDeliveryQr('CANCELLED'), isFalse);
    expect(orderAwaitsDeliveryQr('PENDING_PAYMENT'), isFalse);
  });

  group('customer card', () {
    final ticket = DeliveryQrTicket.fromJson(_ticketJson())!;

    Future<void> pump(WidgetTester tester, Duration remaining) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: DeliveryQrTicketCard(
              ticket: ticket,
              remaining: remaining,
              onRefresh: () {},
            ),
          ),
        ),
      ));
    }

    testWidgets('shows a QR code and never the digits by default', (tester) async {
      await pump(tester, const Duration(minutes: 9, seconds: 5));
      expect(find.byType(QrCodeView), findsOneWidget);
      expect(find.text('482913'), findsNothing);
      expect(find.textContaining('9 min 05 s'), findsOneWidget);
    });

    testWidgets('backup code only on request', (tester) async {
      await pump(tester, const Duration(minutes: 5));
      await tester.tap(find.text('Le livreur ne peut pas scanner ?'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('delivery-backup-code')), findsOneWidget);
      expect(find.text('482913'), findsOneWidget);
    });

    testWidgets('an expired code cannot reveal its backup code', (tester) async {
      await pump(tester, Duration.zero);
      expect(find.textContaining('Code expiré'), findsOneWidget);
      await tester.tap(find.text('Le livreur ne peut pas scanner ?'));
      await tester.pumpAndSettle();
      expect(find.text('482913'), findsNothing);
    });

    testWidgets('pending card shows no code', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: DeliveryQrPendingCard())));
      expect(find.textContaining('livreur sera en route'), findsOneWidget);
      expect(find.byType(QrCodeView), findsNothing);
    });
  });
}
