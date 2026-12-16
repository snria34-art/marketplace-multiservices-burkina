import 'package:supabase_flutter/supabase_flutter.dart';

class RestaurantRepository {
  const RestaurantRepository(this.client);

  final SupabaseClient client;

  static const _profileSelect = '''
    id,shop_id,cuisine_types,preparation_time_min,delivery_available,
    accepting_orders,pickup_available,minimum_order_amount,opening_hours,
    restaurant_menus(
      id,name,description,active,sort_order,
      restaurant_menu_items(
        id,product_id,name,description,price,active,sort_order,
        products(id,name,price,product_variants(id,name,price,attributes))
      )
    )
  ''';

  Future<List<Map<String, dynamic>>> restaurants() async {
    final rows = await client
        .from('restaurant_profiles')
        .select(
          'id,shop_id,cuisine_types,preparation_time_min,delivery_available,shops(name,address,status),restaurant_menus(id,name,description,restaurant_menu_items(id,product_id,name,description,price,active,sort_order))',
        )
        .order('created_at', ascending: false)
        .limit(100);

    return (rows as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  // ---------------------------------------------------------- Espace restaurant
  Future<Map<String, dynamic>> overview() async {
    final data = await client.rpc('seller_restaurant_overview');
    return data is Map ? Map<String, dynamic>.from(data) : const {};
  }

  Future<void> saveRestaurant({
    required String shopId,
    required int preparationMinutes,
    bool deliveryAvailable = true,
  }) async {
    await client.rpc('seller_save_restaurant', params: {
      'p_shop_id': shopId,
      'p_preparation_time_min': preparationMinutes,
      'p_delivery_available': deliveryAvailable,
    });
  }

  Future<void> saveMenu({required String name, String? description, String? menuId}) async {
    await client.rpc('seller_save_menu', params: {
      'p_name': name,
      'p_description': description,
      'p_menu_id': menuId,
    });
  }

  Future<void> addDish({required String menuId, required String productId}) async {
    await client.rpc('seller_save_menu_item', params: {
      'p_menu_id': menuId,
      'p_product_id': productId,
    });
  }

  /// Groupe d'ingrédients à choix unique (ex. Viande : Sans / Avec / Beaucoup).
  Future<void> addIngredientGroup({
    required String menuItemId,
    required String name,
    required List<(String, num)> options,
  }) async {
    await client.rpc('save_restaurant_item_option_group', params: {
      'p_menu_item_id': menuItemId,
      'p_name': name,
      'p_selection_type': 'SINGLE',
      'p_min_selections': 1,
      'p_max_selections': 1,
      'p_options': [
        for (final (label, price) in options) {'name': label, 'price_delta': price},
      ],
      'p_group_id': null,
    });
  }

  Future<void> removeIngredientGroup(String groupId) async {
    await client.rpc('seller_disable_option_group', params: {'p_group_id': groupId});
  }
}
