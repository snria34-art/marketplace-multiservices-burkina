import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'geo_repository.dart';

/// Choix en cascade : région, province, commune (ville), puis quartier ou
/// secteur. Le quartier est proposé pour les villes qui en ont (Ouagadougou) ;
/// sinon le secteur, pour les villes qui en ont (Bobo-Dioulasso, Koudougou...).
class GeoPicker extends ConsumerStatefulWidget {
  const GeoPicker({super.key, required this.onChanged});

  /// Appelé avec null tant que région, province et commune ne sont pas choisies.
  final ValueChanged<GeoSelection?> onChanged;

  @override
  ConsumerState<GeoPicker> createState() => _GeoPickerState();
}

class _GeoPickerState extends ConsumerState<GeoPicker> {
  List<GeoItem> _regions = const [];
  List<GeoItem> _provinces = const [];
  List<GeoItem> _communes = const [];
  List<GeoItem> _sectors = const [];
  List<GeoItem> _quartiers = const [];
  GeoItem? _region;
  GeoItem? _province;
  GeoItem? _commune;
  // Quartier ou secteur choisi, selon ce que la commune propose.
  GeoItem? _sector;
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _loadRegions();
  }

  Future<void> _loadRegions() async {
    final repo = ref.read(geoRepositoryProvider);
    try {
      final regions = await repo?.regions() ?? const <GeoItem>[];
      if (!mounted) return;
      setState(() {
        _regions = regions;
        _loading = false;
        _failed = repo == null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  void _emit() {
    final r = _region, p = _province, c = _commune;
    widget.onChanged(r == null || p == null || c == null
        ? null
        : GeoSelection(region: r, province: p, commune: c, sector: _sector));
  }

  Future<void> _pickRegion(GeoItem? item) async {
    setState(() {
      _region = item;
      _province = null;
      _commune = null;
      _sector = null;
      _provinces = const [];
      _communes = const [];
      _sectors = const [];
      _quartiers = const [];
    });
    _emit();
    if (item == null) return;
    final list = await ref.read(geoRepositoryProvider)!.provinces(item.id);
    if (mounted && _region == item) setState(() => _provinces = list);
  }

  Future<void> _pickProvince(GeoItem? item) async {
    setState(() {
      _province = item;
      _commune = null;
      _sector = null;
      _communes = const [];
      _sectors = const [];
      _quartiers = const [];
    });
    _emit();
    if (item == null) return;
    final list = await ref.read(geoRepositoryProvider)!.communes(item.id);
    if (mounted && _province == item) setState(() => _communes = list);
  }

  Future<void> _pickCommune(GeoItem? item) async {
    setState(() {
      _commune = item;
      _sector = null;
      _sectors = const [];
      _quartiers = const [];
    });
    _emit();
    if (item == null) return;
    final repo = ref.read(geoRepositoryProvider)!;
    final sectors = await repo.sectors(item.id);
    final quartiers = await repo.quartiers(item.id);
    if (mounted && _commune == item) {
      setState(() {
        _sectors = sectors;
        _quartiers = quartiers;
      });
    }
  }

  void _pickLocal(GeoItem? item) {
    setState(() => _sector = item);
    _emit();
  }

  Widget _drop(String label, GeoItem? value, List<GeoItem> items,
      ValueChanged<GeoItem?> onChanged) {
    return DropdownButtonFormField<GeoItem>(
      isExpanded: true,
      initialValue: value,
      key: ValueKey('$label-${value?.id}-${items.length}'),
      decoration: InputDecoration(labelText: label),
      items: [
        for (final item in items)
          DropdownMenuItem(value: item, child: Text(item.name)),
      ],
      onChanged: items.isEmpty ? null : onChanged,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.all(12),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_failed) {
      return const Text('Liste des villes indisponible pour le moment.');
    }
    return Column(
      children: [
        _drop('Région', _region, _regions, _pickRegion),
        _drop('Province', _province, _provinces, _pickProvince),
        _drop('Commune (ville)', _commune, _communes, _pickCommune),
        if (_quartiers.isNotEmpty)
          _drop('Quartier', _sector, _quartiers, _pickLocal)
        else if (_sectors.isNotEmpty)
          _drop('Secteur', _sector, _sectors, _pickLocal),
      ],
    );
  }
}
