import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/providers/repository_providers.dart';
import '../domain/meal_plan_rules.dart';

final mealPlanRepositoryProvider = Provider<MealPlanRepository?>((ref) {
  final client = ref.watch(supabaseProvider);
  return client == null ? null : MealPlanRepository(client);
});

/// Forfaits mensuels. Les forfaits sont lus directement (règles de lecture de la
/// base) ; abonnements et livraisons passent uniquement par des fonctions contrôlées
/// côté base, qui ne renvoient jamais le téléphone d'un client.
class MealPlanRepository {
  const MealPlanRepository(this.client);

  final SupabaseClient client;

  /// Forfaits actifs d’un restaurant, vus par les clients.
  Future<List<Map<String, dynamic>>> activePlans(String restaurantId) async {
    final rows = await client
        .from('restaurant_meal_plans')
        .select(
          'id,name,description,price_per_month,slots,delivery_offered,delivery_fee',
        )
        .eq('restaurant_id', restaurantId)
        .eq('active', true)
        .order('price_per_month');
    return _maps(rows);
  }

  /// Tous les forfaits d’un restaurant, actifs ou non (espace restaurant).
  Future<List<Map<String, dynamic>>> allPlans(String restaurantId) async {
    final rows = await client
        .from('restaurant_meal_plans')
        .select(
          'id,name,description,price_per_month,slots,delivery_offered,delivery_fee,active',
        )
        .eq('restaurant_id', restaurantId)
        .order('price_per_month');
    return _maps(rows);
  }

  Future<void> savePlan({
    required String restaurantId,
    String? planId,
    required String name,
    String? description,
    required int price,
    required List<String> slots,
    required bool deliveryOffered,
    required int deliveryFee,
    required bool active,
  }) async {
    await client.rpc('seller_save_meal_plan', params: {
      'p_restaurant_id': restaurantId,
      'p_plan_id': planId,
      'p_name': name,
      'p_description': description,
      'p_price': price,
      'p_slots': slots,
      'p_delivery_offered': deliveryOffered,
      'p_delivery_fee': deliveryFee,
      'p_active': active,
    });
  }

  Future<void> subscribe({
    required String planId,
    required String slotTime,
    required String deliveryMode,
    String? address,
    required DateTime startDate,
  }) async {
    await client.rpc('customer_subscribe_meal_plan', params: {
      'p_plan_id': planId,
      'p_slot_time': slotTime,
      'p_delivery_mode': deliveryMode,
      'p_delivery_address': address,
      'p_start_date': mealDateKey(startDate),
    });
  }

  Future<List<Map<String, dynamic>>> myMealSubscriptions() async {
    final data = await client.rpc('customer_my_meal_subscriptions');
    return _maps(data);
  }

  Future<void> cancelSubscription(String subscriptionId) async {
    await client.rpc(
      'cancel_meal_subscription',
      params: {'p_subscription_id': subscriptionId},
    );
  }

  Future<List<Map<String, dynamic>>> sellerSubscriptions(
    String restaurantId,
  ) async {
    final data = await client.rpc(
      'seller_meal_subscriptions',
      params: {'p_restaurant_id': restaurantId},
    );
    return _maps(data);
  }

  Future<void> confirmPayment(String subscriptionId) async {
    await client.rpc(
      'seller_confirm_meal_payment',
      params: {'p_subscription_id': subscriptionId},
    );
  }

  Future<List<Map<String, dynamic>>> dayList(
    String restaurantId,
    DateTime day,
  ) async {
    final data = await client.rpc('seller_meal_day_list', params: {
      'p_restaurant_id': restaurantId,
      'p_day': mealDateKey(day),
    });
    return _maps(data);
  }

  Future<void> markDelivery({
    required String subscriptionId,
    required DateTime day,
    required String status,
  }) async {
    await client.rpc('seller_mark_meal_delivery', params: {
      'p_subscription_id': subscriptionId,
      'p_day': mealDateKey(day),
      'p_status': status,
    });
  }

  List<Map<String, dynamic>> _maps(Object? data) {
    if (data is! List) return const [];
    return data.map((row) => Map<String, dynamic>.from(row as Map)).toList();
  }
}
