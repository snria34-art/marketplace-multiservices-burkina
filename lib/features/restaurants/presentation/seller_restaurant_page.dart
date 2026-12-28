import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/repository_providers.dart';
import 'option_editor.dart';

import 'restaurants_page.dart' show restaurantRepositoryProvider;
import '../../../core/theme/app_colors.dart';
import '../../../core/format/fcfa_text.dart';
import '../../../core/format/error_text.dart';
import '../../seller/presentation/seller_products_page.dart' show sellerProductStatusLabel;

/// Espace restaurant du vendeur : restaurant, menus, plats et ingrédients.
/// Chaque plat est un produit de la boutique (prix, photos, description) ;
/// les ingrédients sont des choix proposés au client à la commande.
class SellerRestaurantPage extends ConsumerStatefulWidget {
  const SellerRestaurantPage({super.key});

  @override
  ConsumerState<SellerRestaurantPage> createState() =>
      _SellerRestaurantPageState();
}

class _SellerRestaurantPageState extends ConsumerState<SellerRestaurantPage> {
  late Future<Map<String, dynamic>> _future = _load();
  bool _busy = false;

  Future<Map<String, dynamic>> _load() async {
    final repo = ref.read(restaurantRepositoryProvider);
    if (repo == null) return const {};
    return repo.overview();
  }

  void _reload() => setState(() => _future = _load());

  List<Map<String, dynamic>> _list(Object? raw) => raw is List
      ? raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
      : const [];

