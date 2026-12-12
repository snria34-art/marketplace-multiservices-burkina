import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/providers/repository_providers.dart';

/// Une zone du découpage administratif du Burkina Faso.
class GeoItem {
  const GeoItem({
    required this.id,
    required this.name,
    this.parentId,
    this.kind,
    this.number,
  });

  final int id;
  final String name;
  final int? parentId;

  /// Communes : URBAINE, RURALE ou URBAINE_STATUT_PARTICULIER.
  final String? kind;

  /// Secteurs : numéro du secteur.
  final int? number;

  @override
  bool operator ==(Object other) => other is GeoItem && other.id == id && other.name == name && other.number == number;

  @override
  int get hashCode => Object.hash(id, name, number);

  bool get isUrban => kind != null && kind != 'RURALE';

  String get kindLabel => switch (kind) {
        'URBAINE' => 'Commune urbaine',
        'URBAINE_STATUT_PARTICULIER' => 'Grande ville (statut particulier)',
        'RURALE' => 'Commune rurale',
        _ => '',
      };
}

/// Lieu choisi : région > province > commune (ville) > secteur éventuel.
class GeoSelection {
  const GeoSelection({
    required this.region,
    required this.province,
    required this.commune,
    this.sector,
  });

  final GeoItem region;
  final GeoItem province;
  final GeoItem commune;
  final GeoItem? sector;

  /// « Secteur 12, Ouagadougou » ou « Ouagadougou ».
  String get label =>
      sector == null ? commune.name : '${sector!.name}, ${commune.name}';
}

List<GeoItem> parseGeoRows(dynamic rows, {String? parentKey}) {
  if (rows is! List) return const [];
  final items = <GeoItem>[];
  for (final raw in rows) {
    if (raw is! Map) continue;
    final id = (raw['id'] as num?)?.toInt();
    final name = raw['name']?.toString() ?? '';
    if (id == null || name.isEmpty) continue;
    items.add(GeoItem(
      id: id,
      name: name,
      parentId: parentKey == null ? null : (raw[parentKey] as num?)?.toInt(),
      kind: raw['kind']?.toString(),
      number: (raw['number'] as num?)?.toInt(),
    ));
  }
  return items;
}

class GeoRepository {
  GeoRepository(this.client);

  final SupabaseClient client;
  List<GeoItem>? _regions;
  final _provinces = <int, List<GeoItem>>{};
  final _communes = <int, List<GeoItem>>{};
  final _sectors = <int, List<GeoItem>>{};
  final _quartiers = <int, List<GeoItem>>{};

  Future<List<GeoItem>> regions() async {
    return _regions ??= parseGeoRows(
        await client.from('bf_regions').select('id,name').order('name'));
  }

  Future<List<GeoItem>> provinces(int regionId) async {
    final cached = _provinces[regionId];
    if (cached != null) return cached;
    final rows = await client
        .from('bf_provinces')
        .select('id,name,region_id')
        .eq('region_id', regionId)
        .order('name');
    return _provinces[regionId] = parseGeoRows(rows, parentKey: 'region_id');
  }

  Future<List<GeoItem>> communes(int provinceId) async {
    final cached = _communes[provinceId];
    if (cached != null) return cached;
    final rows = await client
        .from('bf_communes')
        .select('id,name,kind,province_id')
        .eq('province_id', provinceId)
        .order('name');
    return _communes[provinceId] =
        parseGeoRows(rows, parentKey: 'province_id');
  }

  Future<List<GeoItem>> sectors(int communeId) async {
    final cached = _sectors[communeId];
    if (cached != null) return cached;
    final rows = await client
        .from('bf_sectors')
        .select('id,name,number,commune_id')
        .eq('commune_id', communeId)
        .order('number');
    return _sectors[communeId] = parseGeoRows(rows, parentKey: 'commune_id');
  }

  /// Quartiers d'une commune (Ouagadougou pour l'instant). Liste vide si la
  /// table n'est pas disponible : l'adresse reste possible sans quartier.
  Future<List<GeoItem>> quartiers(int communeId) async {
    final cached = _quartiers[communeId];
    if (cached != null) return cached;
    try {
      final rows = await client
          .from('bf_quartiers')
          .select('id,name,commune_id')
          .eq('commune_id', communeId)
          .order('name');
      return _quartiers[communeId] =
          parseGeoRows(rows, parentKey: 'commune_id');
    } catch (_) {
      return const [];
    }
  }

  /// Recherche d'une commune par son nom (au moins 2 lettres).
  Future<List<Map<String, dynamic>>> searchCommunes(String term) async {
    final text = term.trim().replaceAll(RegExp(r'[%,()]'), '');
    if (text.length < 2) return const [];
    final rows = await client
        .from('bf_communes')
        .select('id,name,kind,province_id,bf_provinces(id,name,region_id,bf_regions(id,name))')
        .ilike('name', '%$text%')
        .order('name')
        .limit(30);
    return [
      for (final r in rows as List)
        if (r is Map) Map<String, dynamic>.from(r)
    ];
  }
}

final geoRepositoryProvider = Provider<GeoRepository?>((ref) {
  final client = ref.watch(supabaseProvider);
  return client == null ? null : GeoRepository(client);
});
