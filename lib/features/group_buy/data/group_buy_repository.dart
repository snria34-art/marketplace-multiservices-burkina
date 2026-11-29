import 'package:supabase_flutter/supabase_flutter.dart';

class GroupBuyRepository {
  const GroupBuyRepository(this.client);

  final SupabaseClient client;

  Future<List<Map<String, dynamic>>> active({String? productId}) async {
    final rows = await client.rpc(
      'get_open_group_buys',
      params: {'p_product_id': productId},
    );
    return _maps(rows);
  }

  Future<String> createCampaign({
    required String productId,
    required num groupPrice,
  }) async {
    final raw = await client.rpc(
      'create_group_buy_campaign',
      params: {
        'p_product_id': productId,
        'p_group_price': groupPrice,
      },
    );
    return raw.toString();
  }

  Future<String> prepareOrder({
    required String orderId,
    required String groupBuyId,
  }) async {
    final raw = await client.rpc(
      'prepare_group_buy_order',
      params: {
        'p_order_id': orderId,
        'p_group_buy_id': groupBuyId,
      },
    );
    return raw.toString();
  }

  Future<Map<String, dynamic>?> myOrderStatus(String orderId) async {
    final raw = await client.rpc(
      'get_my_group_buy_order_status',
      params: {'p_order_id': orderId},
    );
    if (raw is List && raw.isNotEmpty && raw.first is Map) {
      return Map<String, dynamic>.from(raw.first as Map);
    }
    return null;
  }

  List<Map<String, dynamic>> _maps(dynamic rows) {
    if (rows is! List) return const [];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }
}
