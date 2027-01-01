import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/providers/repository_providers.dart';

/// Filtres de la page Vendeurs (paramètres de `list_suppliers`).
class SupplierQuery {
  const SupplierQuery({
    this.keyword = '',
    this.familyId,
    this.city,
    this.verifiedOnly = false,
    this.page = 1,
    this.limit = 20,
  });

  final String keyword;
  final String? familyId;
  final String? city;
  final bool verifiedOnly;
  final int page;
  final int limit;

  SupplierQuery copyWith({
    String? keyword,
    Object? familyId = _keep,
    Object? city = _keep,
    bool? verifiedOnly,
    int? page,
  }) => SupplierQuery(
    keyword: keyword ?? this.keyword,
    familyId: identical(familyId, _keep) ? this.familyId : familyId as String?,
    city: identical(city, _keep) ? this.city : city as String?,
    verifiedOnly: verifiedOnly ?? this.verifiedOnly,
    page: page ?? this.page,
    limit: limit,
  );

  /// Paramètres envoyés à la fonction serveur.
  Map<String, dynamic> toParams() => {
    'p_query': keyword.trim().isEmpty ? null : keyword.trim(),
    'p_family_id': familyId,
    'p_city': city,
    'p_verified_only': verifiedOnly,
    'p_page': page < 1 ? 1 : page,
    'p_limit': limit,
  };

  bool get hasFilters =>
      keyword.trim().isNotEmpty ||
      familyId != null ||
      city != null ||
      verifiedOnly;

  static const _keep = Object();
}

/// Article phare montré sur la carte d'un fournisseur.
class SupplierProduct {
  const SupplierProduct({
    required this.id,
    required this.name,
    required this.price,
    required this.minOrderQty,
    this.imagePath,
    this.wholesalePrice,
    this.wholesaleMinQty,
  });

  final String id;
  final String name;
  final num price;
  final int minOrderQty;
  final String? imagePath;
  final num? wholesalePrice;
  final int? wholesaleMinQty;

  factory SupplierProduct.fromJson(Map<String, dynamic> json) {
    final wholesaleQty = int.tryParse('${json['wholesale_min_qty']}');
    return SupplierProduct(
      id: '${json['id']}',
      name: '${json['name'] ?? ''}',
      price: num.tryParse('${json['price']}') ?? 0,
      minOrderQty: _atLeastOne(json['min_order_qty']),
      imagePath: _text(json['image_path']),
      wholesaleMinQty: wholesaleQty,
      wholesalePrice: wholesaleQty == null
          ? null
          : num.tryParse('${json['wholesale_price']}'),
    );
  }
}

/// Une carte de la page Vendeurs.
class Supplier {
  const Supplier({
    required this.id,
    required this.name,
    this.logoUrl,
    this.city,
    this.area,
    this.mainCategory,
    this.verified = false,
    this.rating,
    this.reviewsCount = 0,
    this.soldTotal = 0,
    this.yearsActive = 0,
    this.handlingHours,
    this.minOrderQty = 1,
    this.products = const [],
  });

  final String id;
  final String name;
  final String? logoUrl;
  final String? city;
  final String? area;
  final String? mainCategory;
  final bool verified;
  final double? rating;
  final int reviewsCount;
  final int soldTotal;
  final int yearsActive;
  final int? handlingHours;
  final int minOrderQty;
  final List<SupplierProduct> products;

  factory Supplier.fromJson(Map<String, dynamic> json) {
    final reviews = int.tryParse('${json['reviews_count']}') ?? 0;
    final raw = json['products'];
    return Supplier(
      id: '${json['id']}',
      name: _text(json['name']) ?? 'Boutique',
      logoUrl: _text(json['logo_url']),
      city: _text(json['city']),
      area: _text(json['area']),
      mainCategory: _text(json['main_category']),
      verified: json['verified'] == true,
      rating: reviews > 0 ? double.tryParse('${json['rating_avg']}') : null,
      reviewsCount: reviews,
      soldTotal: int.tryParse('${json['sold_total']}') ?? 0,
      yearsActive: int.tryParse('${json['years_active']}') ?? 0,
      handlingHours: int.tryParse('${json['handling_hours']}'),
      minOrderQty: _atLeastOne(json['min_order_qty']),
      products: [
        if (raw is List)
          for (final p in raw.whereType<Map>())
            SupplierProduct.fromJson(Map<String, dynamic>.from(p)),
      ],
    );
  }
}

