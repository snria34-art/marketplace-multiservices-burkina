import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/repository_providers.dart';
import '../domain/cart_line.dart';
import '../../../core/format/fcfa_text.dart';
import '../../../core/format/error_text.dart';
import '../../catalog/presentation/widgets/kilo_quantity_bar.dart'
    show kiloQuantityLabel, soldByWeightGrams;
import '../../../core/theme/app_colors.dart';
import '../../catalog/presentation/widgets/product_grid.dart' show ProductThumb, firstProductImagePath;

class CartPage extends ConsumerStatefulWidget {
  const CartPage({super.key});

  @override
  ConsumerState<CartPage> createState() => _CartPageState();
}

class _CartPageState extends ConsumerState<CartPage> {
  late Future<Map<String, dynamic>?> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<Map<String, dynamic>?> _load() {
    final repo = ref.read(cartRepositoryProvider);
    if (repo == null) return Future.value(null);
    return repo.activeCart();
  }

  /// Lignes en cours de mise à jour : un appui rapide sur + ou − attend que
  /// le serveur ait répondu, sinon la quantité repart de l'ancienne valeur.
  final Set<String> _busyItems = {};

  Future<void> _changeQuantity(
    Map<String, dynamic> item,
    int quantity,
  ) async {
    final repo = ref.read(cartRepositoryProvider);
    final id = item['id'].toString();
    if (repo == null || _busyItems.contains(id)) return;
    _busyItems.add(id);

    try {
      if (quantity == 0) {
        await repo.remove(item['id'].toString());
      } else {
        await repo.setQuantity(
          cartItemId: item['id'].toString(),
          quantity: quantity,
        );
      }

      if (!mounted) return;
      final reload = _load();
      setState(() => _future = reload);
      await reload.then<void>((_) {}, onError: (_) {});
    } catch (error) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Mise à jour impossible. ${friendlyError(error)}',
          ),
        ),
      );
    } finally {
      _busyItems.remove(id);
    }
  }

  Future<void> _editNote(Map<String, dynamic> item) async {
    final repo = ref.read(cartRepositoryProvider);
    if (repo == null) return;
    final controller = TextEditingController(text: cartLineNote(item) ?? '');
    final note = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Note pour la cuisine'),
        content: TextField(
          controller: controller,
          maxLength: 200,
          maxLines: 3,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Ex. sans piment, sauce à part…'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(d, controller.text), child: const Text('Enregistrer')),
        ],
      ),
    );
    controller.dispose();
    if (note == null) return;
    try {
      await repo.setNote(item['id'].toString(), note);
      if (mounted) setState(() => _future = _load());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Note non enregistrée. ${friendlyError(error)}')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final client = ref.watch(supabaseProvider);
    final signedIn = client?.auth.currentUser != null;

    return FutureBuilder<Map<String, dynamic>?>(
      future: signedIn ? _future : Future.value(null),
      builder: (context, snapshot) {
        final cart = snapshot.data;
        final rawItems = cart?['items'];
        final items = rawItems is List ? rawItems : const [];
        final ready = signedIn && snapshot.connectionState != ConnectionState.waiting && !snapshot.hasError;

        return Scaffold(
          appBar: AppBar(
            title: Text(items.isEmpty ? 'Mon panier' : 'Panier (${items.length})'),
            actions: [
              IconButton(
                tooltip: 'Mes commandes',
                onPressed: () => context.push('/orders'),
                icon: const Icon(Icons.receipt_long_outlined),
              ),
            ],
          ),
          bottomNavigationBar: ready && items.isNotEmpty
              ? _CartBottomBar(
                  total: cartTotal(items),
                  savings: cartSavings(items),
                  count: items.length,
                  onDetails: () => showCartPriceDetails(context, items),
                  onCheckout: () async {
                    await context.push('/checkout/${cart!['id']}');
                    // Au retour (commande passée, refusée ou abandonnée),
                    // on relit le panier actif : jamais l'ancien panier
                    // déjà commandé.
                    if (mounted) setState(() => _future = _load());
                  },
                )
              : null,
          body: !signedIn
              ? Center(
                  child: FilledButton(
                    onPressed: () => context.push('/auth'),
                    child: const Text('Se connecter'),
                  ),
                )
              : snapshot.connectionState == ConnectionState.waiting
                  ? const Center(child: CircularProgressIndicator())
                  : snapshot.hasError
                      ? Center(child: Text(friendlyError(snapshot.error)))
                      : items.isEmpty
                          ? const Center(child: Text('Votre panier est vide.'))
                          : ListView(
                              padding: const EdgeInsets.fromLTRB(10, 8, 10, 16),
                              children: [
                                const _CartInfoStrip(),
                                for (final group in cartShopGroups(items))
                                  _ShopCard(
                                    group: group,
                                    lineBuilder: _line,
                                  ),
                              ],
                            ),
        );
      },
    );
  }

  /// Une ligne d'article : photo, nom, taille, prix, quantité.
  Widget _line(Map<String, dynamic> item) {
    final product = item['products'] is Map
        ? Map<String, dynamic>.from(item['products'] as Map)
        : const <String, dynamic>{};
    final quantity = int.tryParse(item['quantity']?.toString() ?? '') ?? 1;
    // Viande, poisson, fruits, légumes : quantité en kilos.
    final kiloGrams = item['product_variants'] is Map ? null : soldByWeightGrams(product);
    final quantityText = kiloGrams == null ? '$quantity' : kiloQuantityLabel(quantity, kiloGrams);
    final unit = cartLineUnitPrice(item);
    final compare = cartLineComparePrice(item);
    final percent = cartLineDiscountPercent(item);
    final variant = item['product_variants'] is Map ? '${(item['product_variants'] as Map)['name']}' : null;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => context.push('/product/${item['product_id']}'),
            child: Stack(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: ProductThumb(
                    productId: item['product_id']?.toString(),
                    imagePath: firstProductImagePath(product),
                    fallback: Icons.shopping_bag_outlined,
                    size: 86,
                  ),
                ),
                if (percent != null)
                  Positioned(
                    left: 0,
                    top: 0,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                      decoration: const BoxDecoration(
                        color: AppColors.ink,
                        borderRadius: BorderRadius.only(
                          topLeft: Radius.circular(8),
                          bottomRight: Radius.circular(6),
                        ),
                      ),
                      child: Text('-$percent %',
                          style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  product['name']?.toString() ?? 'Produit',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: AppColors.textMuted),
                ),
                if (variant != null)
                  Container(
                    margin: const EdgeInsets.only(top: 4),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                    decoration: BoxDecoration(
                      color: AppColors.background,
                      border: Border.all(color: AppColors.border),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(variant, style: const TextStyle(fontSize: 13)),
                  ),
                if (cartLineChoices(item).isNotEmpty)
                  Text('🍽️ ${cartLineChoices(item)}', maxLines: 2, overflow: TextOverflow.ellipsis),
                if (cartLineNote(item) != null)
                  Text('📝 ${cartLineNote(item)}', style: const TextStyle(fontStyle: FontStyle.italic)),
                if (compare != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      fcfaText(compare),
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.textMuted,
                        decoration: TextDecoration.lineThrough,
                      ),
                    ),
                  ),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        kiloGrams != null ? fcfaText(unit * quantity) : fcfaText(unit),
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: compare != null ? AppColors.red : AppColors.ink,
                        ),
                      ),
                    ),
                    _Stepper(
                      text: quantityText,
                      onRemove: () => _changeQuantity(item, 0),
                      onMinus: () => _changeQuantity(item, quantity - 1),
                      onPlus: () => _changeQuantity(item, quantity + 1),
                    ),
                  ],
                ),
                if (cartLinePriceUpdated(item))
                  Text(
                    'Prix mis à jour (avant : ${fcfaText(item['unit_price'])})',
                    style: const TextStyle(fontSize: 12, color: AppColors.warning),
                  ),
                if (cartLineIsRestaurant(item))
                  TextButton.icon(
                    style: TextButton.styleFrom(padding: EdgeInsets.zero, visualDensity: VisualDensity.compact),
                    onPressed: () => _editNote(item),
                    icon: const Icon(Icons.edit_note, size: 18),
                    label: Text(cartLineNote(item) == null ? 'Ajouter une note pour la cuisine' : 'Modifier la note'),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CartInfoStrip extends StatelessWidget {
  const _CartInfoStrip();

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(color: AppColors.greenSoft, borderRadius: BorderRadius.circular(10)),
        child: const Row(children: [
          Icon(Icons.local_shipping_outlined, color: AppColors.green, size: 20),
          SizedBox(width: 8),
          Expanded(
            child: Text('Livraison, prix de gros et coupon : total exact à l’étape suivante.',
                style: TextStyle(fontSize: 13)),
          ),
        ]),
      );
}

