import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/format/fcfa_text.dart';
import '../../../core/providers/repository_providers.dart';
import '../../../core/widgets/main_bottom_bar.dart';
import '../../catalog/presentation/widgets/product_grid.dart';

/// Page « BONS » : réductions actives des boutiques, puis fil de produits.
class PromotionsPage extends ConsumerStatefulWidget {
  const PromotionsPage({super.key});

  @override
  ConsumerState<PromotionsPage> createState() => _PromotionsPageState();
}

class _PromotionsPageState extends ConsumerState<PromotionsPage> {
  late Future<List<Map<String, dynamic>>> _future = _load();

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
      'PERCENT' || 'FLASH' => '−${percentText(v)} %',
      'FIXED' => '−${fcfaText(v)}',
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
          final next = _load();
          setState(() => _future = next);
          await next;
        },
        child: CustomScrollView(
          slivers: [
            // ---- En-tête rose
            SliverToBoxAdapter(
              child: Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFFFFD6DE), Color(0xFFFF8FA3)],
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
                        color: Color(0xFFC2185B),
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
                      'Réductions actives dans les boutiques de la plateforme.',
                      style: TextStyle(color: Color(0xFF7A1438)),
                    ),
                  ],
                ),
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
                    return Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        snapshot.hasError
                            ? 'Les réductions n’ont pas pu être chargées.'
                            : 'Aucune réduction active pour le moment.',
                        textAlign: TextAlign.center,
                      ),
                    );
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
                            color: Color(0xFFE5322D),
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
                                  color: const Color(0xFFFFF4E5),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: const Color(0xFFF5D7A8)),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _amount(p),
                                      style: const TextStyle(
                                        fontSize: 26,
                                        fontWeight: FontWeight.w900,
                                        color: Color(0xFFE5322D),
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
                                          fontSize: 12, color: Color(0xFFE5322D)),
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
