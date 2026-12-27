import 'package:supabase_flutter/supabase_flutter.dart';

class SellerRepository {
  const SellerRepository(this.client);

  final SupabaseClient client;

  Future<List<Map<String, dynamic>>> dashboard() async {
    final raw = await client.rpc('get_seller_dashboard');

    if (raw is! List) return const [];

    return raw
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<String?> sellerId() async {
    final user = client.auth.currentUser;
    if (user == null) return null;

    final rows = await client
        .from('sellers')
        .select('id')
        .eq('user_id', user.id)
        .limit(1);

    if ((rows as List).isEmpty) return null;
    return (rows.first as Map)['id']?.toString();
  }

  /// Montant retirable : le solde moins le cash des commandes à la livraison
  /// que la plateforme n'a pas encore reçu du livreur.
  Future<num> payoutAvailable(String sellerId) async {
    final raw = await client.rpc('my_seller_balance');
    if (raw is Map && raw['payout_available'] != null) {
      return num.tryParse(raw['payout_available'].toString()) ?? 0;
    }
    return balance(sellerId);
  }

  Future<num> balance(String sellerId) async {
    const pageSize = 500;
    var lastId = 0;
    num total = 0;

    while (true) {
      final rows = await client
          .from('seller_ledger')
          .select('id,amount')
          .eq('seller_id', sellerId)
          .gt('id', lastId)
          .order('id', ascending: true)
          .limit(pageSize);

      if (rows.isEmpty) break;

      for (final row in rows) {
        final entry = row as Map;
        final id = entry['id'];
        if (id is! num) {
          throw const FormatException('Identifiant de registre financier invalide.');
        }

        final amount = num.tryParse(entry['amount']?.toString() ?? '');
        if (amount == null) {
          throw const FormatException('Montant du registre financier invalide.');
        }

        total += amount;
        lastId = id.toInt();
      }

      if (rows.length < pageSize) break;
    }

    return total;
  }

  Future<String> requestPayout({
    required String sellerId,
    required num amount,
    required String provider,
  }) async {
    final raw = await client.rpc(
      'request_seller_payout_secure',
      params: {
        'p_seller_id': sellerId,
        'p_amount': amount,
        'p_provider': provider,
      },
    );

    return raw.toString();
  }

  Future<List<Map<String, dynamic>>> payouts(String sellerId) async {
    final rows = await client
        .from('seller_payouts')
        // « * » : inclut le motif d'échec (failure_reason) et la référence,
        // sans casser l'écran si une colonne manque encore.
        .select('*')
        .eq('seller_id', sellerId)
        .order('requested_at', ascending: false)
        .limit(50);

    return (rows as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }
}
