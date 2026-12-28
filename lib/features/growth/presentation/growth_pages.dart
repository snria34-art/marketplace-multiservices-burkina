import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/security/personal_code.dart';
import '../../catalog/presentation/widgets/product_grid.dart';
import '../../seller/data/seller_products_repository.dart';
import '../../../core/theme/app_colors.dart';
import '../../courier/presentation/courier_labels.dart' show payoutLabel;
import '../../../core/format/error_text.dart';
import '../../../core/format/input_parse.dart';
import '../../../core/format/date_text.dart';
import '../../../core/format/status_text.dart';

List<Map<String, dynamic>> _maps(Object? r) =>
    [for (final x in (r is List ? r : const [])) if (x is Map) Map<String, dynamic>.from(x)];

String fcfa(Object? v) {
  final s = (num.tryParse('$v') ?? 0).round().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(' ');
    b.write(s[i]);
  }
  return '$b FCFA';
}

/// « 02:13:45 » restant avant [end].
String countdownLabel(DateTime end, DateTime now) {
  var d = end.difference(now);
  if (d.isNegative) d = Duration.zero;
  String two(int n) => n.toString().padLeft(2, '0');
  final h = d.inHours;
  return '${two(h)}:${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}';
}

const _errors = {
  'too_many_rfq': 'Maximum 5 demandes de devis par jour.',
  'rfq_closed': 'Cette demande est fermée.',
  'seller_required': 'Réservé aux vendeurs.',
  'flash_price_out_of_range': 'Le prix flash doit être entre 10 % et 95 % du prix actuel.',
  'flash_not_for_variant_prices': 'Vente flash impossible pour un produit dont les variantes ont leur propre prix.',
  'flash_already_planned': 'Une vente flash est déjà prévue pour ce produit.',
  'product_not_active': 'Le produit doit être en ligne.',
  'personal_code_required': 'Confirmez avec votre code personnel.',
  'already_checked_in': 'Déjà pointé aujourd’hui : revenez demain !',
  'not_enough_points': 'Il faut 100 points pour un bon d’achat.',
};

String growthError(Object e) {
  final t = e.toString();
  for (final x in _errors.entries) {
    if (t.contains(x.key)) return x.value;
  }
  return friendlyError(e);
}

void _snack(BuildContext context, String t) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

// ===========================================================================
// Ventes flash
// ===========================================================================
class FlashSaleStrip extends ConsumerStatefulWidget {
  const FlashSaleStrip({super.key});

  @override
  ConsumerState<FlashSaleStrip> createState() => _FlashSaleStripState();
}

