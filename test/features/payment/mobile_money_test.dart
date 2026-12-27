import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/core/providers/repository_providers.dart';
import 'package:marketplace_multiservices_burkina/features/payment/data/mobile_money_repository.dart';
import 'package:marketplace_multiservices_burkina/features/payment/mobile_money.dart';
import 'package:marketplace_multiservices_burkina/features/payment/presentation/mobile_money_payment_page.dart';

const _order = 'dd700000-0000-4000-8000-000000000001';

MobileMoneyState _state(String status, {String order = 'PENDING_PAYMENT', String? error, String? op, String? message}) =>
    MobileMoneyState.fromJson({
      'order_id': _order,
      'order_status': order,
      'amount': 5000,
      'status': status,
      'operator': op,
      'last_error': error,
      'phone_hint': '•• •• •• 56',
      'next_action': message == null ? null : {'type': 'WAIT', 'message': message},
    });

/// Faux serveur : réponses programmées, appels notés.
class _FakeGateway implements MobileMoneyGateway {
  _FakeGateway({required this.opts, required this.statuses});

  final MobileMoneyOptions opts;
  final List<MobileMoneyState> statuses;
  MobileMoneyState? afterStart;
  Object? startError;
  final calls = <String>[];

  @override
  Future<MobileMoneyOptions> options() async => opts;

  @override
  Future<MobileMoneyState> status(String orderId) async {
    calls.add('status');
    return statuses.length > 1 ? statuses.removeAt(0) : statuses.first;
  }

  @override
  Future<MobileMoneyState> start({
    required String orderId,
    required MobileMoneyOperator operator,
    required String phone,
    String? otp,
  }) async {
    calls.add('start ${operator.code} $phone ${otp ?? '-'}');
    if (startError != null) throw startError!;
    return afterStart!;
  }

  @override
  Future<MobileMoneyState> cancel(String orderId) async {
    calls.add('cancel');
    return _state('PENDING', error: 'cancelled_by_customer');
  }
}

final _allOpen = MobileMoneyOptions.fromJson({
  'test_mode': true,
  'operators': [
    {'code': 'ORANGE_MONEY', 'available': true, 'flow': 'OTP'},
    {'code': 'MOOV_MONEY', 'available': true, 'flow': 'PUSH'},
    {'code': 'WAVE', 'available': true, 'flow': 'PUSH'},
  ],
});

