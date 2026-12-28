import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:go_router/go_router.dart';

import '../../../core/format/fcfa_text.dart';
import '../../../core/providers/repository_providers.dart';
import '../../catalog/data/catalog_repository.dart';
import '../../../core/widgets/main_bottom_bar.dart';
import '../../catalog/presentation/widgets/product_grid.dart';
import '../../../core/theme/app_colors.dart';
import 'festive_page.dart' show festiveSeasonLabel;

/// Page « BONS » : raccourcis, coupons du client, classement des baisses de
/// prix, ventes flash, réductions des boutiques, puis fil de produits.
class PromotionsPage extends ConsumerStatefulWidget {
  const PromotionsPage({super.key});

  @override
  ConsumerState<PromotionsPage> createState() => _PromotionsPageState();
}

class _PromotionsPageState extends ConsumerState<PromotionsPage> {
  late Future<List<Map<String, dynamic>>> _future = _load();
  late Future<List<Map<String, dynamic>>> _drops = _loadDrops();
  late Future<List<Map<String, dynamic>>> _flash = _loadFlash();
  late Future<int> _coupons = _loadCoupons();

  Future<List<Map<String, dynamic>>> _loadDrops() async {
    final catalog = ref.read(catalogRepositoryProvider);
    if (catalog == null) return const [];
    try {
      return await catalog.priceDrops(limit: 10);
    } catch (_) {
      return const [];
    }
  }

  Future<List<Map<String, dynamic>>> _loadFlash() async {
    final catalog = ref.read(catalogRepositoryProvider);
    if (catalog == null) return const [];
    try {
      return await catalog.flashSale(limit: 10);
    } catch (_) {
      return const [];
    }
  }

  /// Nombre de coupons encore utilisables par le client connecté.
  Future<int> _loadCoupons() async {
    final client = ref.read(supabaseProvider);
    if (client?.auth.currentUser == null) return 0;
    try {
      final data = await client!.rpc('my_coupons');
      return [
        for (final c in (data is List ? data : const []))
          if (c is Map && c['usable'] == true) c,
      ].length;
    } catch (_) {
      return 0;
    }
  }

  void _reloadAll() {
    _future = _load();
    _drops = _loadDrops();
    _flash = _loadFlash();
    _coupons = _loadCoupons();
  }