class _ShopCard extends StatelessWidget {
  const _ShopCard({required this.group, required this.lineBuilder});

  final CartShopGroup group;
  final Widget Function(Map<String, dynamic>) lineBuilder;

  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(bottom: 10),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InkWell(
                onTap: group.shopId == null ? null : () => context.push('/boutique/${group.shopId}'),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(children: [
                    const Icon(Icons.storefront_outlined, size: 20),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(group.shopName,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                    ),
                    const Icon(Icons.chevron_right, size: 20),
                  ]),
                ),
              ),
              for (var i = 0; i < group.items.length; i++) ...[
                if (i > 0) const Divider(height: 1),
                lineBuilder(group.items[i]),
              ],
            ],
          ),
        ),
      );
}

class _Stepper extends StatelessWidget {
  const _Stepper({required this.text, required this.onRemove, required this.onMinus, required this.onPlus});

  final String text;
  final VoidCallback onRemove;
  final VoidCallback onMinus;
  final VoidCallback onPlus;

  @override
  Widget build(BuildContext context) {
    Widget box(Widget child, VoidCallback? onTap, String tip) => Tooltip(
          message: tip,
          child: InkWell(
            onTap: onTap,
            child: SizedBox(width: 32, height: 30, child: Center(child: child)),
          ),
        );
    return Row(mainAxisSize: MainAxisSize.min, children: [
      box(const Icon(Icons.delete_outline, size: 20), onRemove, 'Retirer du panier'),
      const SizedBox(width: 4),
      Container(
        decoration: BoxDecoration(
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          box(const Icon(Icons.remove, size: 18), onMinus, 'Moins'),
          Container(
            constraints: const BoxConstraints(minWidth: 30),
            padding: const EdgeInsets.symmetric(horizontal: 4),
            decoration: const BoxDecoration(
              border: Border.symmetric(vertical: BorderSide(color: AppColors.border)),
            ),
            child: Text(text, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
          box(const Icon(Icons.add, size: 18), onPlus, 'Plus'),
        ]),
      ),
    ]);
  }
}

class _CartBottomBar extends StatelessWidget {
  const _CartBottomBar({
    required this.total,
    required this.savings,
    required this.count,
    required this.onDetails,
    required this.onCheckout,
  });