  Future<void> _run(Future<void> Function() action, String done) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await action();
      messenger.showSnackBar(SnackBar(content: Text(done)));
      _reload();
    } catch (error) {
      final text = error.toString();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            text.contains('product_not_in_restaurant_shop')
                ? 'Ce produit n’appartient pas à la boutique du restaurant.'
                : friendlyError(error),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _ask(String title, String label, {String initial = ''}) {
    final controller = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(labelText: label),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('Valider'),
          ),
        ],
      ),
    );
  }

  Future<void> _createRestaurant(List<Map<String, dynamic>> shops) async {
    if (shops.isEmpty) return;
    String shopId = shops.first['id'].toString();
    int minutes = 30;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: const Text('Créer mon restaurant'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: shopId,
                decoration: const InputDecoration(labelText: 'Boutique'),
                items: [
                  for (final shop in shops)
                    DropdownMenuItem(
                      value: shop['id'].toString(),
                      child: Text(shop['name']?.toString() ?? 'Boutique'),
                    ),
                ],
                onChanged: (v) => setLocal(() => shopId = v ?? shopId),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(
                initialValue: minutes,
                decoration:
                    const InputDecoration(labelText: 'Temps de préparation'),
                items: [
                  for (final m in const [15, 20, 30, 45, 60, 90])
                    DropdownMenuItem(value: m, child: Text('$m minutes')),
                ],
                onChanged: (v) => setLocal(() => minutes = v ?? minutes),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Annuler'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Créer'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    await _run(
      () => ref.read(restaurantRepositoryProvider)!.saveRestaurant(
            shopId: shopId,
            preparationMinutes: minutes,
          ),
      'Restaurant créé. Ajoutez maintenant un menu.',
    );
  }

  Future<void> _addMenu() async {
    final name = await _ask('Nouveau menu', 'Nom (ex. Plats du jour)');
    if (name == null || name.isEmpty) return;
    await _run(
      () => ref.read(restaurantRepositoryProvider)!.saveMenu(name: name),
      'Menu créé.',
    );
  }

  Future<void> _addDish(String menuId, List<Map<String, dynamic>> products) async {
    if (products.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Créez d’abord le plat comme produit (photo, prix, description) '
            'dans Mes produits, puis revenez ici.',
          ),
        ),
      );
      return;
    }
    final productId = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                'Quel produit est ce plat ?',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
            ),
            for (final p in products)
              ListTile(
                title: Text(p['name']?.toString() ?? ''),
                subtitle: Text('${fcfaText(p['price'])} · ${sellerProductStatusLabel(p['status'])}'),
                onTap: () => Navigator.pop(sheetContext, p['id'].toString()),
              ),
          ],
        ),
      ),
    );
    if (productId == null) return;
    await _run(
      () => ref
          .read(restaurantRepositoryProvider)!
          .addDish(menuId: menuId, productId: productId),
      'Plat ajouté au menu.',
    );
  }

  Future<void> _editGroup(String menuItemId, [Map<String, dynamic>? group]) async {
    final saved = await showOptionGroupEditor(context, ref, menuItemId: menuItemId, group: group);
    if (saved && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Choix enregistré.')));
      _reload();
    }
  }

  Future<void> _removeGroup(Map<String, dynamic> group) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Retirer ce groupe ?'),
        content: Text('« ${group['name'] ?? ''} » et tous ses choix ne seront plus proposés aux clients pour ce plat.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Retirer')),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    await _run(
      () => ref.read(restaurantRepositoryProvider)!.removeIngredientGroup(group['id'].toString()),
      'Groupe retiré.',
    );
  }

  Future<void> _editHours(Map<String, dynamic> restaurant) async {
    TimeOfDay? opens = parseHm(restaurant['opens_at']?.toString());
    TimeOfDay? closes = parseHm(restaurant['closes_at']?.toString());
    final closed = <int>{
      for (final d in (restaurant['closed_days'] as List? ?? const [])) int.tryParse('$d') ?? -1,
    };
    String? error;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setD) => AlertDialog(
          title: const Text('Horaires d’ouverture'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('En dehors de ces heures, les clients ne peuvent pas commander.'),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () async {
                      final t = await showTimePicker(context: d, initialTime: opens ?? const TimeOfDay(hour: 8, minute: 0));
                      if (t != null) {
                        setD(() {
                          opens = t;
                          error = null;
                        });
                      }
                    },
                    child: Text('Ouvre ${opens == null ? '--:--' : formatHm(opens!)}'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () async {
                      final t = await showTimePicker(context: d, initialTime: closes ?? const TimeOfDay(hour: 22, minute: 0));
                      if (t != null) {
                        setD(() {
                          closes = t;
                          error = null;
                        });
                      }
                    },
                    child: Text('Ferme ${closes == null ? '--:--' : formatHm(closes!)}'),
                  ),
                ),
              ]),
              TextButton(
                onPressed: () => setD(() {
                  opens = null;
                  closes = null;
                  error = null;
                }),
                child: const Text('Ouvert toute la journée'),
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(error!, style: TextStyle(color: Theme.of(d).colorScheme.error)),
                ),
              const Text('Jours de fermeture :'),
              Wrap(spacing: 4, children: [
                for (var i = 0; i < 7; i++)
                  FilterChip(
                    label: Text(weekdayShort[i]),
                    selected: closed.contains(i),
                    onSelected: (v) => setD(() => v ? closed.add(i) : closed.remove(i)),
                  ),
              ]),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('Annuler')),
            FilledButton(
              onPressed: () {
                if ((opens == null) != (closes == null)) {
                  setD(() => error = 'Choisissez l’heure d’ouverture et l’heure de fermeture, '
                      'ou « Ouvert toute la journée ».');
                  return;
                }
                Navigator.pop(d, true);
              },
              child: const Text('Enregistrer'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    await _run(
      () => client.rpc('seller_set_restaurant_hours', params: {
        'p_opens_at': opens == null ? null : '${formatHm(opens!)}:00',
        'p_closes_at': closes == null ? null : '${formatHm(closes!)}:00',
        'p_closed_days': (closed.where((d) => d >= 0 && d <= 6).toList()..sort()),
      }),
      'Horaires enregistrés.',
    );
  }

  Future<void> _editDishOfDay(Map<String, dynamic> item) async {
    final on = item['is_dish_of_day'] == true;
    final controller = TextEditingController(text: item['daily_limit']?.toString() ?? '');
    final result = await showDialog<(bool, int?)>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Plat du jour : ${item['name']}'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Mis en avant sur l’accueil. Indiquez combien de portions vous préparez '
              'aujourd’hui (vide = sans limite).'),
          TextField(
            controller: controller,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Portions par jour'),
          ),
          if (item['sold_today'] != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('Déjà vendues aujourd’hui : ${item['sold_today']}'),
            ),
        ]),
        actions: [
          if (on)
            TextButton(onPressed: () => Navigator.pop(d, (false, null)), child: const Text('Retirer')),
          FilledButton(
            onPressed: () => Navigator.pop(d, (true, int.tryParse(controller.text.trim()))),
            child: const Text('Mettre en plat du jour'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (result == null) return;
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    final limit = result.$2;
    await _run(
      () => client.rpc('seller_set_dish_of_day', params: {
        'p_menu_item_id': item['id'],
        'p_on': result.$1,
        'p_daily_limit': limit == null || limit < 1 ? null : limit.clamp(1, 1000),
      }),
      result.$1 ? 'Plat du jour activé.' : 'Plat du jour retiré.',
    );
  }

  Future<void> _editSettings(Map<String, dynamic> restaurant) async {
    int minutes = int.tryParse('${restaurant['preparation_time_min']}') ?? 30;
    bool delivery = restaurant['delivery_available'] != false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setD) => AlertDialog(
          title: const Text('Réglages du restaurant'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            DropdownButtonFormField<int>(
              initialValue: const [10, 15, 20, 30, 45, 60, 90, 120].contains(minutes) ? minutes : 30,
              decoration: const InputDecoration(labelText: 'Temps de préparation'),
              items: [
                for (final m in const [10, 15, 20, 30, 45, 60, 90, 120])
                  DropdownMenuItem(value: m, child: Text('$m minutes')),
              ],
              onChanged: (v) => setD(() => minutes = v ?? minutes),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Livraison possible'),
              subtitle: const Text('Sinon : à emporter uniquement'),
              value: delivery,
              onChanged: (v) => setD(() => delivery = v),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('Annuler')),
            FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Enregistrer')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    await _run(
      () => client.rpc('seller_save_restaurant', params: {
        'p_shop_id': restaurant['shop_id'],
        'p_preparation_time_min': minutes,
        'p_delivery_available': delivery,
        if (restaurant['restaurant_type'] != null) 'p_restaurant_type': restaurant['restaurant_type'],
      }),
      'Réglages enregistrés.',
    );
  }

  Future<void> _setDishActive(Map<String, dynamic> menu, Map<String, dynamic> item, bool active) async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    await _run(
      () => client.rpc('seller_save_menu_item', params: {
        'p_menu_id': menu['id'],
        'p_product_id': item['product_id'],
        'p_item_id': item['id'],
        'p_active': active,
      }),
      active ? 'Plat remis en vente (prix mis à jour depuis le produit).' : 'Plat retiré de la vente.',
    );
  }

  Widget _settingsCard(Map<String, dynamic> restaurant) {
    return Card(
      child: Column(children: [
        ListTile(
          leading: const Icon(Icons.timer_outlined),
          title: Text('Préparation : ${restaurant['preparation_time_min'] ?? 30} min'),
          subtitle: Text(restaurant['delivery_available'] == false
              ? 'À emporter uniquement'
              : 'Livraison possible · le client peut programmer l’heure'),
          trailing: const Icon(Icons.edit_outlined),
          onTap: _busy ? null : () => _editSettings(restaurant),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.all(8),
          child: Wrap(spacing: 8, runSpacing: 8, children: [
            ActionChip(
              avatar: const Icon(Icons.receipt_long, size: 18),
              label: const Text('Commandes en cuisine'),
              onPressed: () => context.push('/seller/orders'),
            ),
            ActionChip(
              avatar: const Icon(Icons.pause_circle_outline, size: 18),
              label: const Text('Pause / congés'),
              onPressed: () => context.push('/seller/vacances'),
            ),
            ActionChip(
              avatar: const Icon(Icons.add_a_photo_outlined, size: 18),
              label: const Text('Mes produits (photo, prix du plat)'),
              onPressed: () => context.push('/seller/products'),
            ),
          ]),
        ),
      ]),
    );
  }

  /// Un plat : ses groupes d'ingrédients affichés en cases avec photo, nom et
  /// prix fixé par le restaurant. Appui sur une case = modifier ; case « + »
  /// = ajouter.
  Widget _dishSection(Map<String, dynamic> menu, Map<String, dynamic> item) {
    final active = item['active'] != false;
    final groups = _list(item['groups']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [
          Expanded(
            child: Text(
              '${item['name']} · ${fcfaText(item['price'])}',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: active ? null : Colors.black38,
                decoration: active ? null : TextDecoration.lineThrough,
              ),
            ),
          ),
          Switch(value: active, onChanged: _busy ? null : (v) => _setDishActive(menu, item, v)),
        ]),
        Wrap(spacing: 6, children: [
          ActionChip(
            avatar: Icon(item['is_dish_of_day'] == true ? Icons.star : Icons.star_border, size: 18),
            label: Text(dishOfDayLabel(item)),
            onPressed: _busy ? null : () => _editDishOfDay(item),
          ),
          if (item['sold_today'] != null && '${item['sold_today']}' != '0')
            Chip(label: Text('Vendus aujourd’hui : ${item['sold_today']}')),
        ]),
        for (final group in groups) ...[
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: Text.rich(TextSpan(children: [
                TextSpan(text: '${group['name']}  ', style: const TextStyle(fontWeight: FontWeight.w700)),
                TextSpan(
                  text: selectionBadge('${group['selection_type']}', int.tryParse('${group['min']}') ?? 0,
                      int.tryParse('${group['max']}') ?? 1),
                  style: const TextStyle(color: AppColors.red, fontSize: 12),
                ),
              ])),
            ),
            IconButton(
              tooltip: 'Modifier',
              visualDensity: VisualDensity.compact,
              onPressed: _busy ? null : () => _editGroup(item['id'].toString(), group),
              icon: const Icon(Icons.edit_outlined, size: 20),
            ),
            IconButton(
              tooltip: 'Retirer ce groupe',
              visualDensity: VisualDensity.compact,
              onPressed: _busy ? null : () => _removeGroup(group),
              icon: const Icon(Icons.delete_outline, size: 20),
            ),
          ]),
          SizedBox(
            height: 112,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final option in _list(group['options']))
                  IngredientTile(
                    name: '${option['name']}',
                    price: num.tryParse('${option['price_delta']}') ?? 0,
                    imageUrl: option['image_url']?.toString(),
                    soldOut: option['sold_out'] == true,
                    onTap: _busy ? null : () => _editGroup(item['id'].toString(), group),
                  ),
                IngredientTile.add(
                  onTap: _busy ? null : () => _editGroup(item['id'].toString(), group),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 6),
        OutlinedButton.icon(
          onPressed: _busy ? null : () => _editGroup(item['id'].toString()),
          icon: const Icon(Icons.add_photo_alternate_outlined),
          label: const Text('Ajouter des ingrédients / suppléments (avec photos)'),
        ),
      ],
    );
  }

  /// « Plus de poisson aujourd'hui » : épuisé dans tous les plats.
  Future<void> _setSoldOut(String name, bool soldOut) async {
    await _run(
      () async {
        await ref.read(supabaseProvider)!.rpc('seller_set_ingredient_sold_out',
            params: {'p_name': name, 'p_sold_out': soldOut});
      },
      soldOut ? '« $name » épuisé dans tous vos plats.' : '« $name » de nouveau disponible.',
    );
  }

  Widget _soldOutCard(List<Map<String, dynamic>> menus) {
    final byName = <String, bool>{};
    for (final menu in menus) {
      for (final item in _list(menu['items'])) {
        for (final group in _list(item['groups'])) {
          for (final o in _list(group['options'])) {
            final name = '${o['name']}';
            byName[name] = (byName[name] ?? false) || o['sold_out'] == true;
          }
        }
      }
    }
    if (byName.isEmpty) return const SizedBox.shrink();
    final names = byName.keys.toList()..sort();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Épuisé aujourd’hui ?', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            const Text('Touchez un ingrédient fini : il devient « Épuisé » dans tous vos plats.',
                style: TextStyle(color: Colors.black54)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final n in names)
                  FilterChip(
                    avatar: Text(foodEmoji(n)),
                    label: Text(byName[n]! ? '$n · épuisé' : n),
                    selected: byName[n]!,
                    selectedColor: AppColors.redSoft,
                    onSelected: _busy ? null : (v) => _setSoldOut(n, v),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Mon restaurant')),
      body: FutureBuilder<Map<String, dynamic>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting &&
              snapshot.data == null) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: TextButton(onPressed: _reload, child: const Text('Réessayer')),
            );
          }
          final data = snapshot.data ?? const {};
          final restaurant = data['restaurant'];
          final shops = _list(data['shops']);
          final products = _list(data['products']);
          final menus = _list(data['menus']);

          if (restaurant == null) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'Vous vendez des repas ? Créez votre restaurant : vos '
                      'clients pourront commander un plat, choisir les '
                      'ingrédients et l’heure de livraison.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: _busy || shops.isEmpty
                          ? null
                          : () => _createRestaurant(shops),
                      icon: const Icon(Icons.restaurant_menu),
                      label: const Text('Créer mon restaurant'),
                    ),
                  ],
                ),
              ),
            );
          }

          return RefreshIndicator(
            onRefresh: () async => _reload(),
            child: ListView(
              padding: const EdgeInsets.all(12),
              children: [
                _settingsCard(Map<String, dynamic>.from(restaurant)),
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.schedule),
                    title: Text(hoursSummary(Map<String, dynamic>.from(restaurant))),
                    subtitle: const Text('Fermé = les clients ne peuvent pas commander.'),
                    trailing: const Icon(Icons.edit_outlined),
                    onTap: _busy ? null : () => _editHours(Map<String, dynamic>.from(restaurant)),
                  ),
                ),
                _soldOutCard(menus),
                for (final menu in menus)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            menu['name']?.toString() ?? 'Menu',
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          for (final item in _list(menu['items'])) ...[
                            const Divider(),
                            _dishSection(menu, item),
                          ],
                          const SizedBox(height: 8),
                          OutlinedButton.icon(
                            onPressed: _busy
                                ? null
                                : () => _addDish(menu['id'].toString(), products),
                            icon: const Icon(Icons.add),
                            label: const Text('Ajouter un plat'),
                          ),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: _busy ? null : _addMenu,
                  icon: const Icon(Icons.menu_book_outlined),
                  label: const Text('Nouveau menu'),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}