class _FlashSaleStripState extends ConsumerState<FlashSaleStrip> {
  List<Map<String, dynamic>> _items = const [];
  DateTime? _end;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final catalog = ref.read(catalogRepositoryProvider);
    final client = ref.read(supabaseProvider);
    if (catalog == null || client == null) return;
    try {
      final items = await catalog.flashSale(limit: 12);
      final info = await client.rpc('flash_sales_info');
      if (!mounted) return;
      setState(() {
        _items = items;
        _end = info is Map ? DateTime.tryParse('${info['next_end']}')?.toLocal() : null;
      });
      _timer?.cancel();
      if (_items.isNotEmpty) {
        _timer = Timer.periodic(const Duration(seconds: 1), (_) {
          if (!mounted) return;
          if (_end != null && DateTime.now().isAfter(_end!)) {
            _timer?.cancel();
            _load();
          } else {
            setState(() {});
          }
        });
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty) return const SizedBox.shrink();
    final catalog = ref.read(catalogRepositoryProvider);
    return Container(
      color: Colors.white,
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: Row(
              children: [
                const Icon(Icons.bolt, color: AppColors.red),
                const Text('Ventes flash', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                const SizedBox(width: 8),
                if (_end != null)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(color: AppColors.red, borderRadius: BorderRadius.circular(4)),
                    child: Text('Fin dans ${countdownLabel(_end!, DateTime.now())}',
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12)),
                  ),
              ],
            ),
          ),
          SizedBox(
            height: 250,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              itemCount: _items.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, i) {
                final p = _items[i];
                final path = firstProductImagePath(p);
                return SizedBox(
                  width: 140,
                  child: ProductTile(
                    product: p,
                    imageUrl: path == null || catalog == null ? Future.value(null) : catalog.productImageUrl(path),
                    onOpen: () => context.push('/product/${p['id']}'),
                    onAdd: () => addProductToCart(context, ref, p),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Accueil : « Plats du jour » des restaurants ouverts. Un appui ouvre la
/// fiche du plat, où le client fait ses choix (prix fixés par le restaurant).
class DishOfDayStrip extends ConsumerStatefulWidget {
  const DishOfDayStrip({super.key});

  @override
  ConsumerState<DishOfDayStrip> createState() => _DishOfDayStripState();
}

class _DishOfDayStripState extends ConsumerState<DishOfDayStrip> {
  List<Map<String, dynamic>> _items = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final catalog = ref.read(catalogRepositoryProvider);
    if (catalog == null) return;
    try {
      final items = await catalog.dishesOfDay();
      if (mounted) setState(() => _items = items);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty) return const SizedBox.shrink();
    final catalog = ref.read(catalogRepositoryProvider);
    return Container(
      color: Colors.white,
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: Row(children: [
              Icon(Icons.restaurant, color: AppColors.red),
              SizedBox(width: 4),
              Text('Plats du jour', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            ]),
          ),
          SizedBox(
            height: 250,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              itemCount: _items.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, i) {
                final p = _items[i];
                final path = firstProductImagePath(p);
                return SizedBox(
                  width: 140,
                  child: ProductTile(
                    product: p,
                    imageUrl: path == null || catalog == null ? Future.value(null) : catalog.productImageUrl(path),
                    onOpen: () => context.push('/product/${p['id']}'),
                    onAdd: () => context.push('/product/${p['id']}'),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class SellerFlashSalesPage extends ConsumerStatefulWidget {
  const SellerFlashSalesPage({super.key});

  @override
  ConsumerState<SellerFlashSalesPage> createState() => _SellerFlashSalesPageState();
}

class _SellerFlashSalesPageState extends ConsumerState<SellerFlashSalesPage> {
  late Future<List<Map<String, dynamic>>> _future = _load();

  Future<List<Map<String, dynamic>>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    return _maps(await client.rpc('seller_flash_sales'));
  }

  static const _status = {
    'SCHEDULED': 'Prévue',
    'LIVE': 'En cours',
    'ENDED': 'Terminée',
    'CANCELLED': 'Annulée',
  };

  Future<void> _create() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    final products = (await SellerProductsRepository(client).products())
        .where((p) => p['status'] == 'ACTIVE')
        .toList();
    if (!mounted) return;
    if (products.isEmpty) {
      _snack(context, 'Aucun produit en ligne.');
      return;
    }
    var product = products.first;
    final price = TextEditingController();
    var hours = 6;
    var startLater = false;
    DateTime? start;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setLocal) => AlertDialog(
          title: const Text('Nouvelle vente flash'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: '${product['id']}',
                  decoration: const InputDecoration(labelText: 'Produit'),
                  items: [
                    for (final p in products)
                      DropdownMenuItem(
                        value: '${p['id']}',
                        child: Text('${p['name']} · ${fcfa(p['price'])}', overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (v) => setLocal(() => product = products.firstWhere((p) => '${p['id']}' == v)),
                ),
                TextField(
                  controller: price,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: 'Prix flash (FCFA)',
                    helperText: 'Prix actuel : ${fcfa(product['price'])}',
                  ),
                ),
                const SizedBox(height: 10),
                const Text('Durée'),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final h in const [2, 6, 12, 24, 48])
                      ChoiceChip(label: Text('$h h'), selected: hours == h, onSelected: (_) => setLocal(() => hours = h)),
                  ],
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Commencer plus tard'),
                  subtitle: Text(start == null ? 'Maintenant' : 'Le ${start!.day}/${start!.month} à ${start!.hour} h'),
                  value: startLater,
                  onChanged: (v) async {
                    if (!v) {
                      setLocal(() {
                        startLater = false;
                        start = null;
                      });
                      return;
                    }
                    final now = DateTime.now();
                    final date = await showDatePicker(
                        context: d, firstDate: now, lastDate: now.add(const Duration(days: 29)), initialDate: now);
                    if (date == null || !d.mounted) return;
                    final time = await showTimePicker(context: d, initialTime: const TimeOfDay(hour: 12, minute: 0));
                    if (time == null) return;
                    setLocal(() {
                      startLater = true;
                      start = DateTime(date.year, date.month, date.day, time.hour, time.minute);
                    });
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
            FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Lancer')),
          ],
        ),
      ),
    );
    final value = parseFcfa(price.text);
    price.dispose();
    if (ok != true || !mounted) return;
    if (value == null) {
      _snack(context, 'Indiquez un prix flash valide en FCFA, ex. 2 500.');
      return;
    }
    // Changer un prix demande le code personnel du vendeur.
    if (!await confirmWithPersonalCode(context, ref, reason: 'Confirmez la vente flash avec votre code personnel.')) return;
    try {
      await client.rpc('seller_create_flash_sale', params: {
        'p_product_id': product['id'],
        'p_flash_price': value,
        'p_starts_at': start?.toUtc().toIso8601String(),
        'p_hours': hours,
      });
      if (!mounted) return;
      _snack(context, start == null ? 'Vente flash en cours !' : 'Vente flash programmée.');
      setState(() => _future = _load());
    } catch (e) {
      if (mounted) _snack(context, growthError(e));
    }
  }

  Future<void> _cancel(Map<String, dynamic> f) async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    if (f['status'] == 'LIVE' &&
        !await confirmWithPersonalCode(context, ref, reason: 'Confirmez l’arrêt de la vente flash.')) {
      return;
    }
    try {
      await client.rpc('seller_cancel_flash_sale', params: {'p_id': f['id']});
      if (mounted) setState(() => _future = _load());
    } catch (e) {
      if (mounted) _snack(context, growthError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Ventes flash')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _create,
        icon: const Icon(Icons.bolt),
        label: const Text('Vente flash'),
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) return const Center(child: CircularProgressIndicator());
          if (snap.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(growthError(snap.error!), textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: () => setState(() => _future = _load()),
                    child: const Text('Réessayer'),
                  ),
                ]),
              ),
            );
          }
          final items = snap.data ?? const [];
          return ListView(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 90),
            children: [
              const Card(
                color: AppColors.yellowSoft,
                child: Padding(
                  padding: EdgeInsets.all(12),
                  child: Text('Un prix réduit pendant quelques heures, affiché sur l’accueil avec un compte à rebours. '
                      'Le prix normal revient automatiquement à la fin.'),
                ),
              ),
              if (items.isEmpty)
                const Padding(padding: EdgeInsets.all(24), child: Text('Aucune vente flash.', textAlign: TextAlign.center)),
              for (final f in items)
                Card(
                  child: ListTile(
                    leading: Icon(Icons.bolt, color: f['status'] == 'LIVE' ? AppColors.danger : Colors.grey),
                    title: Text('${f['product_name']}'),
                    subtitle: Text('${fcfa(f['flash_price'])} au lieu de ${fcfa(f['price'])}\n'
                        '${_status[f['status']] ?? f['status']} · fin ${frDateTime(f['ends_at'])}'),
                    isThreeLine: true,
                    trailing: f['status'] == 'LIVE' || f['status'] == 'SCHEDULED'
                        ? TextButton(onPressed: () => _cancel(f), child: const Text('Arrêter'))
                        : null,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

// ===========================================================================
// Badge « Fournisseur vérifié » (fiche produit)
// ===========================================================================
class ShopBadgesRow extends ConsumerStatefulWidget {
  const ShopBadgesRow({super.key, required this.shopId});
  final String shopId;

  @override
  ConsumerState<ShopBadgesRow> createState() => _ShopBadgesRowState();
}

class _ShopBadgesRowState extends ConsumerState<ShopBadgesRow> {
  Map<String, dynamic>? _b;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await ref.read(supabaseProvider)?.rpc('shop_badges', params: {'p_shop_id': widget.shopId});
      if (r is Map && mounted) setState(() => _b = Map<String, dynamic>.from(r));
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final b = _b;
    if (b == null) return const SizedBox.shrink();
    Widget chip(IconData icon, String text, Color color) => Container(
          margin: const EdgeInsets.only(right: 6, top: 4),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            border: Border.all(color: color),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 13, color: color),
            const SizedBox(width: 3),
            Text(text, style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.w600)),
          ]),
        );
    return Wrap(
      children: [
        if (b['verified'] == true) chip(Icons.verified, 'Fournisseur vérifié', AppColors.green),
        if ((num.tryParse('${b['orders_delivered']}') ?? 0) > 0)
          chip(Icons.local_shipping_outlined, countText(b['orders_delivered'], 'commande(s) livrée(s)'), AppColors.green),
        if (b['since_year'] != null) chip(Icons.storefront_outlined, 'Depuis ${b['since_year']}', Colors.black54),
      ],
    );
  }
}

