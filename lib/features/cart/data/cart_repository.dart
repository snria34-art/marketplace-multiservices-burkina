import 'package:supabase_flutter/supabase_flutter.dart';

class CartRepository {
  const CartRepository(this.client);

  final SupabaseClient client;

  Future<String> addToCart({
    required String productId,
    int quantity = 1,
    String? variantId,
  }) async {
    final result = await client.rpc(
      'add_to_cart',
      params: {
        'p_product_id': productId,
        'p_quantity': quantity,
        'p_variant_id': variantId,
      },
    );

    return result.toString();
  }

  Future<Map<String, dynamic>?> activeCart() async {
    final user = client.auth.currentUser;
    if (user == null) return null;

    final carts = await client
        .from('carts')
        .select('id,status,updated_at')
        .eq('customer_id', user.id)
        .eq('status', 'ACTIVE')
        .limit(1);

    if ((carts as List).isEmpty) return null;

    final cart = Map<String, dynamic>.from(carts.first as Map);
    final cartId = cart['id'].toString();

    final items = await client
        .from('cart_items')
        .select(
          'id,product_id,variant_id,quantity,unit_price,created_at,products(name,price,compare_at_price,weight_grams,shop_id,shops(id,name),product_images(storage_path,sort_order,image_role),categories(slug,weight_must_be_exact)),product_variants(name,price)',
        )
        .eq('cart_id', cartId)
        .order('created_at');

    final rows = (items as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();

    // Restauration : choix du client, supplément par unité et note cuisine.
    Map<String, dynamic> details = const {};
    try {
      final d = await client.rpc('cart_restaurant_details', params: {'p_cart_id': cartId});
      if (d is Map) details = Map<String, dynamic>.from(d);
    } catch (_) {}
    for (final row in rows) {
      final d = details[row['id'].toString()];
      if (d is Map) row['restaurant'] = Map<String, dynamic>.from(d);
    }
    cart['items'] = rows;

    return cart;
  }

  Future<void> setQuantity({
    required String cartItemId,
    required int quantity,
  }) async {
    if (quantity < 0 || quantity > 1000) {
      throw ArgumentError('Quantité invalide.');
    }

    await client.rpc(
      'set_cart_item_quantity',
      params: {
        'p_cart_item_id': cartItemId,
        'p_quantity': quantity,
      },
    );
  }

  Future<void> setNote(String cartItemId, String note) async {
    await client.rpc('set_cart_item_note', params: {
      'p_cart_item_id': cartItemId,
      'p_note': note.trim(),
    });
  }

  Future<void> remove(String cartItemId) async {
    // Use the ownership-checked RPC so cart timestamps and server-side
    // validation stay consistent with quantity changes.
    await setQuantity(cartItemId: cartItemId, quantity: 0);
  }
}