  Future<List<Map<String, dynamic>>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    final now = DateTime.now().toUtc().toIso8601String();
    final rows = await client
        .from('promotions')
        .select('id,shop_id,name,promotion_type,value,starts_at,ends_at,shops(name)')
        .eq('active', true)
        .lte('starts_at', now)
        .gte('ends_at', now)
        .order('ends_at', ascending: true)
        .limit(100);
    return (rows as List).map((r) => Map<String, dynamic>.from(r as Map)).toList();
  }

  static String _amount(Map<String, dynamic> p) {
    final v = num.tryParse(p['value']?.toString() ?? '') ?? 0;
    return switch (p['promotion_type']) {
      'PERCENT' || 'FLASH' => '−${v.round()} %',
      'FIXED' => '−${amountText(v)} F',
      _ => 'Lot',
    };
  }

  static String _until(Object? raw) {
    final d = DateTime.tryParse(raw?.toString() ?? '')?.toLocal();
    if (d == null) return '';
    final left = d.difference(DateTime.now());
    if (left.inHours < 24) return 'Se termine dans ${left.inHours} h';
    return 'Jusqu’au ${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4F4F4),
      bottomNavigationBar: const MainBottomBar(current: MainTab.deals),
      body: RefreshIndicator(
        onRefresh: () async {
          setState(_reloadAll);
          await _future;
        },
        child: CustomScrollView(
          slivers: [
            // ---- En-tête rouge (texte blanc et jaune)
            SliverToBoxAdapter(
              child: Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [AppColors.red, AppColors.redDark],
                  ),
                ),
                padding: EdgeInsets.fromLTRB(
                    20, MediaQuery.paddingOf(context).top + 20, 20, 24),
                child: const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Réductions du jour',
                      style: TextStyle(
                        color: AppColors.yellow,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    SizedBox(height: 4),
                    Text(
                      'BONS',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 52,
                        height: 1,
                        fontWeight: FontWeight.w900,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                    SizedBox(height: 6),
                    Text(
                      'Coupons, ventes flash et baisses de prix des boutiques.',
                      style: TextStyle(color: Colors.white),
                    ),
                  ],
                ),
              ),
            ),
            // ---- Bandeau des fêtes (1er décembre – 10 janvier)
            if (festiveSeasonLabel(DateTime.now()) != null)
              SliverToBoxAdapter(
                child: InkWell(
                  onTap: () => context.push('/fetes'),
                  child: Container(
                    margin: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.yellow,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.celebration, color: AppColors.red, size: 30),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(festiveSeasonLabel(DateTime.now())!,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w900, fontSize: 16, color: AppColors.onYellow)),
                              const Text('Coupons à heure fixe et promos du Nouvel an',
                                  style: TextStyle(color: AppColors.onYellow)),
                            ],
                          ),
                        ),
                        const Icon(Icons.chevron_right, color: AppColors.onYellow),
                      ],
                    ),
                  ),
                ),
              ),
            // ---- Raccourcis
            SliverToBoxAdapter(child: _Shortcuts(coupons: _coupons)),
            // ---- Classement des baisses de prix
            SliverToBoxAdapter(
              child: PromoProductStrip(
                future: _drops,
                title: 'Top baisses de prix',
                subtitle: 'Prix en baisse',
                ranked: true,
              ),
            ),
            // ---- Ventes flash
            SliverToBoxAdapter(
              child: PromoProductStrip(
                future: _flash,
                title: 'Ventes flash',
                subtitle: 'Pour quelques heures',
                ranked: false,
              ),
            ),
            // ---- Bons actifs
            SliverToBoxAdapter(
              child: FutureBuilder<List<Map<String, dynamic>>>(
                future: _future,
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(child: CircularProgressIndicator()),
                    );
                  }
                  final promos = snapshot.data ?? const [];
                  if (snapshot.hasError || promos.isEmpty) {
                    return const SizedBox.shrink();
                  }
                  return Container(
                    margin: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Bons des boutiques',
                          style: TextStyle(
                            color: AppColors.red,
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 10),
                        SizedBox(
                          height: 126,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: promos.length,
                            separatorBuilder: (_, _) => const SizedBox(width: 10),
                            itemBuilder: (_, i) {
                              final p = promos[i];
                              final shop = p['shops'] is Map
                                  ? (p['shops'] as Map)['name']?.toString()
                                  : null;
                              return Container(
                                width: 150,
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: AppColors.yellowSoft,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: AppColors.yellow),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _amount(p),
                                      style: const TextStyle(
                                        fontSize: 26,
                                        fontWeight: FontWeight.w900,
                                        color: AppColors.red,
                                      ),
                                    ),
                                    Text(
                                      p['name']?.toString() ?? 'Réduction',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontWeight: FontWeight.w600),
                                    ),
                                    if (shop != null)
                                      Text(shop,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                              fontSize: 12, color: Color(0xFF757575))),
                                    const Spacer(),
                                    Text(
                                      _until(p['ends_at']),
                                      style: const TextStyle(
                                          fontSize: 12, color: AppColors.red),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            const RecommendedProductsSliver(title: 'Bonnes affaires pour vous'),
          ],
        ),
      ),
    );
  }
}


/// Cinq raccourcis vers les pages qui font économiser.
class _Shortcuts extends StatelessWidget {
  const _Shortcuts({required this.coupons});

  final Future<int> coupons;

