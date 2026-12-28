import 'package:material_ui/material_ui.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../catalog/presentation/widgets/catalog_photos.dart';
import '../../../catalog/presentation/widgets/category_visuals.dart';
import 'shop_categories_picker.dart' show ExactWeightWarning;

/// Ce que la boutique a choisi : une famille et ses catégories cochées.
class ShopFamilyChoice {
  const ShopFamilyChoice(this.familyId, this.categoryIds);
  final String familyId;
  final Set<String> categoryIds;
}

/// Catalogue d'une famille : ses catégories, celles des familles proches
/// (permises avec elle) et les anciennes catégories hors famille qui sont
/// encore cochées par la boutique.
class FamilyCatalogue {
  const FamilyCatalogue({
    required this.main,
    required this.companions,
    required this.legacy,
  });

  final List<Map<String, dynamic>> main;

  /// Famille proche (ligne de `families`) -> ses catégories.
  final List<(Map<String, dynamic>, List<Map<String, dynamic>>)> companions;
  final List<Map<String, dynamic>> legacy;

  Set<String> get allowedIds => {
        for (final c in main) c['id'].toString(),
        for (final (_, cats) in companions)
          for (final c in cats) c['id'].toString(),
      };
}

String _familyOf(Map<String, dynamic> category) =>
    category['family_id']?.toString() ?? '';

/// Nombre de catégories par famille.
Map<String, int> categoryCountByFamily(List<Map<String, dynamic>> categories) {
  final out = <String, int>{};
  for (final c in categories) {
    out[_familyOf(c)] = (out[_familyOf(c)] ?? 0) + 1;
  }
  return out;
}

FamilyCatalogue buildFamilyCatalogue({
  required String familyId,
  required List<Map<String, dynamic>> families,
  required List<Map<String, dynamic>> categories,
  required Map<String, Set<String>> mixes,
  Set<String> initial = const {},
}) {
  final main = [for (final c in categories) if (_familyOf(c) == familyId) c];
  final mixIds = mixes[familyId] ?? const <String>{};
  final companions = <(Map<String, dynamic>, List<Map<String, dynamic>>)>[];
  for (final f in families) {
    final id = f['id'].toString();
    if (!mixIds.contains(id)) continue;
    final cats = [for (final c in categories) if (_familyOf(c) == id) c];
    if (cats.isNotEmpty) companions.add((f, cats));
  }
  final allowed = {
    familyId,
    ...mixIds,
  };
  final legacy = [
    for (final c in categories)
      if (initial.contains(c['id'].toString()) && !allowed.contains(_familyOf(c)))
        c,
  ];
  return FamilyCatalogue(main: main, companions: companions, legacy: legacy);
}

/// Cases cochées en entrant dans une famille : pour la famille actuelle, les
/// choix déjà enregistrés ; pour une nouvelle famille, tout son catalogue.
/// Les anciennes catégories restent cochées (leurs articles sont en ligne).
Set<String> defaultFamilySelection({
  required FamilyCatalogue catalogue,
  required bool isCurrentFamily,
  Set<String> initial = const {},
}) {
  final legacy = {for (final c in catalogue.legacy) c['id'].toString()};
  if (isCurrentFamily && initial.isNotEmpty) {
    return {...initial.intersection(catalogue.allowedIds), ...legacy};
  }
  return {for (final c in catalogue.main) c['id'].toString(), ...legacy};
}

/// Ouvre le choix de la famille puis de son catalogue.
/// Rend le choix, ou null si la personne ferme sans enregistrer.
Future<ShopFamilyChoice?> showShopFamilyPicker(
  BuildContext context, {
  required List<Map<String, dynamic>> families,
  required List<Map<String, dynamic>> categories,
  required Map<String, Set<String>> mixes,
  String? currentFamilyId,
  Set<String> initial = const {},
  bool firstTime = false,
}) {
  return Navigator.of(context).push<ShopFamilyChoice>(
    MaterialPageRoute<ShopFamilyChoice>(
      fullscreenDialog: true,
      builder: (_) => ShopFamilyPicker(
        families: families,
        categories: categories,
        mixes: mixes,
        currentFamilyId: currentFamilyId,
        initial: initial,
        firstTime: firstTime,
      ),
    ),
  );
}

class ShopFamilyPicker extends StatefulWidget {
  const ShopFamilyPicker({
    super.key,
    required this.families,
    required this.categories,
    required this.mixes,
    this.currentFamilyId,
    this.initial = const {},
    this.firstTime = false,
  });

  final List<Map<String, dynamic>> families;

