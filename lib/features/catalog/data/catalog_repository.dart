import 'package:supabase_flutter/supabase_flutter.dart';

import 'demo_catalog.dart';

class _CachedSignedUrl {
  const _CachedSignedUrl(this.value, this.expiresAt);

  final Future<String?> value;
  final DateTime expiresAt;
}

class CatalogRepository {
  CatalogRepository(this.client);

  final SupabaseClient client;
  final Map<String, _CachedSignedUrl> _imageUrlCache = {};

  Future<List<Map<String, dynamic>>> categoryTypes() async {
    final rows = await client
        .from('category_types')
        .select('id,name,slug,is_active,sort_order')
        .eq('is_active', true)
        .order('sort_order')
        .limit(50);

    final liveTypes = _maps(rows);
    return liveTypes.isEmpty ? DemoCatalog.categoryTypes : liveTypes;
  }

  Future<List<Map<String, dynamic>>> categories() async {
    final rows = await client
        .from('categories')
        .select(
          'id,category_type_id,parent_id,name,slug,icon_url,image_url,is_active,sort_order',
        )
        .eq('is_active', true)
        .order('sort_order')
        .limit(200);

    final liveCategories = _maps(rows);
    return liveCategories.isEmpty ? DemoCatalog.categories : liveCategories;
  }

  Future<List<Map<String, dynamic>>> products({
    String? categoryId,
    String? searchQuery,
    int offset = 0,
    int limit = 24,
  }) async {
    if (offset < 0 || limit <= 0 || limit > 100) {
      throw ArgumentError('Pagination invalide.');
    }

    final end = offset + limit - 1;
    final normalizedSearch = searchQuery?.trim();

    // Demo category IDs are synthetic strings, not Supabase UUIDs.
    // Resolve them locally, and only when the real active catalogue is empty.
    if (categoryId != null && categoryId.startsWith('demo-category-')) {
      final activeCatalogProbe = await client
          .from('products')
          .select('id')
          .eq('status', 'ACTIVE')
          .limit(1);
      if ((activeCatalogProbe as List).isNotEmpty) return const [];

      return DemoCatalog.filter(
        categorySlug: categoryId.substring('demo-category-'.length),
        searchQuery: normalizedSearch,
        offset: offset,
        limit: limit,
      );
    }

    var query = client
        .from('products')
        .select(
          'id,shop_id,category_id,name,slug,description,price,compare_at_price,'
          'status,is_expirable,expiry_date,created_at,'
          'shops(name,status),product_images(storage_path,sort_order,alt_text)',
        )
        .eq('status', 'ACTIVE');

    if (categoryId != null && categoryId.isNotEmpty) {
      query = query.eq('category_id', categoryId);
    }
    if (normalizedSearch != null && normalizedSearch.isNotEmpty) {
      query = query.ilike('name', '%$normalizedSearch%');
    }

    final rows = await query
        .order('created_at', ascending: false)
        .range(offset, end);

    final liveProducts = _maps(rows);
    if (liveProducts.isNotEmpty) return liveProducts;

    // Keep demo listings out of a catalogue that already contains real offers.
    // The probe is intentionally unfiltered so a category/search miss never
    // causes fictional products to be mixed with real merchant inventory.
    final activeCatalogProbe = await client
        .from('products')
        .select('id')
        .eq('status', 'ACTIVE')
        .limit(1);
    if ((activeCatalogProbe as List).isNotEmpty) return const [];

    String? categorySlug;
    if (categoryId != null && categoryId.isNotEmpty) {
      {
        final category = await client
            .from('categories')
            .select('slug')
            .eq('id', categoryId)
            .maybeSingle();
        categorySlug = category?['slug']?.toString();
        if (categorySlug == null) return const [];
      }
    }

    return DemoCatalog.filter(
      categorySlug: categorySlug,
      searchQuery: normalizedSearch,
      offset: offset,
      limit: limit,
    );
  }

  Future<String?> productImageUrl(String storagePath) async {
    final path = storagePath.trim();
    if (path.isEmpty) return null;
    if (path.startsWith('http://') || path.startsWith('https://')) {
      return path;
    }

    final now = DateTime.now();
    final cached = _imageUrlCache[path];
    if (cached != null &&
        cached.expiresAt.isAfter(now.add(const Duration(minutes: 5)))) {
      return cached.value;
    }

    // The signed URL lasts 60 minutes. Stop reusing it after 55 minutes so
    // images are refreshed before the URL expires in a long-lived app session.
    final pending = _createSignedImageUrl(path);
    final entry = _CachedSignedUrl(
      pending,
      now.add(const Duration(minutes: 55)),
    );
    _imageUrlCache[path] = entry;

    try {
      final url = await pending;
      if (url == null && identical(_imageUrlCache[path], entry)) {
        _imageUrlCache.remove(path);
      }
      return url;
    } catch (_) {
      if (identical(_imageUrlCache[path], entry)) {
        _imageUrlCache.remove(path);
      }
      rethrow;
    }
  }

  Future<String?> _createSignedImageUrl(String path) async {
    try {
      return await client.storage
          .from('product-media')
          .createSignedUrl(path, 60 * 60);
    } on StorageException {
      return null;
    }
  }

  List<Map<String, dynamic>> _maps(dynamic rows) {
    return (rows as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }
}