// ===========================================================================
// Récompense quotidienne (Moi)
// ===========================================================================
class DailyRewardsCard extends ConsumerStatefulWidget {
  const DailyRewardsCard({super.key});

  @override
  ConsumerState<DailyRewardsCard> createState() => _DailyRewardsCardState();
}

class _DailyRewardsCardState extends ConsumerState<DailyRewardsCard> {
  Map<String, dynamic>? _r;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final client = ref.read(supabaseProvider);
    if (client?.auth.currentUser == null) return;
    try {
      final r = await client!.rpc('my_rewards');
      if (r is Map && mounted) setState(() => _r = Map<String, dynamic>.from(r));
    } catch (_) {}
  }

  Future<void> _checkin() async {
    setState(() => _busy = true);
    try {
      final r = await ref.read(supabaseProvider)!.rpc('daily_checkin');
      if (!mounted) return;
      if (r is Map) {
        setState(() => _r = Map<String, dynamic>.from(r));
        _snack(context, '+${r['earned']} points ! Revenez demain.');
      }
    } catch (e) {
      if (mounted) _snack(context, growthError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _redeem() async {
    try {
      final r = await ref.read(supabaseProvider)!.rpc('redeem_reward_points');
      if (!mounted || r is! Map) return;
      await Clipboard.setData(ClipboardData(text: '${r['code']}'));
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (d) => AlertDialog(
          title: const Text('Bon d’achat de 500 FCFA'),
          content: Text('Votre code : ${r['code']}\n(copié)\n\nValable 30 jours, dès 3 000 FCFA d’achat. '
              'Il est aussi dans « Mes coupons ».'),
          actions: [FilledButton(onPressed: () => Navigator.pop(d), child: const Text('Super'))],
        ),
      );
      await _load();
    } catch (e) {
      if (mounted) _snack(context, growthError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = _r;
    if (r == null) return const SizedBox.shrink();
    final schedule = [for (final x in (r['schedule'] as List? ?? const [])) num.tryParse('$x') ?? 0];
    final streak = num.tryParse('${r['streak']}')?.toInt() ?? 0;
    final checked = r['checked_today'] == true;
    final balance = num.tryParse('${r['balance']}') ?? 0;
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.card_giftcard, color: AppColors.red),
                const SizedBox(width: 6),
                const Expanded(
                  child: Text('Récompense du jour', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                ),
                Text('$balance pts', style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.red)),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                for (var i = 0; i < schedule.length; i++)
                  Expanded(
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      decoration: BoxDecoration(
                        color: i < streak ? AppColors.red : const Color(0xFFF4F4F4),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Column(
                        children: [
                          Text('+${schedule[i]}',
                              style: TextStyle(
                                  fontWeight: FontWeight.w700, color: i < streak ? Colors.white : Colors.black87)),
                          Text('J${i + 1}',
                              style: TextStyle(fontSize: 11, color: i < streak ? Colors.white : Colors.black54)),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: FilledButton(
                    onPressed: checked || _busy ? null : _checkin,
                    child: Text(checked ? 'Déjà pointé aujourd’hui' : 'Pointer aujourd’hui'),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: balance >= 100 ? _redeem : null,
                  child: const Text('100 pts = 500 F'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ===========================================================================
// Demande de devis (acheteur)
// ===========================================================================
const rfqStatusLabels = {'OPEN': 'Ouverte', 'AWARDED': 'Devis accepté', 'CLOSED': 'Fermée'};

class MyRfqsPage extends ConsumerStatefulWidget {
  const MyRfqsPage({super.key});

  @override
  ConsumerState<MyRfqsPage> createState() => _MyRfqsPageState();
}

class _MyRfqsPageState extends ConsumerState<MyRfqsPage> {
  late Future<List<Map<String, dynamic>>> _future = _load();

  Future<List<Map<String, dynamic>>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    return _maps(await client.rpc('my_rfqs'));
  }

  Future<void> _create() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    final title = TextEditingController();
    final desc = TextEditingController();
    final qty = TextEditingController();
    final budget = TextEditingController();
    final city = TextEditingController(text: 'Ouagadougou');
    var days = 7;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setLocal) => AlertDialog(
          title: const Text('Demande de devis'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                    controller: title,
                    maxLength: 100,
                    decoration: const InputDecoration(labelText: 'Ce que vous cherchez', hintText: 'Ex. : riz local 50 kg')),
                TextField(
                    controller: qty,
                    decoration: const InputDecoration(labelText: 'Quantité', hintText: 'Ex. : 200 sacs')),
                TextField(
                    controller: desc,
                    maxLines: 3,
                    maxLength: 1000,
                    decoration: const InputDecoration(labelText: 'Détails', hintText: 'Qualité, délai, lieu de livraison…')),
                TextField(
                    controller: budget,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Budget total (facultatif, FCFA)')),
                TextField(controller: city, decoration: const InputDecoration(labelText: 'Ville de livraison')),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final n in const [3, 7, 14, 30])
                      ChoiceChip(label: Text('$n jours'), selected: days == n, onSelected: (_) => setLocal(() => days = n)),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
            FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Envoyer aux fournisseurs')),
          ],
        ),
      ),
    );
    final budgetValue = parseOptionalFcfa(budget.text, allowZero: false);
    final params = {
      'p_title': title.text.trim(),
      'p_description': desc.text.trim(),
      'p_quantity': qty.text.trim(),
      'p_budget': budgetValue == -1 ? null : budgetValue,
      'p_city': city.text.trim(),
      'p_days': days,
    };
    for (final c in [title, desc, qty, budget, city]) {
      c.dispose();
    }
    if (ok != true || !mounted) return;
    if ((params['p_title'] as String).length < 5 || (params['p_description'] as String).length < 10 ||
        (params['p_quantity'] as String).isEmpty) {
      _snack(context, 'Précisez le produit (5 caractères min.), la quantité et quelques détails.');
      return;
    }
    if (budgetValue == -1) {
      _snack(context, 'Budget invalide. Indiquez un montant en FCFA, ex. 50 000, ou laissez vide.');
      return;
    }
    try {
      await client.rpc('create_rfq', params: params);
      if (!mounted) return;
      _snack(context, 'Demande envoyée : les fournisseurs vont vous répondre.');
      setState(() => _future = _load());
    } catch (e) {
      if (mounted) _snack(context, growthError(e));
    }
  }

  Future<void> _accept(Map<String, dynamic> q) async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Accepter ce devis ?'),
        content: Text('${q['shop_name']} · ${fcfa(q['total_price'])} · ${countText(q['delivery_days'], 'jour(s)')}.\n'
            'Une discussion s’ouvre avec la boutique pour finaliser.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Accepter')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final conv = await client.rpc('accept_rfq_quote', params: {'p_quote_id': q['id']});
      if (!mounted) return;
      context.push('/discussions/$conv');
      setState(() => _future = _load());
    } catch (e) {
      if (mounted) _snack(context, growthError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Demandes de devis')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _create,
        icon: const Icon(Icons.request_quote_outlined),
        label: const Text('Demander un devis'),
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) return const Center(child: CircularProgressIndicator());
          final items = snap.data ?? const [];
          return RefreshIndicator(
            onRefresh: () async => setState(() => _future = _load()),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 90),
              children: [
                const Card(
                  color: AppColors.greenSoft,
                  child: Padding(
                    padding: EdgeInsets.all(12),
                    child: Text('Achat en gros ? Décrivez votre besoin : plusieurs fournisseurs vous envoient '
                        'leur prix, vous choisissez le meilleur.'),
                  ),
                ),
                if (items.isEmpty)
                  const Padding(padding: EdgeInsets.all(24), child: Text('Aucune demande.', textAlign: TextAlign.center)),
                for (final r in items)
                  Card(
                    child: ExpansionTile(
                      initiallyExpanded: (r['quotes'] as List? ?? const []).isNotEmpty && r['status'] == 'OPEN',
                      title: Text('${r['title']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text('${r['quantity']} · ${rfqStatusLabels[r['status']] ?? r['status']} · '
                          '${(r['quotes'] as List? ?? const []).length} devis'),
                      children: [
                        for (final q in _maps(r['quotes']))
                          ListTile(
                            leading: Icon(q['verified'] == true ? Icons.verified : Icons.storefront_outlined,
                                color: q['verified'] == true ? AppColors.green : null),
                            title: Text('${q['shop_name']} · ${fcfa(q['total_price'])}'),
                            subtitle: Text('Livraison en ${countText(q['delivery_days'], 'jour(s)')}'
                                '${(q['message'] ?? '').toString().isEmpty ? '' : '\n${q['message']}'}'),
                            trailing: r['status'] == 'OPEN'
                                ? FilledButton(onPressed: () => _accept(q), child: const Text('Accepter'))
                                : Text(q['status'] == 'ACCEPTED' ? '✓ Accepté' : ''),
                          ),
                        if (_maps(r['quotes']).isEmpty)
                          const Padding(padding: EdgeInsets.all(12), child: Text('En attente des fournisseurs…')),
                      ],
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

// ===========================================================================
// Demandes de devis (fournisseur)
// ===========================================================================
class SellerRfqsPage extends ConsumerStatefulWidget {
  const SellerRfqsPage({super.key});

  @override
  ConsumerState<SellerRfqsPage> createState() => _SellerRfqsPageState();
}

class _SellerRfqsPageState extends ConsumerState<SellerRfqsPage> {
  late Future<List<Map<String, dynamic>>> _future = _load();

  Future<List<Map<String, dynamic>>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    return _maps(await client.rpc('seller_open_rfqs'));
  }

  Future<void> _quote(Map<String, dynamic> r) async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    final shops = await SellerProductsRepository(client).shops();
    if (!mounted) return;
    if (shops.isEmpty) {
      _snack(context, 'Créez d’abord une boutique.');
      return;
    }
    final mine = r['my_quote'] is Map ? Map<String, dynamic>.from(r['my_quote'] as Map) : null;
    var shopId = '${mine?['shop_id'] ?? shops.first['id']}';
    final price = TextEditingController(text: mine?['total_price']?.toString() ?? '');
    final days = TextEditingController(text: mine?['delivery_days']?.toString() ?? '3');
    final message = TextEditingController(text: mine?['message']?.toString() ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setLocal) => AlertDialog(
          title: Text('Devis : ${r['title']}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('${r['quantity']}${r['budget'] == null ? '' : ' · budget ${fcfa(r['budget'])}'}'),
                if (shops.length > 1)
                  DropdownButtonFormField<String>(
                    initialValue: shopId,
                    decoration: const InputDecoration(labelText: 'Boutique'),
                    items: [for (final s in shops) DropdownMenuItem(value: '${s['id']}', child: Text('${s['name']}'))],
                    onChanged: (v) => setLocal(() => shopId = v ?? shopId),
                  ),
                TextField(
                    controller: price,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Prix total proposé (FCFA)')),
                TextField(
                    controller: days,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Délai de livraison (jours)')),
                TextField(
                    controller: message,
                    maxLines: 3,
                    maxLength: 600,
                    decoration: const InputDecoration(labelText: 'Message (qualité, conditions…)')),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
            FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Envoyer le devis')),
          ],
        ),
      ),
    );
    final total = parseFcfa(price.text);
    final delay = parseWholeNumber(days.text);
    final text = message.text.trim();
    price.dispose();
    days.dispose();
    message.dispose();
    if (ok != true || !mounted) return;
    if (total == null || total <= 0 || delay == null) {
      _snack(context, 'Indiquez le prix en FCFA (ex. 25 000) et le délai en jours.');
      return;
    }
    try {
      await client.rpc('seller_quote_rfq', params: {
        'p_rfq_id': r['id'],
        'p_shop_id': shopId,
        'p_total_price': total,
        'p_delivery_days': delay,
        'p_message': text,
      });
      if (!mounted) return;
      _snack(context, 'Devis envoyé.');
      setState(() => _future = _load());
    } catch (e) {
      if (mounted) _snack(context, growthError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Demandes de devis')),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) return const Center(child: CircularProgressIndicator());
          if (snap.hasError) return Center(child: Text(growthError(snap.error!)));
          final items = snap.data ?? const [];
          return RefreshIndicator(
            onRefresh: () async => setState(() => _future = _load()),
            child: ListView(
              padding: const EdgeInsets.all(12),
              children: [
                const Text('Des acheteurs cherchent des produits en gros. Répondez vite avec votre meilleur prix.',
                    style: TextStyle(color: Colors.black54)),
                if (items.isEmpty)
                  const Padding(padding: EdgeInsets.all(24), child: Text('Aucune demande ouverte.', textAlign: TextAlign.center)),
                for (final r in items)
                  Card(
                    child: ListTile(
                      title: Text('${r['title']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text('${r['quantity']}${(r['city'] ?? '').toString().isEmpty ? '' : ' · ${r['city']}'}'
                          '${r['budget'] == null ? '' : ' · budget ${fcfa(r['budget'])}'}\n${r['description']}\n'
                          '${countText(r['quotes_count'], 'devis reçu(s)')}${r['my_quote'] != null ? ' · votre devis : ${fcfa((r['my_quote'] as Map)['total_price'])}' : ''}'),
                      isThreeLine: true,
                      trailing: FilledButton(
                        onPressed: () => _quote(r),
                        child: Text(r['my_quote'] == null ? 'Proposer' : 'Modifier'),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

// ===========================================================================
// Admin → Paiement à la livraison (réglages et espèces des livreurs)
// ===========================================================================
class AdminCodPage extends ConsumerStatefulWidget {
  const AdminCodPage({super.key});

  @override
  ConsumerState<AdminCodPage> createState() => _AdminCodPageState();
}

class _AdminCodPageState extends ConsumerState<AdminCodPage> {
  late Future<Map<String, dynamic>> _future = _load();

  Future<Map<String, dynamic>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const {};
    final r = await client.rpc('admin_cod_cash');
    final data = r is Map ? Map<String, dynamic>.from(r) : <String, dynamic>{};
    try {
      data['courier_earnings'] = await client.rpc('admin_courier_earnings');
    } catch (_) {
      data['courier_earnings'] = const [];
    }
    return data;
  }

  Future<void> _paid(Map<String, dynamic> c) async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Livreur payé ?'),
        content: Text('Confirmez avoir payé ${fcfa(c['amount'])} à ${c['name']} '
            'pour ${countText(c['deliveries'], 'livraison(s)')}. Le livreur sera prévenu.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Payé')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    // Décision d'argent : code personnel (contrôlé aussi par le serveur).
    if (!await confirmWithPersonalCode(context, ref, reason: 'Confirmez le paiement du livreur avec votre code.')) {
      return;
    }
    try {
      await client.rpc('admin_mark_courier_earnings_paid', params: {'p_courier_id': c['courier_id']});
      if (mounted) setState(() => _future = _load());
    } catch (e) {
      if (mounted) _snack(context, friendlyError(e));
    }
  }

  Future<void> _settings(Map<String, dynamic> s) async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    var enabled = s['enabled'] == true;
    final max = TextEditingController(text: '${(num.tryParse('${s['max_amount']}') ?? 50000).round()}');
    final open = TextEditingController(text: '${s['max_open_orders'] ?? 2}');
    String? error;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setLocal) => AlertDialog(
          title: const Text('Paiement à la livraison'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Activé'),
                value: enabled,
                onChanged: (v) => setLocal(() => enabled = v),
              ),
              TextField(
                  controller: max,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Montant maximum par commande (FCFA)')),
              TextField(
                  controller: open,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Commandes en cours max. par client')),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(error!, style: TextStyle(color: Theme.of(d).colorScheme.error)),
                ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
            FilledButton(
              onPressed: () {
                if (parseFcfa(max.text) == null) {
                  setLocal(() => error = 'Montant maximum invalide, ex. 50 000.');
                  return;
                }
                if (parseWholeNumber(open.text, min: 1) == null) {
                  setLocal(() => error = 'Nombre de commandes invalide, ex. 2.');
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
    final m = parseFcfa(max.text);
    final o = parseWholeNumber(open.text, min: 1);
    max.dispose();
    open.dispose();
    if (ok != true || !mounted || m == null || o == null) return;
    try {
      await client.rpc('admin_set_cod', params: {'p_enabled': enabled, 'p_max_amount': m, 'p_max_open_orders': o});
      if (mounted) setState(() => _future = _load());
    } catch (e) {
      if (mounted) _snack(context, friendlyError(e));
    }
  }

  Future<void> _remitted(Map<String, dynamic> c) async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Argent reçu ?'),
        content: Text('Confirmez avoir reçu ${fcfa(c['amount'])} de ${c['name']}.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Reçu')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    // Décision d'argent : code personnel (contrôlé aussi par le serveur).
    if (!await confirmWithPersonalCode(context, ref, reason: 'Confirmez l’argent reçu avec votre code.')) {
      return;
    }
    try {
      await client.rpc('admin_mark_cod_remitted', params: {'p_courier_id': c['courier_id'] ?? ''});
      if (mounted) setState(() => _future = _load());
    } catch (e) {
      if (mounted) _snack(context, friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>>(
      future: _future,
      builder: (context, snap) {
        final data = snap.data ?? const {};
        // Réglages non chargés : on ne propose pas de les modifier, sinon
        // les valeurs par défaut écraseraient les vrais réglages.
        final loaded = !snap.hasError && data['settings'] is Map;
        final settings = loaded ? Map<String, dynamic>.from(data['settings'] as Map) : <String, dynamic>{};
        final couriers = _maps(data['couriers']);
        final earnings = _maps(data['courier_earnings']);
        return Scaffold(
          appBar: AppBar(
            title: const Text('Paiement à la livraison'),
            actions: [
              IconButton(
                  onPressed: loaded ? () => _settings(settings) : null,
                  icon: const Icon(Icons.settings)),
            ],
          ),
          body: snap.connectionState == ConnectionState.waiting
              ? const Center(child: CircularProgressIndicator())
              : !loaded
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          Text(
                            snap.hasError
                                ? friendlyError(snap.error)
                                : 'Réglages du paiement à la livraison introuvables.',
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 12),
                          FilledButton(
                            onPressed: () => setState(() => _future = _load()),
                            child: const Text('Réessayer'),
                          ),
                        ]),
                      ),
                    )
                  : ListView(
                  padding: const EdgeInsets.all(12),
                  children: [
                    Card(
                      child: ListTile(
                        leading: Icon(Icons.payments_outlined,
                            color: settings['enabled'] == true ? AppColors.green : Colors.grey),
                        title: Text(settings['enabled'] == true ? 'Activé' : 'Désactivé'),
                        subtitle: Text('Jusqu’à ${fcfa(settings['max_amount'])} par commande · '
                            '${countText(settings['max_open_orders'], 'commande(s)')} en cours max. par client'),
                        trailing: const Icon(Icons.edit_outlined),
                        onTap: () => _settings(settings),
                      ),
                    ),
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.local_shipping_outlined),
                        title: const Text('À encaisser chez les clients'),
                        trailing: Text(fcfa(data['pending_delivery']),
                            style: const TextStyle(fontWeight: FontWeight.w700)),
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.fromLTRB(4, 12, 4, 4),
                      child: Text('Argent détenu par les livreurs', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                    ),
                    if (couriers.isEmpty)
                      const Padding(padding: EdgeInsets.all(16), child: Text('Rien à récupérer.')),
                    for (final c in couriers)
                      Card(
                        child: ListTile(
                          leading: c['overdue'] == true
                              ? const Icon(Icons.warning_amber_rounded, color: AppColors.danger)
                              : null,
                          title: Text('${c['name']}'),
                          subtitle: Text('${countText(c['orders'], 'commande(s) livrée(s)')}'
                              '${c['overdue'] == true ? ' · remise en retard (plus de 24 h)' : ''}'),
                          trailing: FilledButton(
                            onPressed: () => _remitted(c),
                            child: Text('Reçu ${fcfa(c['amount'])}'),
                          ),
                        ),
                      ),
                    const Padding(
                      padding: EdgeInsets.fromLTRB(4, 12, 4, 4),
                      child: Text('Gains des livreurs à payer', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                    ),
                    if (earnings.isEmpty)
                      const Padding(padding: EdgeInsets.all(16), child: Text('Aucun gain à payer.')),
                    for (final c in earnings)
                      Card(
                        child: ListTile(
                          title: Text('${c['name']}'),
                          subtitle: Text('${countText(c['deliveries'], 'livraison(s) terminée(s)')}\n'
                              '${payoutLabel(c) ?? 'Numéro Mobile Money pas encore donné'}'),
                          isThreeLine: true,
                          trailing: FilledButton(
                            onPressed: () => _paid(c),
                            child: Text('Payé ${fcfa(c['amount'])}'),
                          ),
                        ),
                      ),
                  ],
                ),
        );
      },
    );
  }
}
