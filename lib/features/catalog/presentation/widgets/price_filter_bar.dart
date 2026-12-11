import 'package:material_ui/material_ui.dart';

import '../../data/price_filter.dart';

/// Barre « tri par prix + budget » au-dessus de la liste de produits.
/// [habitual] = budget habituel du client, proposé en un geste s'il existe.
class PriceFilterBar extends StatelessWidget {
  const PriceFilterBar({
    super.key,
    required this.filter,
    required this.onChanged,
    this.habitual,
  });

  final PriceFilter filter;
  final ValueChanged<PriceFilter> onChanged;
  final ({num low, num high})? habitual;

  Future<void> _pickBudget(BuildContext context) async {
    final min = TextEditingController(text: filter.min?.toString() ?? '');
    final max = TextEditingController(text: filter.max?.toString() ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Mon budget (FCFA)'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: min,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Prix minimum'),
          ),
          TextField(
            controller: max,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Prix maximum'),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Appliquer')),
        ],
      ),
    );
    final lo = num.tryParse(min.text.trim().replaceAll(' ', ''));
    final hi = num.tryParse(max.text.trim().replaceAll(' ', ''));
    min.dispose();
    max.dispose();
    if (ok != true) return;
    onChanged(PriceFilter(sort: filter.sort, min: lo, max: hi));
  }

  String _budgetLabel() {
    final lo = filter.min, hi = filter.max;
    if (lo != null && hi != null) return '$lo – $hi FCFA';
    if (lo != null) return 'dès $lo FCFA';
    return 'jusqu’à $hi FCFA';
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        children: [
          for (final s in const [PriceSort.recent, PriceSort.cheapest, PriceSort.priciest])
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(priceSortLabel(s)),
                selected: filter.sort == s,
                onSelected: (_) => onChanged(filter.copyWith(sort: s)),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ActionChip(
              avatar: const Icon(Icons.tune, size: 16),
              label: Text(filter.hasBudget ? _budgetLabel() : 'Budget'),
              onPressed: () => _pickBudget(context),
            ),
          ),
          if (habitual != null && !filter.hasBudget)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ActionChip(
                avatar: const Icon(Icons.favorite_border, size: 16),
                label: Text('Mon budget habituel (${habitual!.low}–${habitual!.high})'),
                onPressed: () => onChanged(
                    PriceFilter(sort: filter.sort, min: habitual!.low, max: habitual!.high)),
              ),
            ),
          if (filter.hasBudget)
            TextButton(
              onPressed: () => onChanged(filter.copyWith(clearBudget: true)),
              child: const Text('Effacer le budget'),
            ),
        ],
      ),
      ),
    );
  }
}