  final num total;
  final num savings;
  final int count;
  final VoidCallback onDetails;
  final VoidCallback onCheckout;

  @override
  Widget build(BuildContext context) => Material(
        elevation: 8,
        color: Colors.white,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
            child: Row(children: [
              InkWell(
                key: const Key('cart-price-details'),
                onTap: onDetails,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(fcfaText(total),
                        style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: AppColors.red)),
                    Row(mainAxisSize: MainAxisSize.min, children: [
                      Text(
                        savings > 0 ? 'Économie ${fcfaText(savings)}' : 'Détail du prix',
                        style: const TextStyle(fontSize: 12, color: AppColors.red),
                      ),
                      const Icon(Icons.keyboard_arrow_up, size: 16, color: AppColors.red),
                    ]),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  key: const Key('cart-checkout'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.ink,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: onCheckout,
                  child: Text('Commander ($count)',
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                ),
              ),
            ]),
          ),
        ),
      );
}

/// Feuille « Détail du prix » : prix normal, promotions, total estimé.
Future<void> showCartPriceDetails(BuildContext context, List items) {
  final total = cartTotal(items);
  final savings = cartSavings(items);
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheet) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Détail du prix',
                textAlign: TextAlign.center,
                style: Theme.of(sheet).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            Text('Panier (${items.length})', style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            SizedBox(
              height: 72,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final raw in items)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: ProductThumb(
                          productId: (raw as Map)['product_id']?.toString(),
                          imagePath: raw['products'] is Map
                              ? firstProductImagePath(Map<String, dynamic>.from(raw['products'] as Map))
                              : null,
                          fallback: Icons.shopping_bag_outlined,
                          size: 72,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            _DetailRow('Prix normal', fcfaText(total + savings), big: true),
            if (savings > 0) _DetailRow('Promotions', fcfaText(-savings), red: true),
            const _DetailRow('Coupon et livraison', 'à l’étape suivante'),
            const Divider(height: 22),
            _DetailRow('Total estimé', fcfaText(total), big: true),
            const SizedBox(height: 8),
            const Text(
              'Le total exact (prix de gros, coupon, livraison) s’affiche avant de payer.',
              style: TextStyle(color: AppColors.textMuted, fontSize: 13),
            ),
          ],
        ),
      ),
    ),
  );
}

class _DetailRow extends StatelessWidget {
  const _DetailRow(this.label, this.value, {this.big = false, this.red = false});

  final String label;
  final String value;
  final bool big;
  final bool red;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(children: [
          Expanded(
            child: Text(label,
                style: TextStyle(fontWeight: big ? FontWeight.w800 : FontWeight.w500, fontSize: big ? 17 : 15)),
          ),
          Text(
            value,
            style: TextStyle(
              fontWeight: big || red ? FontWeight.w800 : FontWeight.w500,
              fontSize: big ? 19 : 15,
              color: red ? AppColors.red : (value.startsWith('à ') ? AppColors.textMuted : AppColors.ink),
            ),
          ),
        ]),
      );
}
