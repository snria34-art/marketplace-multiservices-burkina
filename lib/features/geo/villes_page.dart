import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'geo_repository.dart';
import '../../core/theme/app_colors.dart';

/// Annuaire des zones du Burkina : régions, provinces, communes, secteurs.
class VillesPage extends ConsumerStatefulWidget {
  const VillesPage({super.key});

  @override
  ConsumerState<VillesPage> createState() => _VillesPageState();
}

class _VillesPageState extends ConsumerState<VillesPage> {
  final _search = TextEditingController();
  late final Future<List<GeoItem>> _regions;
  Future<List<Map<String, dynamic>>>? _results;

  @override
  void initState() {
    super.initState();
    _regions = ref.read(geoRepositoryProvider)?.regions() ??
        Future.value(const <GeoItem>[]);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _onSearch(String text) {
    final repo = ref.read(geoRepositoryProvider);
    setState(() {
      _results = text.trim().length < 2 || repo == null
          ? null
          : repo.searchCommunes(text);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Villes et secteurs')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              controller: _search,
              onChanged: _onSearch,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Chercher une ville ou une commune',
              ),
            ),
          ),
          Expanded(
            child: _results != null ? _searchResults() : _tree(),
          ),
        ],
      ),
    );
  }

  Widget _searchResults() {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _results,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final rows = snapshot.data ?? const [];
        if (rows.isEmpty) {
          return const Center(child: Text('Aucune commune trouvée.'));
        }
        return ListView(
          children: [
            for (final row in rows)
              ListTile(
                leading: const Icon(Icons.location_city_outlined),
                title: Text(row['name']?.toString() ?? ''),
                subtitle: Text(_where(row)),
              ),
          ],
        );
      },
    );
  }

  String _where(Map<String, dynamic> row) {
    final province = row['bf_provinces'];
    final provinceName = province is Map ? province['name'] : null;
    final region = province is Map ? province['bf_regions'] : null;
    final regionName = region is Map ? region['name'] : null;
    return [
      if (provinceName != null) 'Province $provinceName',
      if (regionName != null) 'Région $regionName',
    ].join(' · ');
  }

  Widget _tree() {
    return FutureBuilder<List<GeoItem>>(
      future: _regions,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final regions = snapshot.data ?? const [];
        if (regions.isEmpty) {
          return const Center(child: Text('Liste indisponible.'));
        }
        return ListView(
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                '13 régions · 45 provinces · 351 communes',
                style: TextStyle(color: AppColors.textMuted),
              ),
            ),
            for (final region in regions) _RegionTile(region: region),
          ],
        );
      },
    );
  }
}

class _RegionTile extends ConsumerWidget {
  const _RegionTile({required this.region});

  final GeoItem region;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ExpansionTile(
      leading: const Icon(Icons.map_outlined),
      title: Text(region.name),
      children: [
        FutureBuilder<List<GeoItem>>(
          future: ref.read(geoRepositoryProvider)!.provinces(region.id),
          builder: (context, snapshot) {
            final provinces = snapshot.data;
            if (provinces == null) {
              return const Padding(
                padding: EdgeInsets.all(12),
                child: LinearProgressIndicator(),
              );
            }
            return Column(
              children: [
                for (final province in provinces)
                  _ProvinceTile(province: province),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _ProvinceTile extends ConsumerWidget {
  const _ProvinceTile({required this.province});

  final GeoItem province;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Padding(
      padding: const EdgeInsets.only(left: 16),
      child: ExpansionTile(
        title: Text('Province ${province.name}'),
        children: [
          FutureBuilder<List<GeoItem>>(
            future: ref.read(geoRepositoryProvider)!.communes(province.id),
            builder: (context, snapshot) {
              final communes = snapshot.data;
              if (communes == null) {
                return const Padding(
                  padding: EdgeInsets.all(12),
                  child: LinearProgressIndicator(),
                );
              }
              return Column(
                children: [
                  for (final commune in communes)
                    _CommuneTile(commune: commune),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _CommuneTile extends ConsumerWidget {
  const _CommuneTile({required this.commune});

  final GeoItem commune;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (commune.kind != 'URBAINE_STATUT_PARTICULIER') {
      return ListTile(
        contentPadding: const EdgeInsets.only(left: 32, right: 16),
        leading: Icon(
          commune.isUrban
              ? Icons.location_city_outlined
              : Icons.holiday_village_outlined,
          size: 20,
        ),
        title: Text(commune.name),
        subtitle: Text(commune.kindLabel),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(left: 16),
      child: ExpansionTile(
        leading: const Icon(Icons.location_city, size: 20),
        title: Text(commune.name),
        subtitle: Text(commune.kindLabel),
        children: [
          FutureBuilder<List<GeoItem>>(
            future: ref.read(geoRepositoryProvider)!.sectors(commune.id),
            builder: (context, snapshot) {
              final sectors = snapshot.data;
              if (sectors == null) {
                return const Padding(
                  padding: EdgeInsets.all(12),
                  child: LinearProgressIndicator(),
                );
              }
              return Padding(
                padding: const EdgeInsets.all(12),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final s in sectors) Chip(label: Text('${s.number}')),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
