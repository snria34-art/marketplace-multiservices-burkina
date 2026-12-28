import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class SellerProductsRepository {
  const SellerProductsRepository(this.client);

  final SupabaseClient client;

  Future<String?> _sellerId() async {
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

  Future<List<Map<String, dynamic>>> shops() async {
    final sellerId = await _sellerId();
    if (sellerId == null) return const [];

    final rows = await client
        .from('shops')
        .select('id,name,status,verification_status')
        .eq('seller_id', sellerId)
        .order('created_at');

    return _maps(rows);
  }

  /// Sous-catégories actives, rangées par famille puis par ordre.
  /// Chaque ligne porte `label` = « Famille › Sous-catégorie ».
  Future<List<Map<String, dynamic>>> categories() async {
    final rows = await client
        .from('categories')
        .select(
            'id,name,slug,sort_order,weight_must_be_exact,category_type_id,category_types(id,name,slug,sort_order)')
        .eq('is_active', true)
        .limit(1000);

    final list = _maps(rows);
    int typeOrder(Map<String, dynamic> row) {
      final t = row['category_types'];
      return t is Map ? (int.tryParse('${t['sort_order']}') ?? 0) : 1 << 30;
    }

    String typeName(Map<String, dynamic> row) {
      final t = row['category_types'];
      return t is Map ? (t['name']?.toString() ?? '') : '';
    }

    list.sort((a, b) {
      final byType = typeOrder(a).compareTo(typeOrder(b));
      if (byType != 0) return byType;
      return (int.tryParse('${a['sort_order']}') ?? 0)
          .compareTo(int.tryParse('${b['sort_order']}') ?? 0);
    });
    for (final row in list) {
      final family = typeName(row);
      final name = row['name']?.toString() ?? 'Catégorie';
      row['label'] = family.isEmpty ? name : '$family › $name';
      row['family'] = family;
      final t = row['category_types'];
      row['family_id'] = row['category_type_id']?.toString() ??
          (t is Map ? t['id']?.toString() : null);
      row['needs_weight'] =
          !(t is Map && t['slug']?.toString() == 'produits-numeriques');
    }
    return list;
  }

  /// Familles de produits actives (Cosmétique, Mode femme…), dans l'ordre.
  Future<List<Map<String, dynamic>>> families() async {
    final rows = await client
        .from('category_types')
        .select('id,name,slug,sort_order')
        .eq('is_active', true)
        .order('sort_order', ascending: true)
        .limit(200);
    return _maps(rows);
  }

  /// Familles qui peuvent se mélanger : famille -> familles permises avec elle.
  Future<Map<String, Set<String>>> familyMixes() async {
    final rows = await client
        .from('category_type_mixes')
        .select('type_id,other_type_id')
        .limit(1000);
    final out = <String, Set<String>>{};
    for (final r in _maps(rows)) {
      out
          .putIfAbsent(r['type_id'].toString(), () => <String>{})
          .add(r['other_type_id'].toString());
    }
    return out;
  }

  /// Famille principale d'une boutique (null si pas encore choisie).
  Future<String?> shopFamilyId(String shopId) async {
    final row = await client
        .from('shops')
        .select('product_family_id')
        .eq('id', shopId)
        .maybeSingle();
    final id = row?['product_family_id'];
    return id?.toString();
  }

  /// Enregistre la famille de la boutique et les catégories cochées.
  /// Enregistre la famille et ses catégories. Renvoie le nombre de catégories
  /// gardées (une ancienne catégorie vide hors famille est retirée par le serveur).
  Future<int> setShopFamily(
      String shopId, String familyId, Set<String> categoryIds) async {
    final kept = await client.rpc('seller_set_shop_family', params: {
      'p_shop_id': shopId,
      'p_family_id': familyId,
      'p_category_ids': categoryIds.toList(),
    });
    return int.tryParse('$kept') ?? categoryIds.length;
  }

  /// Catégories où la boutique peut publier un nouvel article : celles
  /// qu'elle a cochées ET qui sont dans sa famille (ou une famille proche).
  /// Les anciennes catégories hors famille restent cachées.
  Future<Set<String>> usableCategoryIds(
      String shopId, List<Map<String, dynamic>> categories) async {
    final ids = await shopCategoryIds(shopId);
    final familyId = await shopFamilyId(shopId);
    if (familyId == null) return ids;
    final mixes = await familyMixes();
    final allowed = {familyId, ...?mixes[familyId]};
    return {
      for (final c in categories)
        if (ids.contains(c['id'].toString()) &&
            allowed.contains(c['family_id']?.toString()))
          c['id'].toString(),
    };
  }

  /// Catégories choisies par une boutique (identifiants).
  Future<Set<String>> shopCategoryIds(String shopId) async {
    final rows = await client
        .from('shop_categories')
        .select('category_id')
        .eq('shop_id', shopId)
        .limit(1000);
    return {for (final r in _maps(rows)) r['category_id'].toString()};
  }

  /// Enregistre les catégories d'une boutique (au moins une).
  Future<void> setShopCategories(String shopId, Set<String> categoryIds) async {
    await client.rpc('seller_set_shop_categories', params: {
      'p_shop_id': shopId,
      'p_category_ids': categoryIds.toList(),
    });
  }

  /// Corrige le poids d'un article, en grammes.
  Future<void> setProductWeight(String productId, int weightGrams) async {
    await client.rpc('seller_set_product_weight', params: {
      'p_product_id': productId,
      'p_weight_grams': weightGrams,
    });
  }

  /// Offre d'achat groupé d'un produit. `groupPrice == null` la désactive.
  /// Demande un code personnel récent (comme tout changement de prix).
  Future<void> setGroupOffer({
    required String productId,
    required num? groupPrice,
    int groupTarget = 2,
  }) async {
    await client.rpc('set_product_group_offer', params: {
      'p_product_id': productId,
      'p_group_price': groupPrice,
      'p_group_target': groupTarget,
      'p_duration_hours': 24,
    });
  }

  Future<List<Map<String, dynamic>>> products() async {
    final sellerId = await _sellerId();
    if (sellerId == null) return const [];

    final shopsRows = await client
        .from('shops')
        .select('id')
        .eq('seller_id', sellerId);

    final shopIds = (shopsRows as List)
        .map((row) => (row as Map)['id']?.toString())
        .whereType<String>()
        .toList();

    if (shopIds.isEmpty) return const [];

    final rows = await client
        .from('products')
        .select(
          'id,shop_id,category_id,name,slug,description,price,weight_grams,group_price,group_target,group_duration_hours,low_stock_threshold,status,is_expirable,expiry_date,created_at,shops(name),inventory(quantity,reserved_quantity,updated_at),product_images(storage_path,sort_order,image_role)',
        )
        .inFilter('shop_id', shopIds)
        .order('created_at', ascending: false)
        .limit(500);

    return _maps(rows);
  }

  Future<String> createProduct({
    required String shopId,
    required String name,
    required num price,
    String? categoryId,
    String? description,
    int initialStock = 0,
    bool isExpirable = false,
    DateTime? expiryDate,
    int? weightGrams,
  }) async {
    final raw = await client.rpc(
      'create_seller_product',
      params: {
        'p_shop_id': shopId,
        'p_name': name,
        'p_price': price,
        'p_category_id': categoryId,
        'p_description': description,
        'p_initial_stock': initialStock,
        'p_is_expirable': isExpirable,
        'p_expiry_date':
            expiryDate?.toIso8601String().split('T').first,
        'p_weight_grams': weightGrams,
      },
    );

    return raw.toString();
  }

  Future<void> uploadProductImage({
    required String productId,
    required XFile file,
    required String imageRole,
    String? caption,
  }) async {
    final user = client.auth.currentUser;
    if (user == null) throw StateError('Authentification requise.');
    const maxBytes = 5 * 1024 * 1024;
    final fileSize = await file.length();
    if (fileSize <= 0 || fileSize > maxBytes) {
      throw StateError('Chaque image doit faire au maximum 5 Mo.');
    }
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty || bytes.length > maxBytes) {
      throw StateError('Chaque image doit faire au maximum 5 Mo.');
    }
    const allowedImageTypes = {
      'image/jpeg': 'jpg',
      'image/png': 'png',
      'image/webp': 'webp',
    };
    final reportedMime = (file.mimeType ?? '').toLowerCase().trim();
    final reportedExtension = file.name.contains('.')
        ? file.name.split('.').last.toLowerCase()
        : '';
    final mime = reportedMime.isNotEmpty
        ? reportedMime
        : switch (reportedExtension) {
            'jpg' || 'jpeg' => 'image/jpeg',
            'png' => 'image/png',
            'webp' => 'image/webp',
            _ => '',
          };
    final extension = allowedImageTypes[mime];
    if (extension == null) {
      throw StateError(
        'Format non pris en charge. Utilisez une image JPEG, PNG ou WebP.',
      );
    }

    final path =
        'products/$productId/${DateTime.now().microsecondsSinceEpoch}.$extension';
    await client.storage.from('product-media').uploadBinary(
      path,
      bytes,
      fileOptions: FileOptions(contentType: mime, upsert: false),
    );

    try {
      await client.rpc('add_seller_product_image', params: {
        'p_product_id': productId,
        'p_storage_path': path,
        'p_image_role': imageRole,
        'p_alt_text': imageRole == 'DETAIL'
            ? ((caption ?? '').trim().isEmpty ? null : caption!.trim())
            : imageRole == 'PACKAGING'
                ? 'Photo de l’emballage'
                : imageRole == 'LABEL'
                    ? 'Photo de l’étiquette'
                    : 'Photo du produit',
      });
    } catch (_) {
      // Avoid leaving an unreferenced object when metadata registration fails.
      try {
        await client.storage.from('product-media').remove([path]);
      } catch (_) {
        // Storage cleanup is best-effort; the original error remains primary.
      }
      rethrow;
    }
  }

  /// Texte affiché sous une image de description (vide = pas de texte).
  Future<void> setImageCaption(String imageId, String caption) async {
    await client.rpc('seller_set_image_caption',
        params: {'p_image_id': imageId, 'p_caption': caption.trim()});
  }

  /// Monte (-1) ou descend (+1) une image parmi celles du même type.
  Future<void> moveProductImage(String imageId, int direction) async {
    await client.rpc('seller_move_product_image',
        params: {'p_image_id': imageId, 'p_direction': direction});
  }

  /// Retire une image du produit, puis son fichier (au mieux).
  Future<void> deleteProductImage(String imageId) async {
    final path = await client.rpc('seller_delete_product_image',
        params: {'p_image_id': imageId});
    if (path is String && path.isNotEmpty) {
      try {
        await client.storage.from('product-media').remove([path]);
      } catch (_) {
        // La ligne est déjà retirée ; le fichier orphelin reste privé.
      }
    }
  }

  /// Variantes, photos, minimum et paliers d'un produit du vendeur.
  Future<Map<String, dynamic>> variants(String productId) async {
    final data = await client.rpc('seller_product_variants',
        params: {'p_product_id': productId});
    return data is Map ? Map<String, dynamic>.from(data) : <String, dynamic>{};
  }

  /// Crée (variantId null) ou modifie une variante.
  Future<String?> saveVariant({
    required String productId,
    String? variantId,
    required String name,
    num? price,
    String? imageId,
    int sortOrder = 0,
    bool active = true,
    int initialStock = 0,
  }) async {
    final id = await client.rpc('seller_save_variant', params: {
      'p_product_id': productId,
      'p_variant_id': variantId,
      'p_name': name,
      'p_price': price,
      'p_image_id': imageId,
      'p_sort_order': sortOrder,
      'p_active': active,
      'p_initial_stock': initialStock,
    });
    return id?.toString();
  }

  /// Minimum de commande et paliers [{min_qty, discount_percent}].
  Future<void> setSalesRules({
    required String productId,
    required int minOrderQty,
    required List<Map<String, num>> tiers,
  }) async {
    await client.rpc('seller_set_sales_rules', params: {
      'p_product_id': productId,
      'p_min_order_qty': minOrderQty,
      'p_tiers': tiers,
    });
  }

  /// Modifie le nom, la description et le prix d'un article.
  /// Un changement de prix demande un code personnel récent. Renvoie le
  /// statut de l'article après la modification (PENDING_REVIEW si le nom ou
  /// la description d'un article en vente ont changé).
  Future<String?> updateProduct({
    required String productId,
    required String name,
    required String? description,
    required num price,
  }) async {
    final status = await client.rpc('seller_update_product', params: {
      'p_product_id': productId,
      'p_name': name,
      'p_description': description,
      'p_price': price,
    });
    return status?.toString();
  }

  /// Retire l'article de la vente (`onSale == false`) ou le remet en vente.
  /// Renvoie le nouveau statut (ACTIVE, INACTIVE ou PENDING_REVIEW).
  Future<String?> setProductOnSale({
    required String productId,
    required bool onSale,
  }) async {
    final status = await client.rpc('seller_set_product_on_sale', params: {
      'p_product_id': productId,
      'p_on_sale': onSale,
    });
    return status?.toString();
  }

  /// Archive l'article (`archived == true`) ou le sort des archives.
  /// Renvoie le nouveau statut : ARCHIVED, ou à la sortie ACTIVE,
  /// PENDING_REVIEW, INACTIVE, DRAFT ou REJECTED.
  Future<String?> archiveProduct({
    required String productId,
    required bool archived,
  }) async {
    final status = await client.rpc('seller_archive_product', params: {
      'p_product_id': productId,
      'p_archived': archived,
    });
    return status?.toString();
  }

  /// Supprime un article jamais commandé, puis ses photos (au mieux).
  /// Refusé avec `product_has_orders` s'il a déjà été commandé.
  Future<void> deleteProduct(String productId) async {
    final raw = await client.rpc('seller_delete_product', params: {
      'p_product_id': productId,
    });
    final paths = raw is List
        ? raw.map((p) => p?.toString() ?? '').where((p) => p.isNotEmpty).toList()
        : const <String>[];
    if (paths.isEmpty) return;
    try {
      await client.storage.from('product-media').remove(paths);
    } catch (_) {
      // L'article est déjà supprimé ; les fichiers orphelins restent privés.
    }
  }

  /// Change la catégorie d'un article (une catégorie de sa boutique), avec le
  /// poids en grammes si la nouvelle catégorie le demande. Renvoie le statut
  /// (PENDING_REVIEW si un article en vente change de catégorie).
  Future<String?> setProductCategory({
    required String productId,
    required String categoryId,
    int? weightGrams,
  }) async {
    final status = await client.rpc('seller_set_product_category', params: {
      'p_product_id': productId,
      'p_category_id': categoryId,
      'p_weight_grams': weightGrams,
    });
    return status?.toString();
  }

  /// Date d'expiration : `isExpirable == false` l'enlève.
  Future<void> setProductExpiry({
    required String productId,
    required bool isExpirable,
    DateTime? expiryDate,
  }) async {
    await client.rpc('seller_set_product_expiry', params: {
      'p_product_id': productId,
      'p_is_expirable': isExpirable,
      'p_expiry_date': isExpirable && expiryDate != null
          ? expiryDate.toIso8601String().split('T').first
          : null,
    });
  }

  Future<void> submitForReview(String productId) async {
    await client.rpc('submit_seller_product_for_review', params: {
      'p_product_id': productId,
    });
  }

  Future<void> analyzeProduct(String productId) async {
    await client.functions.invoke(
      'analyze-product',
      body: {'product_id': productId},
    );
  }

  Future<void> setStock({
    required String productId,
    required int quantity,
  }) async {
    await client.rpc(
      'set_seller_stock',
      params: {
        'p_product_id': productId,
        'p_quantity': quantity,
      },
    );
  }

  Future<List<Map<String, dynamic>>> variantInventory(
    String productId,
  ) async {
    final rows = await client.rpc(
      'get_seller_product_variant_inventory',
      params: {'p_product_id': productId},
    );
    return _maps(rows);
  }

  Future<void> setVariantStock({
    required String variantId,
    required int quantity,
  }) async {
    await client.rpc(
      'set_seller_variant_stock',
      params: {
        'p_variant_id': variantId,
        'p_quantity': quantity,
      },
    );
  }

  List<Map<String, dynamic>> _maps(dynamic rows) {
    if (rows is! List) return const [];

    return rows
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }
}