  /// Lignes rendues par `SellerProductsRepository.categories()`.
  final List<Map<String, dynamic>> categories;
  final Map<String, Set<String>> mixes;
  final String? currentFamilyId;
  final Set<String> initial;
  final bool firstTime;

  @override
  State<ShopFamilyPicker> createState() => _ShopFamilyPickerState();
}

class _ShopFamilyPickerState extends State<ShopFamilyPicker> {
  String? _familyId;
  FamilyCatalogue? _catalogue;
  Set<String> _selected = {};
  String _query = '';

  @override
  void initState() {
    super.initState();
    final current = widget.currentFamilyId;
    if (current != null &&
        widget.families.any((f) => f['id'].toString() == current)) {
      _open(current);
    }
  }

  Map<String, dynamic>? _family(String? id) {
    for (final f in widget.families) {
      if (f['id'].toString() == id) return f;
    }
    return null;
  }

  void _open(String familyId) {
    final catalogue = buildFamilyCatalogue(
      familyId: familyId,
      families: widget.families,
      categories: widget.categories,
      mixes: widget.mixes,
      initial: widget.initial,
    );
    _familyId = familyId;
    _catalogue = catalogue;
    _selected = defaultFamilySelection(
      catalogue: catalogue,
      isCurrentFamily: familyId == widget.currentFamilyId,
      initial: widget.initial,
    );
  }

  @override
  Widget build(BuildContext context) {
    final familyId = _familyId;
    return familyId == null ? _buildFamilies(context) : _buildCatalogue(context);
  }

  // Étape 1 : choisir UNE famille.
  Widget _buildFamilies(BuildContext context) {
    final counts = categoryCountByFamily(widget.categories);
    final q = _query.trim().toLowerCase();
    final visible = [
      for (final f in widget.families)
        if ((counts[f['id'].toString()] ?? 0) > 0 &&
            (q.isEmpty ||
                (f['name']?.toString().toLowerCase().contains(q) ?? false) ||
                widget.categories.any((c) =>
                    _familyOf(c) == f['id'].toString() &&
                    (c['name']?.toString().toLowerCase().contains(q) ?? false))))
          f,
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Famille de la boutique')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(
              widget.firstTime
                  ? 'Que vend votre boutique ? Choisissez une seule famille : '
                      'vous verrez tout son catalogue.'
                  : 'Choisissez une seule famille : vous verrez tout son catalogue.',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: TextField(
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Chercher : crème, mèches, pneus…',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          Expanded(
            child: GridView.builder(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 1.45,
              ),
              itemCount: visible.length,
              itemBuilder: (_, i) {
                final f = visible[i];
                final id = f['id'].toString();
                return _FamilyCard(
                  name: f['name']?.toString() ?? 'Famille',
                  emoji: typeEmoji(f['slug']?.toString()),
                  photo: catalogPhotoAsset(f['slug']?.toString()),
                  count: counts[id] ?? 0,
                  current: id == widget.currentFamilyId,
                  onTap: () => setState(() => _open(id)),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  // Étape 2 : tout le catalogue de la famille.
  Widget _buildCatalogue(BuildContext context) {
    final catalogue = _catalogue!;
    final family = _family(_familyId);
    final name = family?['name']?.toString() ?? 'Famille';
    final hasExactWeight = widget.categories.any((c) =>
        _selected.contains(c['id'].toString()) &&
        c['weight_must_be_exact'] == true);

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Changer de famille',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => setState(() {
            _familyId = null;
            _catalogue = null;
            _query = '';
          }),
        ),
        title: Text(name),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 16),
        children: [
          Container(
            margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.greenSoft,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Text(typeEmoji(family?['slug']?.toString()),
                    style: const TextStyle(fontSize: 32)),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Tout le catalogue « $name ». Décochez ce que vous ne vendez pas.',
                    style: const TextStyle(color: AppColors.greenDark),
                  ),
                ),
              ],
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() {
                _familyId = null;
                _catalogue = null;
                _query = '';
              }),
              icon: const Icon(Icons.swap_horiz),
              label: const Text('Changer de famille'),
            ),
          ),
          if (hasExactWeight)
            const ExactWeightWarning(
              margin: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            ),
          _ChipSection(
            title: name,
            items: catalogue.main,
            selected: _selected,
            onChanged: () => setState(() {}),
          ),
          if (catalogue.companions.isNotEmpty) ...[
            const _SectionTitle(
              'Vous pouvez aussi vendre',
              'Familles proches, permises avec la vôtre.',
            ),
            for (final (f, cats) in catalogue.companions)
              ExpansionTile(
                key: PageStorageKey('proche-${f['id']}'),
                initiallyExpanded:
                    cats.any((c) => _selected.contains(c['id'].toString())),
                leading: Text(typeEmoji(f['slug']?.toString()),
                    style: const TextStyle(fontSize: 22)),
                title: Text(f['name']?.toString() ?? 'Famille'),
                subtitle: Text(
                    '${cats.where((c) => _selected.contains(c['id'].toString())).length} sur ${cats.length}'),
                children: [
                  _ChipSection(
                    items: cats,
                    selected: _selected,
                    onChanged: () => setState(() {}),
                  ),
                ],
              ),
          ],
          if (catalogue.legacy.isNotEmpty) ...[
            const _SectionTitle(
              'Anciennes catégories',
              'Vos articles déjà en ligne restent visibles. '
                  'Vous ne pouvez plus en ajouter dans ces catégories.',
            ),
            _ChipSection(
              items: catalogue.legacy,
              selected: _selected,
              onChanged: () => setState(() {}),
            ),
          ],
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Text(
              'Les autres familles ne se mélangent pas avec celle-ci.',
              style: TextStyle(color: AppColors.textMuted),
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: FilledButton(
            onPressed: _selected.isEmpty
                ? null
                : () => Navigator.pop(
                    context, ShopFamilyChoice(_familyId!, {..._selected})),
            child: Text(_selected.isEmpty
                ? 'Cochez au moins un type d’article'
                : 'Enregistrer (${_selected.length})'),
          ),
        ),
      ),
    );
  }
}

