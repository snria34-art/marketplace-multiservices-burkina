import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/repository_providers.dart';
import '../../seller/presentation/seller_products_page.dart'
    show sellerProductsRepositoryProvider;
import '../../../core/theme/app_colors.dart';

/// Une alerte ou une suggestion d'un agent de boutique.
class AgentFinding {
  const AgentFinding({
    required this.productId,
    required this.productName,
    required this.title,
    required this.advice,
    required this.level,
  });

  final String productId;
  final String productName;
  final String title;
  final String advice;

  /// 2 = urgent, 1 = à surveiller, 0 = idée.
  final int level;
}

num _n(Object? v) => v is num ? v : num.tryParse(v?.toString() ?? '') ?? 0;

({int available, int quantity}) _stock(Map<String, dynamic> p) {
  final raw = p['inventory'];
  final inv = raw is Map
      ? Map<String, dynamic>.from(raw)
      : (raw is List && raw.isNotEmpty && raw.first is Map)
          ? Map<String, dynamic>.from(raw.first as Map)
          : const <String, dynamic>{};
  final q = _n(inv['quantity']).toInt();
  return (available: q - _n(inv['reserved_quantity']).toInt(), quantity: q);
}

/// Remplace le stock du produit par la somme de ses conditionnements, s'il en a.
///
/// [hasVariants] : le produit a des conditionnements actifs ; leur stock
/// remplace alors celui du produit, même s'il est vide (rupture réelle).
Map<String, dynamic> withVariantStock(
  Map<String, dynamic> product,
  List<Map<String, dynamic>> variants, {
  bool hasVariants = false,
}) {
  if (variants.isEmpty && !hasVariants) return product;
  var quantity = 0;
  var reserved = 0;
  for (final v in variants) {
    quantity += _n(v['quantity']).toInt();
    reserved += _n(v['reserved_quantity']).toInt();
  }
  return {
    ...product,
    'inventory': {'quantity': quantity, 'reserved_quantity': reserved},
  };
}

int? _daysLeft(Map<String, dynamic> p, DateTime now) {
  if (p['is_expirable'] != true) return null;
  final d = DateTime.tryParse(p['expiry_date']?.toString() ?? '');
  if (d == null) return null;
  final today = DateTime(now.year, now.month, now.day);
  return DateTime(d.year, d.month, d.day).difference(today).inDays;
}

/// Agent « Stock » : ruptures, stock bas, péremption proche. Des règles
/// simples sur les produits actifs de la boutique, sans IA ni coût.
List<AgentFinding> stockAgent(List<Map<String, dynamic>> products, DateTime now) {
  final out = <AgentFinding>[];
  for (final p in products.where((p) => p['status']?.toString() == 'ACTIVE')) {
    final id = p['id'].toString();
    final name = p['name']?.toString() ?? 'Produit';
    final s = _stock(p);
    final threshold = _n(p['low_stock_threshold']).toInt();
    final days = _daysLeft(p, now);

    if (s.available <= 0) {
      out.add(AgentFinding(
        productId: id,
        productName: name,
        title: 'Rupture de stock',
        advice: 'Plus rien à vendre : réapprovisionnez ou masquez le produit.',
        level: 2,
      ));
    } else if (threshold > 0 && s.available <= threshold) {
      out.add(AgentFinding(
        productId: id,
        productName: name,
        title: 'Stock bas : ${s.available} restant${s.available > 1 ? 's' : ''}',
        advice: 'Commandez avant la rupture (seuil : $threshold).',
        level: 1,
      ));
    }
    if (days != null && days <= 30) {
      out.add(AgentFinding(
        productId: id,
        productName: name,
        title: days < 0
            ? 'Produit périmé'
            : days == 0
                ? 'Expire aujourd’hui'
                : 'Expire dans $days jour${days > 1 ? 's' : ''}',
        advice: days < 0
            ? 'Retirez-le de la vente.'
            : 'Baissez le prix pour l’écouler : il apparaît dans l’onglet Bientôt périmés.',
        level: days <= 7 ? 2 : 1,
      ));
    }
  }
  out.sort((a, b) => b.level.compareTo(a.level));
  return out;
}

/// Remise conseillée selon les jours restants avant péremption.
int suggestedDiscount(int? daysLeft) {
  if (daysLeft == null) return 10;
  if (daysLeft <= 7) return 30;
  if (daysLeft <= 15) return 20;
  return 15;
}

/// Agent « Promotions » : produits à mettre en vente flash ou en bon plan.
List<AgentFinding> promoAgent(List<Map<String, dynamic>> products, DateTime now) {
  final out = <AgentFinding>[];
  for (final p in products.where((p) => p['status']?.toString() == 'ACTIVE')) {
    final s = _stock(p);
    if (s.available <= 0) continue;
    final days = _daysLeft(p, now);
    final id = p['id'].toString();
    final name = p['name']?.toString() ?? 'Produit';
    if (days != null && days >= 0 && days <= 30) {
      out.add(AgentFinding(
        productId: id,
        productName: name,
        title: 'Vente flash −${suggestedDiscount(days)} %',
        advice: 'Date proche ($days j) et ${s.available} en stock : '
            'une remise évite la perte.',
        level: days <= 7 ? 2 : 1,
      ));
    } else if (s.available >= 50) {
      out.add(AgentFinding(
        productId: id,
        productName: name,
        title: 'Bon plan −${suggestedDiscount(null)} %',
        advice: 'Gros stock (${s.available}) : une offre limitée aide à le vendre.',
        level: 0,
      ));
    }
  }
  out.sort((a, b) => b.level.compareTo(a.level));
  return out;
}

