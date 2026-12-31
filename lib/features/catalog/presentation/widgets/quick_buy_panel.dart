import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/format/fcfa_text.dart';
import '../../../../core/providers/repository_providers.dart';
import '../../../../core/theme/app_colors.dart';
import 'product_grid.dart' show cartErrorMessage;

// ---------------------------------------------------------------------------
// Achat direct sur la fiche article (comme une fiche de parfumerie, de snack
// ou de glacier) : taille ou contenance en boutons, quantité +/− et total ;
// suppléments payants des plats ; ingrédients ou notes en ronds.
// ---------------------------------------------------------------------------

num _num(Object? v) => v is num ? v : num.tryParse('${v ?? ''}') ?? 0;

/// Tailles ou contenances (variantes actives) d'un article.
List<Map<String, dynamic>> quickBuyVariants(Map<String, dynamic> options) {
  final v = options['variants'];
  if (v is! List) return const [];
  return [for (final e in v) if (e is Map) Map<String, dynamic>.from(e)];
}

/// Le panneau d'achat direct convient-il ? Non s'il y a des prix par
/// quantité ou un minimum de commande : le sélecteur complet reste alors.
bool quickBuyFits(Map<String, dynamic> options) {
  final tiers = options['tiers'];
  final min = int.tryParse('${options['min_order_qty']}') ?? 1;
  return !(tiers is List && tiers.isNotEmpty) && min <= 1;
}

/// Variante disponible ? (stock connu à 0 = épuisée)
bool variantAvailable(Map<String, dynamic> v) =>
    !v.containsKey('available') || _num(v['available']) > 0;

/// Taille choisie au départ : celle au prix affiché sur la fiche si elle
/// est disponible, sinon la première disponible ; null si tout est épuisé.
Map<String, dynamic>? firstAvailableVariant(List<Map<String, dynamic>> vs,
    {num? basePrice}) {
  if (basePrice != null) {
    for (final v in vs) {
      if (variantAvailable(v) && _num(v['price']) == basePrice) return v;
    }
  }
  for (final v in vs) {
    if (variantAvailable(v)) return v;
  }
  return null;
}

/// Ingrédients, notes ou arômes tirés des caractéristiques de l'article
/// (« Ingrédients : lait, crème, vanille »), 8 au plus.
List<String> ingredientChips(List<Map<String, dynamic>> attributes) {
  const keys = ['ingr', 'note', 'arôme', 'arome', 'parfum', 'compos', 'saveur'];
  final out = <String>[];
  for (final a in attributes) {
    final name = '${a['attribute_name'] ?? ''}'.toLowerCase();
    if (!keys.any(name.contains)) continue;
    for (final part in '${a['attribute_value'] ?? ''}'.split(RegExp(r'[,;/•]'))) {
      final raw = part.trim();
      if (raw.isEmpty) continue;
      final t = raw[0].toUpperCase() + raw.substring(1);
      if (!out.contains(t)) out.add(t);
    }
  }
  return out.take(8).toList();
}

/// Titre de la rubrique : « Notes et arômes » pour un parfum, sinon
/// « Ingrédients ».
String ingredientTitle(List<Map<String, dynamic>> attributes) {
  for (final a in attributes) {
    final name = '${a['attribute_name'] ?? ''}'.toLowerCase();
    if (name.contains('note') || name.contains('arôme') || name.contains('arome')) {
      return 'Notes et arômes';
    }
  }
  return 'Ingrédients';
}

/// Suppléments payants d'un plat (groupes d'options de `restaurant_dish`).
List<({String group, String name, num delta})> dishExtras(
    Map<String, dynamic> dish) {
  final out = <({String group, String name, num delta})>[];
  final groups = dish['groups'];
  if (groups is! List) return out;
  for (final g in groups.whereType<Map>()) {
    final options = g['options'];
    if (options is! List) continue;
    for (final o in options.whereType<Map>()) {
      out.add((
        group: '${g['name'] ?? ''}',
        name: '${o['name'] ?? ''}',
        delta: _num(o['price_delta']),
      ));
    }
  }
  return out;
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.white,
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style:
                  const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}

/// Stepper « − 1 + ».
class QuantityStepper extends StatelessWidget {
  const QuantityStepper({
    super.key,
    required this.value,
    required this.onChanged,
    this.max = 99,
    this.min = 1,
  });
  final int value;
  final int max;
  final int min;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Moins',
            icon: const Icon(Icons.remove),
            onPressed: value > min ? () => onChanged(value - 1) : null,
          ),
          SizedBox(
            width: 34,
            child: Text('$value',
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontSize: 16, fontWeight: FontWeight.w800)),
          ),
          IconButton(
            tooltip: 'Plus',
            icon: const Icon(Icons.add),
            onPressed: value < max ? () => onChanged(value + 1) : null,
          ),
        ],
      ),
    );
  }
}

/// Taille ou contenance en boutons, quantité et « Ajouter · total ».
class QuickBuyPanel extends ConsumerStatefulWidget {
  const QuickBuyPanel({
    super.key,
    required this.productId,
    required this.basePrice,
    required this.options,
    this.onAdded,
  });

  final String productId;
  final num basePrice;
  final Map<String, dynamic> options;
  final VoidCallback? onAdded;

  @override
  ConsumerState<QuickBuyPanel> createState() => _QuickBuyPanelState();
}

