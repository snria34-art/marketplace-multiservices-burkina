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

    return Scaffold(
      appBar: AppBar(
        title: const Text('Mon panier'),
        actions: [
          IconButton(
            tooltip: 'Mes commandes',
            onPressed: () => context.push('/orders'),
            icon: const Icon(Icons.receipt_long_outlined),
          ),
        ],
      ),
      body: !signedIn
          ? Center(
              child: FilledButton(
                onPressed: () => context.push('/auth'),
                child: const Text('Se connecter'),
              ),
            )
          : FutureBuilder<Map<String, dynamic>?>(
              future: _future,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }

                if (snapshot.hasError) {
                  return Center(
                    child: Text(
                      friendlyError(snapshot.error),
                    ),
                  );
                }

                final cart = snapshot.data;
                final rawItems = cart?['items'];
                final items = rawItems is List ? rawItems : const [];

                if (items.isEmpty) {
                  return const Center(
                    child: Text('Votre panier est vide.'),
                  );
                }

                return ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: items.length + 2,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, index) {
                    if (index == items.length) {
                      return ListTile(
                        title: const Text('Sous-total'),
                        subtitle: const Text(
                          'Prix actuels. Livraison, prix de gros, promotions et réductions : '
                          'total exact à l’étape suivante.',
                        ),
                        trailing: Text(
                          fcfaText(cartTotal(items)),
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      );
                    }

                    if (index == items.length + 1) {
                      return FilledButton.icon(
                        onPressed: () async {
                          await context.push('/checkout/${cart!['id']}');
                          // Au retour (commande passée, refusée ou abandonnée),
                          // on relit le panier actif : jamais l'ancien panier
                          // déjà commandé.
                          if (mounted) setState(() => _future = _load());
                        },
                        icon: const Icon(Icons.lock_outline),
                        label: const Text('Choisir la livraison et payer'),
                      );
                    }

                    final item =
                        Map<String, dynamic>.from(items[index] as Map);
                    final product = item['products'] is Map
                        ? Map<String, dynamic>.from(item['products'] as Map)
                        : const <String, dynamic>{};
                    final quantity =
                        int.tryParse(item['quantity']?.toString() ?? '') ?? 1;
                    // Viande, poisson, fruits, légumes : quantité en kilos.
                    final kiloGrams = item['product_variants'] is Map
                        ? null
                        : soldByWeightGrams(product);
                    final quantityText = kiloGrams == null
                        ? '$quantity'
                        : kiloQuantityLabel(quantity, kiloGrams);

                    return Card(
                      child: ListTile(
                        title: Text(
                          product['name']?.toString() ?? 'Produit',
                        ),
                        isThreeLine: cartLineIsRestaurant(item),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (item['product_variants'] is Map)
                              Text('${(item['product_variants'] as Map)['name']}'),
                            if (cartLineChoices(item).isNotEmpty)
                              Text('🍽️ ${cartLineChoices(item)}',
                                  maxLines: 2, overflow: TextOverflow.ellipsis),
                            if (cartLineNote(item) != null)
                              Text('📝 ${cartLineNote(item)}',
                                  style: const TextStyle(fontStyle: FontStyle.italic)),
                            Text(
                                kiloGrams != null
                                    ? '$quantityText · ${fcfaText(cartLineUnitPrice(item) * quantity)}'
                                    : quantity > 1
                                    ? '${fcfaText(cartLineUnitPrice(item))} × $quantity = '
                                        '${fcfaText(cartLineUnitPrice(item) * quantity)}'
                                    : fcfaText(cartLineUnitPrice(item)),
                                style: const TextStyle(fontWeight: FontWeight.w600)),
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
                        trailing: SizedBox(
                          width: kiloGrams == null ? 176 : 200,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              IconButton(
                                tooltip: 'Retirer du panier',
                                onPressed: () => _changeQuantity(item, 0),
                                icon: const Icon(Icons.delete_outline),
                              ),
                              IconButton(
                                onPressed: () =>
                                    _changeQuantity(item, quantity - 1),
                                icon: const Icon(Icons.remove),
                              ),
                              Text(quantityText),
                              IconButton(
                                onPressed: () =>
                                    _changeQuantity(item, quantity + 1),
                                icon: const Icon(Icons.add),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
    );
  }
}