class ShopAgentsPage extends ConsumerStatefulWidget {
  const ShopAgentsPage({super.key});

  @override
  ConsumerState<ShopAgentsPage> createState() => _ShopAgentsPageState();
}

class _ShopAgentsPageState extends ConsumerState<ShopAgentsPage> {
  late Future<List<Map<String, dynamic>>> _future = _load();

  Future<List<Map<String, dynamic>>> _load() async {
    final repo = ref.read(sellerProductsRepositoryProvider);
    final client = ref.read(supabaseProvider);
    if (repo == null) return const [];
    final products = await repo.products();
    if (client == null) return products;
    // Un produit à conditionnements garde son stock sur chaque conditionnement
    // actif : c'est ce stock-là que les clients peuvent acheter.
    final ids = [for (final p in products) p['id'].toString()];
    final activeVariants = <String, Set<String>>{};
    try {
      for (var i = 0; i < ids.length; i += 100) {
        final rows = await client
            .from('product_variants')
            .select('id,product_id')
            .eq('active', true)
            .inFilter('product_id', ids.sublist(i, i + 100 > ids.length ? ids.length : i + 100));
        for (final r in (rows as List).whereType<Map>()) {
          activeVariants
              .putIfAbsent(r['product_id'].toString(), () => <String>{})
              .add(r['id'].toString());
        }
      }
    } catch (_) {
      return products;
    }
    return Future.wait([
      for (final p in products)
        if (!activeVariants.containsKey(p['id'].toString()))
          Future.value(p)
        else
          repo
              .variantInventory(p['id'].toString())
              .then((rows) => withVariantStock(
                    p,
                    [
                      for (final r in rows)
                        if (activeVariants[p['id'].toString()]!
                            .contains(r['variant_id']?.toString()))
                          r,
                    ],
                    hasVariants: true,
                  ))
              .catchError((_) => p),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Agents de ma boutique'),
          bottom: const TabBar(tabs: [
            Tab(text: 'Stock'),
            Tab(text: 'Promotions'),
            Tab(text: 'Plus'),
          ]),
          actions: [
            IconButton(
              tooltip: 'Actualiser',
              icon: const Icon(Icons.refresh),
              onPressed: () => setState(() => _future = _load()),
            ),
          ],
        ),
        body: FutureBuilder<List<Map<String, dynamic>>>(
          future: _future,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snap.hasError) {
              return Center(
                child: TextButton(
                  onPressed: () => setState(() => _future = _load()),
                  child: const Text('Chargement impossible. Réessayer'),
                ),
              );
            }
            final products = snap.data ?? const <Map<String, dynamic>>[];
            final now = DateTime.now();
            return TabBarView(children: [
              _FindingList(
                findings: stockAgent(products, now),
                empty: 'Tout va bien : aucun stock à surveiller.',
              ),
              _FindingList(
                findings: promoAgent(products, now),
                empty: 'Aucune promotion à proposer pour le moment.',
                action: ('Créer une vente flash', '/seller/ventes-flash'),
              ),
              ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  ListTile(
                    leading: const Icon(Icons.auto_awesome),
                    title: const Text('Description et réponses clients (IA)'),
                    subtitle: const Text('Rédige les fiches et propose des réponses.'),
                    onTap: () => context.push('/seller/assistante-ia'),
                  ),
                  ListTile(
                    leading: const Icon(Icons.add_a_photo_outlined),
                    title: const Text('Créer un produit depuis une photo'),
                    subtitle: const Text('Ajoutez le produit, puis lancez l’analyse.'),
                    onTap: () => context.push('/seller/products'),
                  ),
                ],
              ),
            ]);
          },
        ),
      ),
    );
  }
}

class _FindingList extends StatelessWidget {
  const _FindingList({required this.findings, required this.empty, this.action});

  final List<AgentFinding> findings;
  final String empty;
  final (String, String)? action;

  @override
  Widget build(BuildContext context) {
    if (findings.isEmpty) {
      return Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(empty)));
    }
    const colors = [AppColors.green, AppColors.warning, AppColors.red];
    return ListView.separated(
      padding: const EdgeInsets.all(12),
      itemCount: findings.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, i) {
        final f = findings[i];
        return Card(
          child: ListTile(
            leading: Icon(Icons.circle, size: 14, color: colors[f.level]),
            title: Text('${f.productName} · ${f.title}',
                style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(f.advice),
            trailing: action == null
                ? null
                : TextButton(
                    onPressed: () => context.push(action!.$2),
                    child: Text(action!.$1),
                  ),
            onTap: () => context.push('/product/${f.productId}'),
          ),
        );
      },
    );
  }
}
