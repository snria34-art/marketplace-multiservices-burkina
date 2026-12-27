import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/format/fcfa_text.dart';
import '../../../../core/format/weight_text.dart';
import '../../../../core/providers/repository_providers.dart';
import '../../../../core/theme/app_colors.dart';
import 'product_grid.dart' show cartErrorMessage;

// ---------------------------------------------------------------------------
// Viande, poisson, fruits et légumes vendus au poids : prix au kilo et choix
// de la quantité en kg.
// Le vendeur indique le poids exact du morceau (products.weight_grams) ;
// le client choisit un nombre de morceaux, affiché en kilos.
// ---------------------------------------------------------------------------

/// Catégories de viande et poisson vendus au poids (boucherie, volaille,
/// poissonnerie).
const meatCategorySlugs = {
  'epicerie-et-alimentation--viandes-et-poissons',
  'agriculture-elevage-et-peche--volaille',
  'agriculture-elevage-et-peche--peche',
};

/// Bétail (moutons, chèvres, bœufs) : poids exact demandé au vendeur, mais
/// vendu à la tête, pas au kilo.
const _soldPerHeadCategorySlugs = {'agriculture-elevage-et-peche--betail'};

Map? _categoryRow(Map<String, dynamic> p) {
  final c = p['categories'];
  final row = c is List ? (c.isEmpty ? null : c.first) : c;
  return row is Map ? row : null;
}

/// Slug de la catégorie d'un article (jointure `categories(slug,name)`).
String? productCategorySlug(Map<String, dynamic> p) =>
    _categoryRow(p)?['slug']?.toString();

/// Article de viande ou de poisson vendu au poids.
bool isMeatProduct(Map<String, dynamic> p) =>
    meatCategorySlugs.contains(productCategorySlug(p));

/// Article vendu au kilo : viande, poisson, volaille, et toute catégorie à
/// poids exact (fruits, légumes…), sauf le bétail vendu à la tête.
/// Lit `categories(slug,weight_must_be_exact)`.
bool isSoldByWeight(Map<String, dynamic> p) {
  final slug = productCategorySlug(p);
  if (_soldPerHeadCategorySlugs.contains(slug)) return false;
  return meatCategorySlugs.contains(slug) ||
      _categoryRow(p)?['weight_must_be_exact'] == true;
}

/// Poids d'une part en grammes pour une ligne vendue au kilo, sinon null.
/// [p] est l'article joint (`products(weight_grams,categories(...))`).
int? soldByWeightGrams(Map<String, dynamic> p) {
  if (!isSoldByWeight(p)) return null;
  final g = int.tryParse('${p['weight_grams']}');
  return g != null && g > 0 ? g : null;
}

/// Prix au kilo d'un morceau : prix × 1000 / poids en grammes (arrondi).
/// null sans poids ou sans prix.
num? pricePerKg(Object? price, Object? weightGrams) {
  final g = num.tryParse('${weightGrams ?? ''}') ?? 0;
  final p = num.tryParse('${price ?? ''}') ?? 0;
  if (g <= 0 || p <= 0) return null;
  return (p * 1000 / g).round();
}

/// « 1 kg », « 1,5 kg », « 500 g » pour [count] morceaux de [weightGrams].
String kiloQuantityLabel(int count, int weightGrams) =>
    formatWeight(count * weightGrams);

class KiloQuantityBar extends ConsumerStatefulWidget {
  const KiloQuantityBar({
    super.key,
    required this.productId,
    required this.price,
    required this.weightGrams,
    this.unitWord = 'morceau',
    this.onAdded,
  });

  final String productId;
  final num price;
  final int weightGrams;

  /// « morceau » (viande, poisson) ou « lot » (fruits, légumes).
  final String unitWord;
  final VoidCallback? onAdded;

  @override
  ConsumerState<KiloQuantityBar> createState() => _KiloQuantityBarState();
}

class _KiloQuantityBarState extends ConsumerState<KiloQuantityBar> {
  int _count = 1;
  bool _busy = false;

  Future<void> _add() async {
    final client = ref.read(supabaseProvider);
    final cart = ref.read(cartRepositoryProvider);
    if (client?.auth.currentUser == null || cart == null) {
      context.push('/auth');
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await cart.addToCart(productId: widget.productId, quantity: _count);
      messenger.showSnackBar(SnackBar(
        content: Text(
            '${kiloQuantityLabel(_count, widget.weightGrams)} ajouté au panier.'),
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
    final perKg = pricePerKg(widget.price, widget.weightGrams);
    final total = widget.price * _count;
    return Container(
      color: Colors.white,
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.scale_outlined, size: 20, color: AppColors.green),
              const SizedBox(width: 6),
              const Text('Prix au kg',
                  style: TextStyle(fontWeight: FontWeight.w700)),
              const Spacer(),
              if (perKg != null)
                Text('${amountText(perKg)} F / kg',
                    style: const TextStyle(
                        color: AppColors.red,
                        fontSize: 18,
                        fontWeight: FontWeight.w900)),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            'Vendu par ${widget.unitWord} de ${formatWeight(widget.weightGrams)} '
            '(${fcfaText(widget.price)} le ${widget.unitWord}).',
            style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Container(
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
                      onPressed: _count > 1
                          ? () => setState(() => _count--)
                          : null,
                    ),
                    SizedBox(
                      width: 64,
                      child: Text(
                        kiloQuantityLabel(_count, widget.weightGrams),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w800),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Plus',
                      icon: const Icon(Icons.add),
                      onPressed: _count < 99
                          ? () => setState(() => _count++)
                          : null,
                    ),
                  ],
                ),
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
                    child: Text('Ajouter · ${fcfaText(total)}'),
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
