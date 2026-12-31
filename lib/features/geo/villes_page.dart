import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'geo_repository.dart';
import '../../core/theme/app_colors.dart';

/// Toutes les villes du Burkina dans une seule liste, de A à Z, avec la
/// recherche en haut et l'alphabet à droite (comme les grandes applis).
/// Ouagadougou et Bobo-Dioulasso ouvrent leurs secteurs, de 1 à N.
class VillesPage extends StatelessWidget {
  const VillesPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Villes et secteurs')),
      body: const CityListView(),
    );
  }
}

/// Écran plein pour choisir sa ville (adresse, inscription) : renvoie la ville.
class CityPickerPage extends StatelessWidget {
  const CityPickerPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Choisir votre ville')),
      body: CityListView(onPick: (city) => Navigator.pop(context, city)),
    );
  }
}

/// Ouvre la liste des villes et renvoie celle touchée (null si on revient).
Future<CityEntry?> pickCity(BuildContext context) {
  return Navigator.of(
    context,
  ).push<CityEntry>(MaterialPageRoute(builder: (_) => const CityPickerPage()));
}

/// Recherche + grandes villes + liste A à Z avec l'alphabet.
/// Sans [onPick] : Ouagadougou et Bobo-Dioulasso montrent leurs secteurs.
class CityListView extends ConsumerStatefulWidget {
  const CityListView({super.key, this.onPick});

  final ValueChanged<CityEntry>? onPick;

  @override
  ConsumerState<CityListView> createState() => _CityListViewState();
}

/// Hauteurs fixes : l'alphabet saute directement à la bonne lettre.
const double kCityHeaderHeight = 36;
const double kCityRowHeight = 64;

/// Une ligne de la liste : une lettre ou une ville.
class CityListEntry {
  const CityListEntry.header(String this.letter) : city = null;
  const CityListEntry.city(CityEntry this.city) : letter = null;

  final String? letter;
  final CityEntry? city;

  double get height => letter != null ? kCityHeaderHeight : kCityRowHeight;
}

/// Villes rangées sous leur lettre : A, Arbinda…, B, Bama, Bobo-Dioulasso…
List<CityListEntry> buildCityEntries(List<CityEntry> cities) {
  final entries = <CityListEntry>[];
  String? current;
  for (final city in cities) {
    final letter = city.letter;
    if (letter != current) {
      current = letter;
      entries.add(CityListEntry.header(letter));
    }
    entries.add(CityListEntry.city(city));
  }
  return entries;
}

/// Position de la lettre dans la liste (pour l'alphabet à droite), -1 si absente.
double offsetOfLetter(List<CityListEntry> entries, String letter) {
  var offset = 0.0;
  for (final e in entries) {
    if (e.letter == letter) return offset;
    offset += e.height;
  }
  return -1;
}