class _QuickBuyPanelState extends ConsumerState<QuickBuyPanel> {
  String? _variantId;
  int _count = 1;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final first = firstAvailableVariant(quickBuyVariants(widget.options),
        basePrice: widget.basePrice);
    _variantId = first?['id']?.toString();
  }

  Map<String, dynamic>? get _selected {
    for (final v in quickBuyVariants(widget.options)) {
      if ('${v['id']}' == _variantId) return v;
    }
    return null;
  }

  num get _unitPrice {
    final v = _selected;
    final p = v == null ? null : num.tryParse('${v['price']}');
    return p ?? widget.basePrice;
  }

  Future<void> _add() async {
    final client = ref.read(supabaseProvider);
    final cart = ref.read(cartRepositoryProvider);
    if (client?.auth.currentUser == null || cart == null) {
      context.push('/auth');
      return;
    }
    final variants = quickBuyVariants(widget.options);
    final messenger = ScaffoldMessenger.of(context);
    if (variants.isNotEmpty && _variantId == null) {
      messenger.showSnackBar(
          const SnackBar(content: Text('Cet article est épuisé.')));
      return;
    }
    final router = GoRouter.of(context);
    setState(() => _busy = true);
    try {
      await cart.addToCart(
        productId: widget.productId,
        quantity: _count,
        variantId: _variantId,
      );
      messenger.showSnackBar(SnackBar(
        content: Text(_count > 1
            ? '$_count articles ajoutés au panier.'
            : 'Ajouté au panier.'),
        // Disparaît seul : ne reste pas affiché sur les autres écrans.
        persist: false,
        action: SnackBarAction(
            label: 'Voir', onPressed: () => router.push('/cart')),
      ));
      widget.onAdded?.call();
    } catch (error) {
      messenger.showSnackBar(
          SnackBar(content: Text(cartErrorMessage(error.toString()))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final variants = quickBuyVariants(widget.options);
    final selected = _selected;
    final available = selected == null
        ? null
        : (selected.containsKey('available')
            ? _num(selected['available']).toInt()
            : null);
    final max = available == null || available <= 0 ? 99 : available.clamp(1, 99);
    return _Section(
      title: variants.isEmpty ? 'Quantité' : 'Choisir la taille',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (variants.isNotEmpty) ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final v in variants)
                  ChoiceChip(
                    label: Text(
                      '${v['name'] ?? ''} · ${amountText(v['price'] ?? widget.basePrice)} F',
                    ),
                    selected: '${v['id']}' == _variantId,
                    onSelected: variantAvailable(v)
                        ? (_) => setState(() {
                              _variantId = '${v['id']}';
                              if (_count > 99) _count = 1;
                            })
                        : null,
                    selectedColor: AppColors.redSoft,
                    labelStyle: TextStyle(
                      fontWeight: '${v['id']}' == _variantId
                          ? FontWeight.w800
                          : FontWeight.w500,
                      color: variantAvailable(v)
                          ? ('${v['id']}' == _variantId
                              ? AppColors.redDark
                              : AppColors.ink)
                          : AppColors.textMuted,
                      decoration: variantAvailable(v)
                          ? null
                          : TextDecoration.lineThrough,
                    ),
                    side: BorderSide(
                      color: '${v['id']}' == _variantId
                          ? AppColors.red
                          : AppColors.border,
                    ),
                    showCheckmark: false,
                  ),
              ],
            ),
            const SizedBox(height: 12),
          ],
          Row(
            children: [
              QuantityStepper(
                value: _count.clamp(1, max),
                max: max,
                onChanged: (v) => setState(() => _count = v),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.red,
                    minimumSize: const Size.fromHeight(46),
                  ),
                  onPressed: _busy ? null : _add,
                  icon: const Icon(Icons.shopping_cart_outlined, size: 20),
                  label: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                        'Ajouter · ${fcfaText(_unitPrice * _count.clamp(1, max))}'),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Suppléments d'un plat : aperçu en boutons, puis le choix complet.
class DishExtrasPanel extends StatelessWidget {
  const DishExtrasPanel({super.key, required this.dish, required this.onChoose});

  final Map<String, dynamic> dish;
  final VoidCallback onChoose;

  @override
  Widget build(BuildContext context) {
    final extras = dishExtras(dish);
    final groups = <String>[];
    for (final e in extras) {
      if (!groups.contains(e.group)) groups.add(e.group);
    }
    return _Section(
      title: 'Choix et suppléments',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final g in groups) ...[
          if (g.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(g,
                  style: const TextStyle(
                      fontSize: 13, color: AppColors.textMuted)),
            ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final e in extras.where((x) => x.group == g).take(8))
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: AppColors.background,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Text(
                    e.delta > 0
                        ? '${e.name} · +${amountText(e.delta)} F'
                        : e.name,
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          ],
          const SizedBox(height: 2),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.red,
                minimumSize: const Size.fromHeight(46),
              ),
              onPressed: onChoose,
              icon: const Icon(Icons.tune, size: 20),
              label: const Text('Choisir et ajouter au panier'),
            ),
          ),
        ],
      ),
    );
  }
}

/// Ingrédients ou notes en ronds.
class IngredientChipsPanel extends StatelessWidget {
  const IngredientChipsPanel(
      {super.key, required this.title, required this.items});

  final String title;
  final List<String> items;

  @override
  Widget build(BuildContext context) {
    const tones = [
      (AppColors.redSoft, AppColors.redDark),
      (AppColors.yellowSoft, AppColors.yellowText),
      (AppColors.greenSoft, AppColors.greenDark),
    ];
    return _Section(
      title: title,
      child: Wrap(
        spacing: 14,
        runSpacing: 10,
        children: [
          for (var i = 0; i < items.length; i++)
            SizedBox(
              width: 70,
              child: Column(
                children: [
                  CircleAvatar(
                    radius: 24,
                    backgroundColor: tones[i % 3].$1,
                    child: Text(
                      items[i].characters.first.toUpperCase(),
                      style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: tones[i % 3].$2),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(items[i],
                      maxLines: 2,
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
