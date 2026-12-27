import 'package:supabase_flutter/supabase_flutter.dart';

import '../mobile_money.dart';

/// Accès au paiement mobile (fonction serveur `mobile-money-payment`).
///
/// Les clés des opérateurs restent sur le serveur : l'App n'envoie que la
/// commande, l'opérateur, le numéro et, pour Orange Money, le code reçu.
abstract class MobileMoneyGateway {
  Future<MobileMoneyOptions> options();
  Future<MobileMoneyState> status(String orderId);
  Future<MobileMoneyState> start({
    required String orderId,
    required MobileMoneyOperator operator,
    required String phone,
    String? otp,
  });
  Future<MobileMoneyState> cancel(String orderId);
}

class MobileMoneyRepository implements MobileMoneyGateway {
  const MobileMoneyRepository(this.client);

  final SupabaseClient client;

  static const _function = 'mobile-money-payment';

  Future<Object?> _call(Map<String, dynamic> body) async {
    try {
      final response = await client.functions.invoke(_function, body: body);
      return response.data;
    } on FunctionException catch (e) {
      // Le serveur renvoie un code court (« phone_invalid »…) : on le garde.
      final details = e.details;
      final code = details is Map ? details['error'] ?? details['reason'] : null;
      final reason = details is Map ? details['reason'] : null;
      throw StateError('${code ?? 'payment_error'} ${reason ?? ''} status: ${e.status}');
    }
  }

  @override
  Future<MobileMoneyOptions> options() async {
    try {
      return MobileMoneyOptions.fromJson(await _call({'action': 'options'}));
    } catch (_) {
      // Fonction absente ou réseau coupé : aucun moyen mobile proposé.
      return MobileMoneyOptions.closed;
    }
  }

  @override
  Future<MobileMoneyState> status(String orderId) async =>
      MobileMoneyState.fromJson(await _call({'action': 'status', 'order_id': orderId}));

  @override
  Future<MobileMoneyState> start({
    required String orderId,
    required MobileMoneyOperator operator,
    required String phone,
    String? otp,
  }) async =>
      MobileMoneyState.fromJson(await _call({
        'action': 'start',
        'order_id': orderId,
        'operator': operator.code,
        'phone': phone,
        if (otp != null && otp.isNotEmpty) 'otp': otp,
      }));

  @override
  Future<MobileMoneyState> cancel(String orderId) async =>
      MobileMoneyState.fromJson(await _call({'action': 'cancel', 'order_id': orderId}));
}
