import 'package:supabase_flutter/supabase_flutter.dart';

import 'price_filter.dart';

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
        .select('id,name,slug,is_active,sort_order,image_url')
        .eq('is_active', true)
        .order('sort_order', ascending: true)
        .limit(50);

    return _maps(rows);
  }

  Future<List<Map<String, dynamic>>> categories() async {
    final rows = await client
        .from('categories')
        .select(
          'id,category_type_id,parent_id,name,slug,icon_url,image_url,is_active,sort_order',
        )
        .eq('is_active', true)
        .order('category_type_id', ascending: true)
        .order('sort_order', ascending: true)
        .limit(1000);

    return _maps(rows);
  }

  Future<List<Map<String, dynamic>>> products({
    String? categoryId,
    Iterable<String>? categoryIds,
    String? search,
    int? expiringWithinDays,
    PriceFilter filter = const PriceFilter(),
    int offset = 0,
    int limit = 24,
  }) async {
    if (offset < 0 || limit <= 0 || limit > 100) {
      throw ArgumentError('Pagination invalide.');
    }

    final end = offset + limit - 1;
    const columns =
        'id,shop_id,category_id,name,slug,description,price,compare_at_price,'
        'group_price,group_target,status,is_expirable,expiry_date,created_at,'
        'shops(name,status),product_images(storage_path,sort_order,alt_text,image_role),'
        'product_sales_stats(sold_total,sold_7d,reviews_count,rating_avg)';

    List<String>? scopeIds;
    if (categoryId != null && categoryId.isNotEmpty) {
      scopeIds = [categoryId];
    } else if (categoryIds != null) {
      scopeIds = categoryIds.where((id) => id.isNotEmpty).toList();
      // Onglet sans catégorie : aucun produit plutôt que tout le catalogue.
      if (scopeIds.isEmpty) return const [];
    }

    final term = search?.trim() ?? '';
    if (term.isNotEmpty) {
      if (term.length > 80) throw ArgumentError('Recherche trop longue.');
      // Recherche intelligente côté base : sans accents, mots dans n'importe
      // quel ordre, nom + description + boutique, résultats les plus
      // pertinents d'abord.
      final rows = await client
          .rpc(
            'search_products',
            params: {
              'p_query': term,
              'p_category_ids': scopeIds,
              'p_limit': limit,
              'p_offset': offset,
              'p_sort': filter.sort.apiName,
              'p_min': filter.min,
              'p_max': filter.max,
            },
          )
          .select(columns);
      return _maps(rows);
    }

    final query = client.from('products').select(columns).eq('status', 'ACTIVE');
    if (expiringWithinDays != null) {
      final today = DateTime.now();
      String day(DateTime d) => d.toIso8601String().substring(0, 10);
      final rows = await query
          .eq('is_expirable', true)
          .gte('expiry_date', day(today))
          .lte('expiry_date', day(today.add(Duration(days: expiringWithinDays))))
          .order('expiry_date', ascending: true)
          .range(offset, end);
      return _maps(rows);
    }
    // Liste sans recherche : tri choisi, budget, ou mélange automatique de
    // prix (côté base) tant que le client n'a rien choisi.
    final rows = await client
        .rpc('browse_products', params: {
          'p_category_ids': scopeIds,
          'p_sort': filter.sort.apiName,
          'p_min': filter.min,
          'p_max': filter.max,
          'p_limit': limit,
          'p_offset': offset,
        })
        .select(columns);
    return _maps(rows);
  }

  /// Fiche produit : produit actif, sa boutique et toutes ses images.
  Future<Map<String, dynamic>?> product(String productId) async {
    final row = await client
        .from('products')
        .select(
          'id,shop_id,category_id,name,slug,description,price,compare_at_price,'
          'group_price,group_target,status,is_expirable,expiry_date,weight_grams,created_at,'
          'shops(id,name,status,logo_url,handling_hours,vacation_until,vacation_message),product_images(storage_path,sort_order,alt_text,image_role),'
          'categories(slug,name,weight_must_be_exact)',
        )
        .eq('id', productId)
        .eq('status', 'ACTIVE')
        .maybeSingle();
    return row == null ? null : Map<String, dynamic>.from(row);
  }

  /// Achats groupés ouverts sur ce produit, du plus urgent au moins urgent.
  Future<List<Map<String, dynamic>>> openGroupBuys(String productId) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final rows = await client
        .from('group_buys')
        .select(
          'id,product_id,title,target_quantity,current_quantity,group_price,'
          'starts_at,ends_at,status',
        )
        .eq('product_id', productId)
        .eq('status', 'OPEN')
        .lte('starts_at', now)
        .gt('ends_at', now)
        .order('ends_at', ascending: true)
        .limit(5);
    return _maps(rows);
  }

  /// Options d'achat : variantes (conditionnements), minimum de commande,
  /// paliers de prix dégressifs.
  Future<Map<String, dynamic>> buyOptions(String productId) async {
    final data = await client.rpc(
      'product_buy_options',
      params: {'p_product_id': productId},
    );
    return data is Map ? Map<String, dynamic>.from(data) : <String, dynamic>{};
  }

  /// Vendeur : variantes, photos du produit, minimum et paliers.
  Future<Map<String, dynamic>> sellerVariants(String productId) async {
    final data = await client.rpc(
      'seller_product_variants',
      params: {'p_product_id': productId},
    );
    return data is Map ? Map<String, dynamic>.from(data) : <String, dynamic>{};
  }

  /// Résumé achat groupé : personnes en train de grouper, places restantes,
  /// achats groupés réussis de la boutique.
  Future<Map<String, dynamic>> groupSummary(String productId) async {
    final data = await client.rpc(
      'product_group_summary',
      params: {'p_product_id': productId},
    );
    return data is Map ? Map<String, dynamic>.from(data) : <String, dynamic>{};
  }

  /// Coupons utilisables sur ce produit (boutique et plateforme).
  Future<List<Map<String, dynamic>>> productCoupons(String productId) async {
    final data = await client.rpc(
      'product_coupons',
      params: {'p_product_id': productId},
    );
    return [
      for (final c in (data is List ? data : const []))
        if (c is Map) Map<String, dynamic>.from(c),
    ];
  }

  /// Achats groupés en cours avec un aperçu des participants
  /// (photo + prénom raccourci, jamais le nom complet).
  Future<List<Map<String, dynamic>>> groupBuyPreviews(String productId) async {
    final rows = await client.rpc(
      'group_buy_public_previews',
      params: {'p_product_id': productId},
    );
    final result = <Map<String, dynamic>>[];
    for (final raw in (rows is List ? rows : const [])) {
      final row = Map<String, dynamic>.from(raw as Map);
      final people = <Map<String, dynamic>>[];
      for (final rawPerson in (row['participants'] is List
          ? row['participants'] as List
          : const [])) {
        final person = Map<String, dynamic>.from(rawPerson as Map);
        final avatar = person['avatar_url']?.toString() ?? '';
        person['avatar_url'] = avatar.isEmpty
            ? null
            : avatar.startsWith('http')
                ? avatar
                : client.storage.from('avatars').getPublicUrl(avatar);
        people.add(person);
      }
      row['participants'] = people;
      result.add(row);
    }
    return result;
  }

  /// Derniers avis publiés du produit.
  Future<List<Map<String, dynamic>>> productReviews(
    String productId, {
    int limit = 3,
  }) async {
    final rows = await client
        .from('reviews')
        .select('id,rating,body,created_at')
        .eq('product_id', productId)
        .eq('status', 'PUBLISHED')
        .order('created_at', ascending: false)
        .limit(limit);
    return _maps(rows);
  }

  /// Derniers avis publiés avec le prénom masqué de l'auteur (« A***a ») et
  /// ses étiquettes. Repli sur [productReviews] si la fonction n'existe pas.
  Future<List<Map<String, dynamic>>> publicProductReviews(
    String productId, {
    int limit = 2,
  }) async {
    try {
      final rows = await client.rpc(
        'product_reviews_public',
        params: {'p_product_id': productId, 'p_limit': limit},
      );
      return _maps(rows);
    } on PostgrestException {
      return productReviews(productId, limit: limit);
    }
  }

  /// Avis d'une boutique : nombre, note moyenne, étiquettes et articles vendus.
  Future<Map<String, dynamic>> shopReviewSummary(String shopId) async {
    final data = await client.rpc(
      'shop_review_summary',
      params: {'p_shop_id': shopId},
    );
    return data is Map ? Map<String, dynamic>.from(data) : const {};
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

  // ------------------------------------------------------------------
  // Découverte : vus récemment, recommandations, recherches, Q&R
  // ------------------------------------------------------------------

  static const _cardColumns =
      'id,shop_id,category_id,name,slug,description,price,compare_at_price,'
      'group_price,group_target,status,is_expirable,expiry_date,created_at,'
      'shops(name,status),product_images(storage_path,sort_order,alt_text,image_role),'
      'product_sales_stats(sold_total,sold_7d,reviews_count,rating_avg)';

  bool get _signedIn => client.auth.currentUser != null;

  /// Note la consultation d'une fiche (sans effet si personne n'est connecté).
  Future<void> recordView(String productId) async {
    if (!_signedIn) return;
    try {
      await client.rpc('record_product_view', params: {'p_product_id': productId});
    } catch (_) {
      // L'historique ne doit jamais gêner l'ouverture de la fiche.
    }
  }

  Future<List<Map<String, dynamic>>> recentProducts({int limit = 40}) async {
    if (!_signedIn) return const [];
    final rows = await client
        .rpc('my_recent_products', params: {'p_limit': limit})
        .select(_cardColumns);
    return _maps(rows);
  }

  Future<void> clearRecentProducts() async {
    await client.rpc('clear_my_recent_products');
  }

  /// « Pour vous » (sans produit) ou « Produits similaires » (avec produit).
  Future<List<Map<String, dynamic>>> recommended({
    String? productId,
    int offset = 0,
    int limit = 20,
  }) async {
    final rows = await client
        .rpc('recommended_products', params: {
          'p_product_id': productId,
          'p_limit': limit,
          'p_offset': offset,
        })
        .select(_cardColumns);
    return _maps(rows);
  }

  /// « Top ventes » : classement (catégories optionnelles).
  /// Produits en vente flash (prix réduit pendant quelques heures).
  Future<List<Map<String, dynamic>>> flashSale({int limit = 12}) async {
    final rows = await client
        .rpc('flash_sale_products', params: {'p_limit': limit})
        .select(_cardColumns);
    return _maps(rows);
  }

  /// Plats du jour des restaurants ouverts (portions encore disponibles).
  Future<List<Map<String, dynamic>>> dishesOfDay({int limit = 12}) async {
    final rows = await client
        .rpc('dishes_of_day', params: {'p_limit': limit})
        .select(_cardColumns);
    return _maps(rows);
  }

  /// Produits sponsorisés (publicité vendeur validée par l'admin).
  Future<List<Map<String, dynamic>>> sponsored({int limit = 6}) async {
    final rows = await client
        .rpc('sponsored_products', params: {'p_limit': limit})
        .select(_cardColumns);
    return _maps(rows);
  }

  /// Compte les affichages ('impression') ou les clics ('click').
  Future<void> recordAdEvents(List<String> productIds, String kind) async {
    // Seuls les visiteurs connectés comptent (anti-fraude côté base).
    if (productIds.isEmpty || !_signedIn) return;
    try {
      await client.rpc('record_ad_events', params: {
        'p_product_ids': productIds.take(20).toList(),
        'p_kind': kind,
      });
    } catch (_) {}
  }

  Future<List<Map<String, dynamic>>> topProducts({
    List<String>? categoryIds,
    int limit = 50,
  }) async {
    final rows = await client
        .rpc('top_products', params: {
          'p_category_ids': categoryIds,
          'p_limit': limit,
        })
        .select(_cardColumns);
    return _maps(rows);
  }

  /// « Top ventes » : produits en ligne déjà vendus, du mieux classé au moins
  /// bien. Le filtre passe avant la limite, pour ne perdre aucun vrai vendeur.
  Future<List<Map<String, dynamic>>> bestSellers({int limit = 50}) async {
    final rows = await client
        .from('product_sales_stats')
        .select('rank_score,products!inner($_cardColumns)')
        .gt('sold_total', 0)
        .eq('products.status', 'ACTIVE')
        .order('rank_score', ascending: false)
        .limit(limit);
    return [
      for (final r in (rows as List).whereType<Map>())
        if (r['products'] is Map) Map<String, dynamic>.from(r['products'] as Map),
    ];
  }

  /// Classement des baisses de prix : produits dont le prix barré dépasse le
  /// prix actuel, de la plus grosse baisse à la plus petite.
  Future<List<Map<String, dynamic>>> priceDrops({int limit = 20}) async {
    // Toutes les lignes candidates sont lues (par pages) avant le classement,
    // pour ne pas rater les plus grosses baisses.
    final rows = await _allPages(
      (from, to) => client
          .from('products')
          .select(_cardColumns)
          .eq('status', 'ACTIVE')
          .not('compare_at_price', 'is', null)
          .order('id')
          .range(from, to),
    );
    return rankPriceDrops(rows).take(limit).toList();
  }

  /// Lit une requête page par page (1 000 lignes) jusqu'à [max] lignes.
  Future<List<Map<String, dynamic>>> _allPages(
    Future<dynamic> Function(int from, int to) page, {
    int size = 1000,
    int max = 10000,
  }) async {
    final out = <Map<String, dynamic>>[];
    for (var from = 0; from < max; from += size) {
      final rows = _maps(await page(from, from + size - 1));
      out.addAll(rows);
      if (rows.length < size) break;
    }
    return out;
  }

  /// Boutiques à découvrir, chacune avec ses meilleurs produits (onglet Suivis).
  /// [exclude] : boutiques déjà suivies.
  Future<List<ShopShowcase>> discoverShops({
    Set<String> exclude = const {},
    int shops = 8,
    int perShop = 6,
  }) async {
    final shopRows = await client
        .from('shops')
        .select('id,name,description,logo_url,created_at')
        .eq('status', 'ACTIVE')
        .eq('verification_status', 'VERIFIED')
        .order('created_at')
        .limit(40);
    final list = [
      for (final r in _maps(shopRows))
        if (!exclude.contains(r['id']?.toString())) r,
    ];
    if (list.isEmpty) return const [];
    // Tous les produits actifs de ces boutiques, lus par pages, avant le tri
    // par ventes : aucune boutique ni meilleure vente n'est coupée.
    final ids = [for (final s in list) s['id'].toString()];
    final products = await _allPages(
      (from, to) => client
          .from('products')
          .select(_cardColumns)
          .eq('status', 'ACTIVE')
          .inFilter('shop_id', ids)
          .order('id')
          .range(from, to),
    );
    return buildShopShowcases(list, products, perShop: perShop)
        .take(shops)
        .toList();
  }

  /// Ventes, avis, clients fidèles et rang dans la catégorie.
  Future<Map<String, dynamic>> socialProof(String productId) async {
    final data = await client.rpc(
      'product_social_proof',
      params: {'p_product_id': productId},
    );
    return data is Map ? Map<String, dynamic>.from(data) : const {};
  }

  Future<void> logSearch(String query) async {
    if (!_signedIn || query.trim().length < 2) return;
    try {
      await client.rpc('log_search', params: {'p_query': query});
    } catch (_) {}
  }

  Future<List<String>> recentSearches() async {
    if (!_signedIn) return const [];
    final data = await client.rpc('my_recent_searches');
    return data is List ? data.map((e) => e.toString()).toList() : const [];
  }

  /// Articles proches quand la recherche ne trouve rien exactement.
  Future<List<Map<String, dynamic>>> similarProducts(String term, {int limit = 12}) async {
    final rows = await client
        .rpc('similar_products', params: {'p_query': term, 'p_limit': limit})
        .select(
          'id,shop_id,category_id,name,slug,description,price,compare_at_price,'
          'group_price,group_target,status,is_expirable,expiry_date,created_at,'
          'shops(name,status),product_images(storage_path,sort_order,alt_text,image_role),'
          'product_sales_stats(sold_total,sold_7d,reviews_count,rating_avg)',
        );
    return _maps(rows);
  }

  /// Budget habituel du client (prix bas / médian / haut), d'après ses achats
  /// et les produits qu'il a consultés. `count` = 0 si on ne sait pas encore.
  Future<Map<String, dynamic>> myPricePreference() async {
    final r = await client.rpc('my_price_preference');
    return r is Map ? Map<String, dynamic>.from(r) : const {'count': 0};
  }

  Future<List<String>> popularSearches() async {
    final data = await client.rpc('popular_searches', params: {'p_limit': 12});
    return data is List ? data.map((e) => e.toString()).toList() : const [];
  }

  Future<void> clearSearches({String? query}) async {
    await client.rpc('clear_my_searches', params: {'p_query': query});
  }

  Future<List<Map<String, dynamic>>> productQuestions(String productId) async {
    final data = await client.rpc(
      'product_questions',
      params: {'p_product_id': productId, 'p_limit': 20},
    );
    return data is List ? _maps(data) : const [];
  }

  Future<void> askQuestion(String productId, String question) async {
    await client.rpc('ask_product_question', params: {
      'p_product_id': productId,
      'p_question': question,
    });
  }

  Future<List<Map<String, dynamic>>> sellerQuestions({bool onlyPending = true}) async {
    final data = await client.rpc(
      'seller_product_questions',
      params: {'p_only_pending': onlyPending},
    );
    return data is List ? _maps(data) : const [];
  }

  Future<void> answerQuestion(String questionId, String answer) async {
    await client.rpc('answer_product_question', params: {
      'p_question_id': questionId,
      'p_answer': answer,
    });
  }

  List<Map<String, dynamic>> _maps(dynamic rows) {
    return (rows as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }
}


/// Une boutique et ses meilleurs produits, classés de 1 à N.
class ShopShowcase {
  const ShopShowcase({required this.shop, required this.products, required this.sold});

  final Map<String, dynamic> shop;
  final List<Map<String, dynamic>> products;
  final int sold;
}

int _soldTotal(Map<String, dynamic> p) {
  final raw = p['product_sales_stats'];
  final stats = raw is List ? (raw.isEmpty ? null : raw.first) : raw;
  if (stats is! Map) return 0;
  return num.tryParse('${stats['sold_total']}')?.toInt() ?? 0;
}

/// Montant de la baisse (prix barré − prix), 0 s'il n'y en a pas.
num priceDropOf(Map<String, dynamic> p) {
  final before = num.tryParse('${p['compare_at_price']}');
  final now = num.tryParse('${p['price']}');
  if (before == null || now == null || before <= now) return 0;
  return before - now;
}

/// Produits en baisse, de la plus grosse baisse (en part du prix) à la plus petite.
List<Map<String, dynamic>> rankPriceDrops(List<Map<String, dynamic>> products) {
  num share(Map<String, dynamic> p) {
    final before = num.tryParse('${p['compare_at_price']}') ?? 0;
    return before <= 0 ? 0 : priceDropOf(p) / before;
  }

  final drops = [for (final p in products) if (priceDropOf(p) > 0) p];
  drops.sort((a, b) {
    final c = share(b).compareTo(share(a));
    return c != 0 ? c : priceDropOf(b).compareTo(priceDropOf(a));
  });
  return drops;
}

/// Regroupe les produits par boutique : les plus vendus d'abord, puis les
/// plus récents ; les boutiques qui vendent le plus passent en tête.
List<ShopShowcase> buildShopShowcases(
  List<Map<String, dynamic>> shops,
  List<Map<String, dynamic>> products, {
  int perShop = 6,
}) {
  final byShop = <String, List<Map<String, dynamic>>>{};
  for (final p in products) {
    byShop.putIfAbsent(p['shop_id']?.toString() ?? '', () => []).add(p);
  }
  final out = <ShopShowcase>[];
  for (final s in shops) {
    final items = byShop[s['id']?.toString()] ?? const [];
    if (items.isEmpty) continue;
    final sorted = [...items]..sort((a, b) {
        final c = _soldTotal(b).compareTo(_soldTotal(a));
        if (c != 0) return c;
        return '${b['created_at']}'.compareTo('${a['created_at']}');
      });
    out.add(ShopShowcase(
      shop: s,
      products: sorted.take(perShop).toList(),
      sold: items.fold(0, (sum, p) => sum + _soldTotal(p)),
    ));
  }
  out.sort((a, b) => b.sold.compareTo(a.sold));
  return out;
}