class _CityListViewState extends ConsumerState<CityListView> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  late Future<List<CityEntry>> _cities;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _cities = _load();
  }

  Future<List<CityEntry>> _load() =>
      ref.read(geoRepositoryProvider)?.allCities() ??
      Future.value(const <CityEntry>[]);

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onSearch(String text) {
    setState(() => _query = text);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _jumpTo(List<CityListEntry> entries, String letter) {
    final offset = offsetOfLetter(entries, letter);
    if (offset < 0 || !_scroll.hasClients) return;
    _scroll.jumpTo(offset.clamp(0.0, _scroll.position.maxScrollExtent));
  }

  @override
  Widget build(BuildContext context) {
    final onPick = widget.onPick;
    return FutureBuilder<List<CityEntry>>(
      future: _cities,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final all = snapshot.data ?? const <CityEntry>[];
        if (snapshot.hasError || all.isEmpty) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Liste des villes indisponible.'),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: () => setState(() => _cities = _load()),
                  child: const Text('Réessayer'),
                ),
              ],
            ),
          );
        }
        final searching = _query.trim().isNotEmpty;
        final cities = filterCities(all, _query);
        final entries = buildCityEntries(cities);
        final letters = [
          for (final e in entries)
            if (e.letter != null) e.letter!,
        ];
        final bigCities = [
          for (final c in all)
            if (c.isBigCity) c,
        ];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
              child: TextField(
                controller: _search,
                onChanged: _onSearch,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: 'Chercher une ville, une province…',
                  suffixIcon: !searching
                      ? null
                      : IconButton(
                          tooltip: 'Effacer',
                          icon: const Icon(Icons.close),
                          onPressed: () {
                            _search.clear();
                            _onSearch('');
                          },
                        ),
                ),
              ),
            ),
            if (!searching && bigCities.isNotEmpty)
              _BigCities(cities: bigCities, onPick: onPick),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: Text(
                !searching
                    ? 'Toutes les villes (${all.length})'
                    : cities.isEmpty
                    ? 'Aucune ville trouvée.'
                    : '${cities.length} ville${cities.length > 1 ? 's' : ''}',
                style: const TextStyle(color: AppColors.textMuted),
              ),
            ),
            Expanded(
              child: Stack(
                children: [
                  ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.only(right: 28),
                    itemCount: entries.length,
                    itemBuilder: (context, i) {
                      final e = entries[i];
                      if (e.letter != null) {
                        return _LetterHeader(letter: e.letter!);
                      }
                      return _CityRow(city: e.city!, onPick: onPick);
                    },
                  ),
                  if (letters.length > 1)
                    Positioned(
                      right: 0,
                      top: 0,
                      bottom: 0,
                      child: _AlphabetIndex(
                        letters: letters,
                        onLetter: (l) => _jumpTo(entries, l),
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _BigCities extends StatelessWidget {
  const _BigCities({required this.cities, this.onPick});

  final List<CityEntry> cities;
  final ValueChanged<CityEntry>? onPick;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Grandes villes',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final c in cities)
                ActionChip(
                  avatar: const Icon(Icons.location_city, size: 18),
                  label: Text(c.commune.name),
                  onPressed: () => onPick != null
                      ? onPick!(c)
                      : showSectorsSheet(context, c),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LetterHeader extends StatelessWidget {
  const _LetterHeader({required this.letter});

  final String letter;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: kCityHeaderHeight,
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      color: AppColors.background,
      child: Text(
        letter,
        style: const TextStyle(
          fontWeight: FontWeight.w700,
          color: AppColors.textMuted,
        ),
      ),
    );
  }
}

class _CityRow extends StatelessWidget {
  const _CityRow({required this.city, this.onPick});

  final CityEntry city;
  final ValueChanged<CityEntry>? onPick;

  @override
  Widget build(BuildContext context) {
    final where = city.where;
    return SizedBox(
      height: kCityRowHeight,
      child: ListTile(
        leading: Icon(
          city.isBigCity
              ? Icons.location_city
              : city.commune.isUrban
              ? Icons.location_city_outlined
              : Icons.holiday_village_outlined,
          size: 22,
        ),
        title: Text(
          city.commune.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: where.isEmpty
            ? null
            : Text(where, maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: onPick == null && city.isBigCity
            ? const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Secteurs',
                    style: TextStyle(color: AppColors.textMuted),
                  ),
                  Icon(Icons.chevron_right),
                ],
              )
            : null,
        onTap: onPick != null
            ? () => onPick!(city)
            : city.isBigCity
            ? () => showSectorsSheet(context, city)
            : null,
      ),
    );
  }
}

/// Alphabet à droite : toucher ou glisser sur une lettre y emmène.
class _AlphabetIndex extends StatelessWidget {
  const _AlphabetIndex({required this.letters, required this.onLetter});

  final List<String> letters;
  final ValueChanged<String> onLetter;

  void _pick(BoxConstraints box, double dy) {
    if (letters.isEmpty || box.maxHeight <= 0) return;
    final i = (dy / box.maxHeight * letters.length).floor().clamp(
      0,
      letters.length - 1,
    );
    onLetter(letters[i]);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (d) => _pick(box, d.localPosition.dy),
        onVerticalDragUpdate: (d) => _pick(box, d.localPosition.dy),
        child: SizedBox(
          width: 28,
          height: box.maxHeight,
          child: Column(
            children: [
              for (final l in letters)
                Expanded(
                  child: Center(
                    child: Text(
                      l,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.green,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Secteurs d'une grande ville, rangés de 1 à N.
Future<void> showSectorsSheet(BuildContext context, CityEntry city) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => Consumer(
      builder: (context, ref, _) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: FutureBuilder<List<GeoItem>>(
            future:
                ref.read(geoRepositoryProvider)?.sectors(city.commune.id) ??
                Future.value(const <GeoItem>[]),
            builder: (context, snapshot) {
              final sectors = snapshot.data;
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    city.commune.name,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  if (city.where.isNotEmpty)
                    Text(
                      city.where,
                      style: const TextStyle(color: AppColors.textMuted),
                    ),
                  const SizedBox(height: 12),
                  if (sectors == null)
                    const LinearProgressIndicator()
                  else if (sectors.isEmpty)
                    const Text('Secteurs indisponibles.')
                  else ...[
                    Text(
                      '${sectors.length} secteurs',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final s in sortSectors(sectors))
                          Chip(label: Text('${s.number ?? s.name}')),
                      ],
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    ),
  );
}
