import 'package:material_ui/material_ui.dart';
import '../../../../core/theme/app_colors.dart';

/// Écran où la boutique choisit les catégories dans lesquelles elle vend.
/// Rend l'ensemble choisi, ou null si la personne ferme sans enregistrer.
Future<Set<String>?> showShopCategoriesPicker(
  BuildContext context, {
  required List<Map<String, dynamic>> categories,
  Set<String> initial = const {},
  bool firstTime = false,
}) {
  return Navigator.of(context).push<Set<String>>(
    MaterialPageRoute<Set<String>>(
      fullscreenDialog: true,
      builder: (_) => ShopCategoriesPicker(
        categories: categories,
        initial: initial,
        firstTime: firstTime,
      ),
    ),
  );
}

class ShopCategoriesPicker extends StatefulWidget {
  const ShopCategoriesPicker({
    super.key,
    required this.categories,
    this.initial = const {},
    this.firstTime = false,
  });

  /// Lignes rendues par `SellerProductsRepository.categories()`.
  final List<Map<String, dynamic>> categories;
  final Set<String> initial;
  final bool firstTime;

  @override
  State<ShopCategoriesPicker> createState() => _ShopCategoriesPickerState();
}

class _ShopCategoriesPickerState extends State<ShopCategoriesPicker> {
  late final Set<String> _selected = {...widget.initial};
  String _query = '';

  /// Familles dans l'ordre reçu, chacune avec ses catégories.
  Map<String, List<Map<String, dynamic>>> get _families {
    final out = <String, List<Map<String, dynamic>>>{};
    final q = _query.trim().toLowerCase();
    for (final c in widget.categories) {
      final family = c['family']?.toString().isNotEmpty == true
          ? c['family'].toString()
          : 'Autres';
      final name = c['name']?.toString() ?? '';
      if (q.isNotEmpty &&
          !name.toLowerCase().contains(q) &&
          !family.toLowerCase().contains(q)) {
        continue;
      }
      out.putIfAbsent(family, () => []).add(c);
    }
    return out;
  }

  bool get _hasExactWeight => widget.categories.any((c) =>
      _selected.contains(c['id'].toString()) &&
      c['weight_must_be_exact'] == true);

  @override
  Widget build(BuildContext context) {
    final families = _families;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Catégories de la boutique'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(
              widget.firstTime
                  ? 'Choisissez ce que vous vendez. Vous pourrez publier des articles seulement dans ces catégories.'
                  : 'Vous publiez des articles seulement dans les catégories cochées.',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: TextField(
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Chercher : mèches, sacs, riz…',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          if (_hasExactWeight)
            const _ExactWeightNotice(),
          Expanded(
            child: ListView(
              children: [
                for (final entry in families.entries)
                  _FamilyTile(
                    family: entry.key,
                    items: entry.value,
                    selected: _selected,
                    expanded: _query.trim().isNotEmpty,
                    onChanged: () => setState(() {}),
                  ),
              ],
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
                : () => Navigator.pop(context, {..._selected}),
            child: Text(_selected.isEmpty
                ? 'Cochez au moins une catégorie'
                : 'Enregistrer (${_selected.length})'),
          ),
        ),
      ),
    );
  }
}

class _FamilyTile extends StatelessWidget {
  const _FamilyTile({
    required this.family,
    required this.items,
    required this.selected,
    required this.expanded,
    required this.onChanged,
  });

  final String family;
  final List<Map<String, dynamic>> items;
  final Set<String> selected;
  final bool expanded;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final ids = [for (final c in items) c['id'].toString()];
    final count = ids.where(selected.contains).length;
    final bool? all = count == 0 ? false : (count == ids.length ? true : null);

    return ExpansionTile(
      key: PageStorageKey('famille-$family-$expanded'),
      initiallyExpanded: expanded || count > 0,
      leading: Checkbox(
        tristate: true,
        value: all,
        onChanged: (_) {
          if (all == true) {
            selected.removeAll(ids);
          } else {
            selected.addAll(ids);
          }
          onChanged();
        },
      ),
      title: Text(family),
      subtitle: count == 0 ? null : Text('$count sur ${ids.length}'),
      children: [
        for (final c in items)
          CheckboxListTile(
            dense: true,
            contentPadding: const EdgeInsets.only(left: 56, right: 16),
            value: selected.contains(c['id'].toString()),
            title: Text(c['name']?.toString() ?? 'Catégorie'),
            subtitle: c['weight_must_be_exact'] == true
                ? const Text('Poids exact obligatoire')
                : null,
            onChanged: (v) {
              final id = c['id'].toString();
              if (v == true) {
                selected.add(id);
              } else {
                selected.remove(id);
              }
              onChanged();
            },
          ),
      ],
    );
  }
}

/// Rappel affiché aux vendeurs de viande, poisson, volaille, bétail,
/// fruits et légumes.
class _ExactWeightNotice extends StatelessWidget {
  const _ExactWeightNotice();

  @override
  Widget build(BuildContext context) {
    return const ExactWeightWarning(
      margin: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    );
  }
}

/// Avertissement : le poids indiqué doit être le poids réel de l'article.
class ExactWeightWarning extends StatelessWidget {
  const ExactWeightWarning({super.key, this.margin = EdgeInsets.zero});

  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: margin,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.yellowSoft,
        border: Border.all(color: AppColors.star),
        borderRadius: BorderRadius.circular(8),
      ),
      child: const Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.scale_outlined, color: AppColors.yellowText),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              'Poids exact obligatoire : pesez l’article et indiquez son poids réel. '
              'Un poids faux trompe le client, et l’équipe peut retirer l’article.',
              style: TextStyle(color: AppColors.yellowText),
            ),
          ),
        ],
      ),
    );
  }
}
