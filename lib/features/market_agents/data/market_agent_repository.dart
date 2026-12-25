import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/providers/repository_providers.dart';
import '../market_agent_labels.dart';

final marketAgentRepositoryProvider = Provider<MarketAgentRepository?>((ref) {
  final client = ref.watch(supabaseProvider);
  return client == null ? null : MarketAgentRepository(client);
});

/// Appels à la base pour les courses au marché.
/// Toutes les règles (droits, étapes, montants) sont vérifiées côté serveur.
class MarketAgentRepository {
  const MarketAgentRepository(this.client);

  final SupabaseClient client;

  static List<Map<String, dynamic>> _list(Object? raw) =>
      raw is List ? raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : const [];

  static Map<String, dynamic> _map(Object? raw) => raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};

  // Inscription de l'agent ------------------------------------------------------
  Future<Map<String, dynamic>?> myAgent() async {
    final raw = await client.rpc('my_market_agent');
    return raw is Map ? Map<String, dynamic>.from(raw) : null;
  }

  Future<void> requestAgent({
    required String displayName,
    required String market,
    required String phone,
    required List<int> days,
  }) => client.rpc(
    'request_market_agent',
    params: {'p_display_name': displayName, 'p_market': market, 'p_phone': phone, 'p_days': days},
  );

  Future<void> updateAgent(String market, String phone, List<int> days) =>
      client.rpc('market_agent_update', params: {'p_market': market, 'p_phone': phone, 'p_days': days});

  Future<void> setAvailable(bool available) =>
      client.rpc('transport_agent_set_available', params: {'p_kind': 'MARKET', 'p_available': available});

  // Côté client ------------------------------------------------------------------
  Future<List<Map<String, dynamic>>> agentsForDay(DateTime day) async =>
      _list(await client.rpc('market_agents_for_day', params: {'p_date': marketDateParam(day)}));

  Future<String> sendList({
    required String agentId,
    required DateTime day,
    required List<Map<String, String>> items,
    required num budget,
    required Map<String, dynamic> address,
    required String phone,
    String? note,
  }) async =>
      '${await client.rpc('market_send_list', params: {'p_agent_id': agentId, 'p_market_date': marketDateParam(day), 'p_items': items, 'p_budget': budget, 'p_address': address, 'p_phone': phone, 'p_note': note})}';

  Future<List<Map<String, dynamic>>> myErrands() async => _list(await client.rpc('my_market_errands'));

  Future<void> resend(String id, num budget) =>
      client.rpc('market_resend_list', params: {'p_errand_id': id, 'p_budget': budget});

  Future<void> cancel(String id) => client.rpc('market_cancel_list', params: {'p_errand_id': id});

  Future<void> rate(String id, int rating, String? comment) =>
      client.rpc('market_rate_agent', params: {'p_errand_id': id, 'p_rating': rating, 'p_comment': comment});

  // Côté agent -------------------------------------------------------------------
  Future<List<Map<String, dynamic>>> agentErrands() async => _list(await client.rpc('agent_market_errands'));

  Future<Map<String, dynamic>> earnings() async => _map(await client.rpc('agent_earnings_summary'));

  Future<void> accept(String id) => client.rpc('market_accept_list', params: {'p_errand_id': id});

  Future<void> refuse(String id, String reason, {String? note, num? proposedAmount}) => client.rpc(
    'market_refuse_list',
    params: {'p_errand_id': id, 'p_reason': reason, 'p_note': note, 'p_proposed_amount': proposedAmount},
  );

  Future<void> markBought(String id, num spent) =>
      client.rpc('market_mark_bought', params: {'p_errand_id': id, 'p_spent_amount': spent});

  Future<List<Map<String, dynamic>>> couriers(String id) async =>
      _list(await client.rpc('market_couriers', params: {'p_errand_id': id}));

  Future<void> pickCourier(String id, String courierId, num? deliveryFee) => client.rpc(
    'market_pick_courier',
    params: {'p_errand_id': id, 'p_courier_id': courierId, 'p_delivery_fee': deliveryFee},
  );

  /// Libère le livreur appelé (il ne répond pas, il ne vient pas) pour en choisir un autre.
  Future<void> releaseCourier(String id) => client.rpc('market_release_courier', params: {'p_errand_id': id});

  // Côté livreur -----------------------------------------------------------------
  Future<List<Map<String, dynamic>>> courierJobs() async => _list(await client.rpc('courier_market_jobs'));

  Future<void> courierAnswer(String id, bool accept) =>
      client.rpc('courier_market_answer', params: {'p_errand_id': id, 'p_accept': accept});

  Future<void> courierUpdate(String id, String status) =>
      client.rpc('courier_market_update', params: {'p_errand_id': id, 'p_status': status});

  /// Achats remis contre le code à 4 chiffres du client.
  /// Lève « handover_code_wrong » si le code est faux (essai compté).
  Future<void> courierDeliver(String id, String code) async {
    final ok = await client.rpc('courier_market_update', params: {
      'p_errand_id': id,
      'p_status': 'DELIVERED',
      'p_code': code,
    });
    if (ok != true) throw StateError('handover_code_wrong');
  }

  // Équipe -----------------------------------------------------------------------
  Future<Map<String, dynamic>> adminOverview() async => _map(await client.rpc('admin_market_overview'));

  Future<void> setAgentFee(num amount) => client.rpc('owner_set_market_agent_fee', params: {'p_amount': amount});
}