  @override
  Widget build(BuildContext context) {
    Widget tile(String big, String label, VoidCallback onTap, {String? badge}) {
      return Expanded(
        child: InkWell(
          onTap: onTap,
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 3),
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.yellowSoft,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(big,
                    style: const TextStyle(
                        fontSize: 22, fontWeight: FontWeight.w900, color: AppColors.red)),
                const SizedBox(height: 4),
                Text(label,
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        fontSize: 11.5, height: 1.15, fontWeight: FontWeight.w700, color: AppColors.redDark)),
                if (badge != null)
                  Container(
                    margin: const EdgeInsets.only(top: 4),
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppColors.red,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(badge,
                        maxLines: 1,
                        style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w600)),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.fromLTRB(9, 12, 9, 0),
      child: FutureBuilder<int>(
        future: coupons,
        builder: (context, snap) {
          final n = snap.data ?? 0;
          return IntrinsicHeight(
            child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              tile('🎟️', 'Mes coupons', () => context.push('/mes-coupons'),
                  badge: n > 0 ? '$n' : null),
              tile('👥', 'Achat groupé', () => context.push('/group-buy')),
              tile('🏆', 'Top ventes', () => context.push('/top-ventes')),
              tile('🎁', 'Parrainage', () => context.push('/parrainage')),
              tile('⏳', 'Expiration', () => context.push('/expiry')),
            ],
          ),
          );
        },
      ),
    );
  }
}

/// Bande de produits : classement des baisses de prix ou ventes flash.
/// Cachée quand elle est vide.
class PromoProductStrip extends ConsumerWidget {
  const PromoProductStrip({
    super.key,
    required this.future,
    required this.title,
    required this.subtitle,
    required this.ranked,
  });

  final Future<List<Map<String, dynamic>>> future;
  final String title;
  final String subtitle;
  final bool ranked;

  static const _red = AppColors.red;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final catalog = ref.read(catalogRepositoryProvider);
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: future,
      builder: (context, snap) {
        final items = snap.data ?? const <Map<String, dynamic>>[];
        if (items.isEmpty) return const SizedBox.shrink();
        return Container(
          margin: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(title,
                        style: const TextStyle(
                            color: _red, fontSize: 18, fontWeight: FontWeight.w800)),
                  ),
                  Text(subtitle, style: const TextStyle(color: Color(0xFF9E9E9E))),
                ],
              ),
              const SizedBox(height: 10),
              SizedBox(
                height: 196,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: items.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 10),
                  itemBuilder: (context, i) {
                    final p = items[i];
                    final path = firstProductImagePath(p);
                    final drop = priceDropOf(p);
                    return InkWell(
                      onTap: () => context.push('/product/${p['id']}'),
                      child: SizedBox(
                        width: 120,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Stack(
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: SizedBox(
                                    width: 120,
                                    height: 110,
                                    child: FutureBuilder<String?>(
                                      future: path == null || catalog == null
                                          ? Future.value(null)
                                          : catalog.productImageUrl(path),
                                      builder: (context, img) {
                                        final url = img.data;
                                        if (url == null || url.isEmpty) {
                                          return Container(
                                            color: const Color(0xFFF3F3F3),
                                            child: const Icon(Icons.image_outlined,
                                                color: Color(0xFFBDBDBD)),
                                          );
                                        }
                                        return Image.network(url, fit: BoxFit.cover, cacheWidth: 300);
                                      },
                                    ),
                                  ),
                                ),
                                if (ranked)
                                  Positioned(
                                    right: 0,
                                    top: 0,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                      decoration: const BoxDecoration(
                                        color: AppColors.yellow,
                                        borderRadius: BorderRadius.only(
                                          topRight: Radius.circular(8),
                                          bottomLeft: Radius.circular(8),
                                        ),
                                      ),
                                      child: Text(rankLabel(i + 1),
                                          style: const TextStyle(
                                              fontWeight: FontWeight.w800,
                                              color: AppColors.onYellow)),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(p['name']?.toString() ?? 'Produit',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13)),
                            const SizedBox(height: 4),
                            Text(fcfaText(p['price']),
                                style: const TextStyle(
                                    color: _red, fontWeight: FontWeight.w800)),
                            if (drop > 0)
                              Container(
                                margin: const EdgeInsets.only(top: 3),
                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                decoration: BoxDecoration(
                                  color: AppColors.redSoft,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text('−${fcfaText(drop)}',
                                    style: const TextStyle(color: _red, fontSize: 12)),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// « 1er », « 2e », « 3e »…
String rankLabel(int rank) => rank == 1 ? '1er' : '${rank}e';