/// Une famille de produits proposée en filtre.
typedef SupplierFamily = ({String id, String name});

/// Une page de résultats, avec les choix des filtres rapides.
class SupplierPage {
  const SupplierPage({
    this.items = const [],
    this.total = 0,
    this.page = 1,
    this.hasMore = false,
    this.cities = const [],
    this.families = const [],
  });

  final List<Supplier> items;
  final int total;
  final int page;
  final bool hasMore;
  final List<String> cities;
  final List<SupplierFamily> families;

  factory SupplierPage.fromJson(Object? raw) {
    if (raw is! Map) return const SupplierPage();
    final json = Map<String, dynamic>.from(raw);
    final items = json['items'];
    final cities = json['cities'];
    final families = json['families'];
    return SupplierPage(
      items: [
        if (items is List)
          for (final s in items.whereType<Map>())
            Supplier.fromJson(Map<String, dynamic>.from(s)),
      ],
      total: int.tryParse('${json['total']}') ?? 0,
      page: int.tryParse('${json['page']}') ?? 1,
      hasMore: json['has_more'] == true,
      cities: [
        if (cities is List)
          for (final c in cities)
            if (_text(c) != null) _text(c)!,
      ],
      families: [
        if (families is List)
          for (final f in families.whereType<Map>())
            if (_text(f['id']) != null)
              (id: _text(f['id'])!, name: _text(f['name']) ?? ''),
      ],
    );
  }
}

/// Lecture des fournisseurs : remplaçable dans les tests.
abstract class SuppliersSource {
  Future<SupplierPage> list(SupplierQuery query);
  Future<Map<String, dynamic>?> conditions(String shopId);
}

class SuppliersRepository implements SuppliersSource {
  SuppliersRepository(this._client);

  final SupabaseClient _client;

  @override
  Future<SupplierPage> list(SupplierQuery query) async => SupplierPage.fromJson(
    await _client.rpc('list_suppliers', params: query.toParams()),
  );

  @override
  Future<Map<String, dynamic>?> conditions(String shopId) async {
    final raw = await _client.rpc(
      'supplier_conditions',
      params: {'p_shop_id': shopId},
    );
    return raw is Map ? Map<String, dynamic>.from(raw) : null;
  }
}

final suppliersSourceProvider = Provider<SuppliersSource?>((ref) {
  final client = ref.watch(supabaseProvider);
  return client == null ? null : SuppliersRepository(client);
});

// ------------------------------------------------------------ Textes

/// « Ouagadougou · Gounghin », « Bobo-Dioulasso » ou null.
String? supplierPlace(String? city, String? area) {
  final parts = [
    if (city != null && city.trim().isNotEmpty) city.trim(),
    if (area != null && area.trim().isNotEmpty) area.trim(),
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

/// Ancienneté sur l'App : « 1re année », « 1 an », « 5 ans ».
String supplierYearsLabel(int years) {
  if (years < 1) return '1re année';
  return years == 1 ? '1 an' : '$years ans';
}

/// Quantité minimum : « Min. 1 pièce », « Min. 12 pièces ».
String moqLabel(int qty) {
  final q = qty < 1 ? 1 : qty;
  return 'Min. $q pièce${q > 1 ? 's' : ''}';
}

/// Délai d'expédition : « Expédié sous 24 h », « Expédié sous 2 jours ».
String? shippingDelayLabel(Object? hours) {
  final h = int.tryParse('$hours');
  if (h == null || h <= 0) return null;
  if (h <= 24) return 'Expédié sous $h h';
  final days = (h / 24).ceil();
  return 'Expédié sous $days jours';
}

/// Prix de gros d'un article : « 4 050 F dès 10 » ou null.
String? wholesaleLabel(SupplierProduct p, String Function(num) amount) {
  final qty = p.wholesaleMinQty;
  final price = p.wholesalePrice;
  if (qty == null || price == null || price >= p.price) return null;
  return '${amount(price)} F dès $qty';
}

String? _text(Object? value) {
  final t = value?.toString().trim() ?? '';
  return t.isEmpty || t == 'null' ? null : t;
}

int _atLeastOne(Object? value) {
  final v = int.tryParse('$value') ?? 1;
  return v < 1 ? 1 : v;
}