const weekdayShort = ['Dim', 'Lun', 'Mar', 'Mer', 'Jeu', 'Ven', 'Sam'];

TimeOfDay? parseHm(String? raw) {
  if (raw == null) return null;
  final m = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch(raw.trim());
  if (m == null) return null;
  return TimeOfDay(hour: int.parse(m.group(1)!), minute: int.parse(m.group(2)!));
}

String formatHm(TimeOfDay t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

String hoursSummary(Map<String, dynamic> restaurant) {
  final o = parseHm(restaurant['opens_at']?.toString());
  final c = parseHm(restaurant['closes_at']?.toString());
  final days = [
    for (final d in (restaurant['closed_days'] as List? ?? const []))
      if ((int.tryParse('$d') ?? -1) >= 0 && (int.tryParse('$d') ?? 7) <= 6) weekdayShort[int.parse('$d')],
  ];
  final hours = o == null || c == null ? 'Ouvert toute la journée' : 'Ouvert de ${formatHm(o)} à ${formatHm(c)}';
  return days.isEmpty ? hours : '$hours · fermé : ${days.join(', ')}';
}

String dishOfDayLabel(Map<String, dynamic> item) {
  if (item['is_dish_of_day'] != true) return 'Plat du jour';
  final limit = int.tryParse('${item['daily_limit']}');
  if (limit == null) return 'Plat du jour';
  final sold = int.tryParse('${item['sold_today']}') ?? 0;
  return '${(limit - sold).clamp(0, limit)}/$limit portions';
}


/// Case d'ingrédient vue par le restaurant (et identique à celle du client) :
/// photo ou emoji, nom, prix fixé par le restaurant, « Épuisé ».
class IngredientTile extends StatelessWidget {
  const IngredientTile({
    super.key,
    required this.name,
    required this.price,
    this.imageUrl,
    this.soldOut = false,
    this.onTap,
  }) : isAdd = false;

  const IngredientTile.add({super.key, this.onTap})
      : name = 'Ajouter',
        price = 0,
        imageUrl = null,
        soldOut = false,
        isAdd = true;

  final String name;
  final num price;
  final String? imageUrl;
  final bool soldOut;
  final bool isAdd;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: 84,
          decoration: BoxDecoration(
            border: Border.all(color: isAdd ? AppColors.red : const Color(0xFFE6E6E6)),
            borderRadius: BorderRadius.circular(10),
            color: soldOut ? const Color(0xFFF2F2F2) : Colors.white,
          ),
          child: isAdd
              ? const Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Icon(Icons.add_a_photo_outlined, color: AppColors.red),
                  SizedBox(height: 4),
                  Text('Ajouter', style: TextStyle(color: AppColors.red, fontSize: 12)),
                ])
              : Column(children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(9)),
                      child: Opacity(
                        opacity: soldOut ? 0.4 : 1,
                        child: imageUrl != null && imageUrl!.isNotEmpty
                            ? Image.network(imageUrl!, width: 84, fit: BoxFit.cover, cacheWidth: 336,
                                errorBuilder: (_, _, _) => Center(child: Text(foodEmoji(name), style: const TextStyle(fontSize: 26))))
                            : Center(child: Text(foodEmoji(name), style: const TextStyle(fontSize: 26))),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 2, 4, 4),
                    child: Column(children: [
                      Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                      Text(
                        soldOut ? 'Épuisé' : ingredientPriceLabel(price),
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: soldOut ? Colors.black45 : AppColors.red,
                        ),
                      ),
                    ]),
                  ),
                ]),
        ),
      ),
    );
  }
}

/// « Inclus » pour 0, sinon « +500 F » : prix décidé par le restaurant.
String ingredientPriceLabel(num price) => price <= 0 ? 'Inclus' : '+${amountText(price)} F';
