import 'package:supabase_flutter/supabase_flutter.dart';

class GroupBuyRepository {
  const GroupBuyRepository(this.client);

  final SupabaseClient client;

  /// Achats groupés ouverts, filtrés sur [productId] si il est fourni.
  Future<List<Map<String, dynamic>>> active({String? productId}) async {
    final now = DateTime.now().toUtc().toIso8601String();

    var query = client
        .from('group_buys')
        .select(
          'id,product_id,seller_id,title,target_quantity,current_quantity,'
          'group_price,starts_at,ends_at,status',
        )
        .eq('status', 'OPEN')
        .lte('starts_at', now)
        .gt('ends_at', now);
    if (productId != null) {
      query = query.eq('product_id', productId);
    }

    final rows = await query
        .order('ends_at', ascending: true)
        .limit(100);

    return (rows as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  /// Mes participations (payées, en attente de paiement, remboursées…).
  Future<List<Map<String, dynamic>>> mine() async {
    if (client.auth.currentUser == null) return const [];
    final rows = await client.rpc('my_group_buys');
    if (rows is! List) return const [];
    return rows
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }
}
