import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'geo_repository.dart';
import 'villes_page.dart';

/// Choix de la ville dans la liste unique de toutes les villes (comme les
/// grandes applis), puis du quartier ou du secteur. Le quartier est proposé
/// pour les villes qui en ont (Ouagadougou) ; sinon le secteur, pour les
/// villes qui en ont (Bobo-Dioulasso...).
class GeoPicker extends ConsumerStatefulWidget {
  const GeoPicker({super.key, required this.onChanged});

  /// Appelé avec null tant que la ville n'est pas choisie.
  final ValueChanged<GeoSelection?> onChanged;

  @override
  ConsumerState<GeoPicker> createState() => _GeoPickerState();
}

/// Ville choisie dans la liste, avec sa province et sa région.
GeoSelection selectionFromCity(CityEntry city, {GeoItem? sector}) {
  return GeoSelection(
    region: GeoItem(id: 0, name: city.region ?? ''),
    province: GeoItem(id: city.commune.parentId ?? 0, name: city.province ?? ''),
    commune: city.commune,
    sector: sector,
  );
}

class _GeoPickerState extends ConsumerState<GeoPicker> {
  CityEntry? _city;
  List<GeoItem> _sectors = const [];
  List<GeoItem> _quartiers = const [];
  // Quartier ou secteur choisi, selon ce que la ville propose.
  GeoItem? _sector;

  void _emit() {
    final city = _city;
    widget.onChanged(
        city == null ? null : selectionFromCity(city, sector: _sector));
  }

  Future<void> _chooseCity() async {
    final city = await pickCity(context);
    if (city == null || !mounted) return;
    setState(() {
      _city = city;
      _sector = null;
      _sectors = const [];
      _quartiers = const [];
    });
    _emit();
    final repo = ref.read(geoRepositoryProvider);
    if (repo == null) return;
    try {
      final sectors = await repo.sectors(city.commune.id);
      final quartiers = await repo.quartiers(city.commune.id);
      if (mounted && _city == city) {
        setState(() {
          _sectors = sectors;
          _quartiers = quartiers;
        });
      }
    } catch (_) {
      // Secteur facultatif : l'adresse reste possible sans lui.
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
      decoration: InputDecoration(labelText: '$label (facultatif)'),
      items: [
        for (final item in items)
          DropdownMenuItem(value: item, child: Text(item.name)),
      ],
      onChanged: items.isEmpty ? null : onChanged,
    );
  }

  @override
  Widget build(BuildContext context) {
    final city = _city;
    return Column(
      children: [
        InkWell(
          onTap: _chooseCity,
          child: InputDecorator(
            decoration: InputDecoration(
              labelText: 'Ville',
              prefixIcon: const Icon(Icons.location_city_outlined),
              suffixIcon: const Icon(Icons.chevron_right),
              helperText: city?.where,
            ),
            isEmpty: city == null,
            child: Text(city?.commune.name ?? ''),
          ),
        ),
        if (_quartiers.isNotEmpty)
          _drop('Quartier', _sector, _quartiers, _pickLocal)
        else if (_sectors.isNotEmpty)
          _drop('Secteur', _sector, _sectors, _pickLocal),
      ],
    );
  }
}