Future<void> _pump(WidgetTester tester, _FakeGateway gateway, {MobileMoneyOperator? op, String? phone}) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.75;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [mobileMoneyProvider.overrideWithValue(gateway)],
    child: MaterialApp(
      home: MobileMoneyPaymentPage(
        orderId: _order,
        initialOperator: op,
        initialPhone: phone,
        pollEvery: const Duration(milliseconds: 100),
      ),
    ),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  group('Règles du paiement mobile', () {
    test('numéros du Burkina', () {
      expect(normalizeBurkinaPhone('70 12 34 56'), '70123456');
      expect(normalizeBurkinaPhone('+226 07 12 34 56'), '07123456');
      expect(normalizeBurkinaPhone('0022670123456'), '70123456');
      expect(normalizeBurkinaPhone('25301234'), isNull);
      expect(normalizeBurkinaPhone('701234'), isNull);
      expect(formatBurkinaPhone('70123456'), '70 12 34 56');
    });

    test('code Orange Money à composer', () {
      expect(orangeOtpUssd(5000), '*144*4*6*5000#');
    });

    test('étapes', () {
      expect(_state('NONE').step, MobileMoneyStep.ready);
      expect(_state('PENDING', error: 'timeout').step, MobileMoneyStep.ready);
      expect(_state('PROCESSING').step, MobileMoneyStep.waiting);
      expect(_state('SUCCEEDED', order: 'PAID').step, MobileMoneyStep.paid);
      expect(_state('PENDING', order: 'CANCELLED').step, MobileMoneyStep.closed);
      // Paiement à la livraison choisi ensuite : plus rien à payer ici.
      expect(_state('PROCESSING', order: 'PAID').step, MobileMoneyStep.closed);
    });

    test('messages clairs, sans code technique', () {
      expect(failureReasonText('insufficient_funds'), contains('Solde insuffisant'));
      expect(failureReasonText('nimporte'), contains('refusé'));
      expect(mobileMoneyErrorText(StateError('phone_invalid status: 400')), contains('8 chiffres'));
      expect(mobileMoneyErrorText(StateError('declined otp_invalid status: 402')), contains('Code incorrect'));
      expect(mobileMoneyErrorText(StateError('operator_not_configured status: 503')), contains('pas encore ouvert'));
    });

    test('options du serveur', () {
      expect(MobileMoneyOptions.fromJson(null).anyAvailable, isFalse);
      expect(_allOpen.isAvailable(MobileMoneyOperator.wave), isTrue);
      expect(_allOpen.of(MobileMoneyOperator.orange)?.flow, MobileMoneyFlow.otp);
    });
  });

  group('Écran de paiement', () {
    testWidgets('Orange Money : code à composer, puis code obligatoire', (tester) async {
      final gateway = _FakeGateway(opts: _allOpen, statuses: [_state('NONE')]);
      await _pump(tester, gateway, op: MobileMoneyOperator.orange, phone: '70123456');

      expect(find.text('5 000 FCFA'), findsOneWidget);
      expect(find.textContaining('MODE TEST'), findsOneWidget);
      expect(find.text('Composer *144*4*6*5000#'), findsOneWidget);

      await tester.tap(find.byKey(const Key('mm-pay')));
      await tester.pump();
      expect(find.text('Tapez le code reçu d’Orange Money.'), findsOneWidget);
      expect(gateway.calls.where((c) => c.startsWith('start')), isEmpty);
    });

    testWidgets('Moov Money : attente puis paiement reçu', (tester) async {
      final gateway = _FakeGateway(opts: _allOpen, statuses: [
        _state('NONE'),
        _state('PROCESSING', op: 'MOOV_MONEY', message: 'Tapez votre code secret'),
        _state('SUCCEEDED', order: 'PAID', op: 'MOOV_MONEY'),
      ]);
      gateway.afterStart = _state('PROCESSING', op: 'MOOV_MONEY', message: 'Tapez votre code secret');
      await _pump(tester, gateway, op: MobileMoneyOperator.moov);

      await tester.enterText(find.byKey(const Key('mm-phone')), '+226 70 12 34 56');
      await tester.tap(find.byKey(const Key('mm-pay')));
      await tester.pump();
      await tester.pump();
      expect(gateway.calls, contains('start MOOV_MONEY 70123456 -'));
      expect(find.text('En attente de validation'), findsOneWidget);
      expect(find.text('Tapez votre code secret'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump();
      expect(find.text('Paiement reçu'), findsOneWidget);
      expect(find.textContaining('avec Moov Money'), findsOneWidget);
    });

    testWidgets('refus : la raison est expliquée et on peut réessayer', (tester) async {
      final gateway = _FakeGateway(opts: _allOpen, statuses: [
        _state('PENDING', error: 'insufficient_funds', op: 'WAVE'),
      ]);
      await _pump(tester, gateway);
      expect(find.text('Solde insuffisant sur ce compte Mobile Money.'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.byKey(const Key('mm-pay'))).onPressed, isNotNull);
    });

    testWidgets('arrêter un paiement en cours', (tester) async {
      final gateway = _FakeGateway(opts: _allOpen, statuses: [
        _state('PROCESSING', op: 'WAVE', message: 'Ouvrez Wave'),
      ]);
      await _pump(tester, gateway);
      await tester.tap(find.byKey(const Key('mm-stop')));
      await tester.pump();
      await tester.pump();
      expect(gateway.calls, contains('cancel'));
      expect(find.textContaining('Rien n’a été prélevé'), findsOneWidget);
      // L'écran ne tourne plus en boucle une fois l'attente finie.
      await tester.pumpAndSettle();
      expect(find.text('En attente de validation'), findsNothing);
    });

    testWidgets('rien d’ouvert : bientôt disponible, paiement bloqué', (tester) async {
      final gateway = _FakeGateway(opts: MobileMoneyOptions.closed, statuses: [_state('NONE')]);
      await _pump(tester, gateway);
      expect(find.text('Bientôt disponible'), findsNWidgets(3));
      expect(find.textContaining('ouvre bientôt'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.byKey(const Key('mm-pay'))).onPressed, isNull);
    });
  });
}