class _FamilyCard extends StatelessWidget {
  const _FamilyCard({
    required this.name,
    required this.emoji,
    this.photo,
    required this.count,
    required this.current,
    required this.onTap,
  });

  final String name;
  final String emoji;
  final String? photo;
  final int count;
  final bool current;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: current ? AppColors.greenSoft : AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: current ? AppColors.green : AppColors.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (photo != null)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.asset(photo!, width: 40, height: 40, fit: BoxFit.cover,
                          errorBuilder: (_, _, _) =>
                              Text(emoji, style: const TextStyle(fontSize: 26))),
                    )
                  else
                    Text(emoji, style: const TextStyle(fontSize: 26)),
                  const Spacer(),
                  if (current)
                    const Icon(Icons.check_circle, color: AppColors.green, size: 20),
                ],
              ),
              const Spacer(),
              Text(
                name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              Text(
                current ? 'Famille actuelle' : '$count types d’articles',
                style: const TextStyle(color: AppColors.textMuted, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.title, this.subtitle);
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
          Text(subtitle, style: const TextStyle(color: AppColors.textMuted)),
        ],
      ),
    );
  }
}

class _ChipSection extends StatelessWidget {
  const _ChipSection({
    this.title,
    required this.items,
    required this.selected,
    required this.onChanged,
  });

  final String? title;
  final List<Map<String, dynamic>> items;
  final Set<String> selected;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final ids = [for (final c in items) c['id'].toString()];
    final all = ids.every(selected.contains);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (title != null)
                Expanded(
                  child: Text(
                    '${ids.where(selected.contains).length} sur ${ids.length} cochés',
                    style: const TextStyle(color: AppColors.textMuted),
                  ),
                )
              else
                const Spacer(),
              TextButton(
                onPressed: () {
                  if (all) {
                    selected.removeAll(ids);
                  } else {
                    selected.addAll(ids);
                  }
                  onChanged();
                },
                child: Text(all ? 'Tout décocher' : 'Tout cocher'),
              ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final c in items)
                FilterChip(
                  avatar: Text(categoryEmoji(c['name']?.toString() ?? '',
                      typeSlug: (c['category_types'] is Map)
                          ? (c['category_types'] as Map)['slug']?.toString()
                          : null)),
                  label: Text(c['name']?.toString() ?? 'Catégorie'),
                  selected: selected.contains(c['id'].toString()),
                  showCheckmark: false,
                  color: WidgetStatePropertyAll(
                    selected.contains(c['id'].toString())
                        ? AppColors.greenSoft
                        : AppColors.surface,
                  ),
                  labelStyle: TextStyle(
                    color: selected.contains(c['id'].toString())
                        ? AppColors.greenDark
                        : AppColors.textMuted,
                    fontWeight: selected.contains(c['id'].toString())
                        ? FontWeight.w600
                        : FontWeight.w400,
                  ),
                  side: BorderSide(
                    color: selected.contains(c['id'].toString())
                        ? AppColors.green
                        : AppColors.border,
                  ),
                  onSelected: (v) {
                    final id = c['id'].toString();
                    if (v) {
                      selected.add(id);
                    } else {
                      selected.remove(id);
                    }
                    onChanged();
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }
}
