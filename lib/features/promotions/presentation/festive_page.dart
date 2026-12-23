import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/format/fcfa_text.dart';
import '../../../core/providers/repository_providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../catalog/presentation/widgets/product_grid.dart';
import 'promotions_page.dart' show PromoProductStrip;

/// Période des fêtes de fin d'année : du 1er décembre au 10 janvier.
/// Renvoie le titre à afficher, ou null hors saison (le bandeau disparaît).
String? festiveSeasonLabel(DateTime now) {
  final inDecember = now.month == 12;
  final earlyJanuary = now.month == 1 && now.day <= 10;
  if (!inDecember && !earlyJanuary) return null;
  return 'Fêtes de fin d’année';
}

/// Prochain 1er janvier à minuit (heure locale).
DateTime nextNewYear(DateTime now) => DateTime(now.year + 1);

/// « −10 % » ou « −1 000 FCFA », avec le minimum d'achat s'il y en a un.
String festiveCouponLabel(Map<String, dynamic> c) {
  final value = num.tryParse('${c['discount_value']}') ?? 0;
  final amount = c['discount_type'] == 'PERCENT' ? '−${percentText(value)} %' : '−${fcfaText(value)}';
  final min = num.tryParse('${c['min_order_amount']}') ?? 0;
  return min > 0 ? '$amount dès ${fcfaText(min)}' : amount;
}

/// « Disponible maintenant », « Disponible à 12 h », « Disponible demain à 9 h ».
String festiveCouponStart(DateTime start, DateTime now) {
  if (!start.isAfter(now)) return 'Disponible maintenant';
  final h = start.minute == 0 ? '${start.hour} h' : '${start.hour} h ${start.minute.toString().padLeft(2, '0')}';
  final sameDay = start.year == now.year && start.month == now.month && start.day == now.day;
  return sameDay ? 'Disponible à $h' : 'Disponible demain à $h';
}

/// Page promo des fêtes, façon Pinduoduo : coupons à heure fixe, classement
/// des baisses de prix, ventes flash et bonnes affaires.
class FestivePage extends ConsumerStatefulWidget {
  const FestivePage({super.key});

  @override
  ConsumerState<FestivePage> createState() => _FestivePageState();
}

class _FestivePageState extends ConsumerState<FestivePage> {
  late Future<List<Map<String, dynamic>>> _coupons = _loadCoupons();
  late Future<List<Map<String, dynamic>>> _drops = _loadDrops();
  late Future<List<Map<String, dynamic>>> _flash = _loadFlash();
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    // Le compte à rebours et les coupons « à heure fixe » se mettent à jour.
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<List<Map<String, dynamic>>> _loadCoupons() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    try {
      final data = await client.rpc('festive_coupons');
      return [
        for (final c in (data is List ? data : const []))
          if (c is Map) Map<String, dynamic>.from(c),
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<List<Map<String, dynamic>>> _loadDrops() async {
    try {
      return await ref.read(catalogRepositoryProvider)?.priceDrops(limit: 10) ?? const [];
    } catch (_) {
      return const [];
    }
  }

  Future<List<Map<String, dynamic>>> _loadFlash() async {
    try {
      return await ref.read(catalogRepositoryProvider)?.flashSale(limit: 10) ?? const [];
    } catch (_) {
      return const [];
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final left = nextNewYear(now).difference(now);
    return Scaffold(
      backgroundColor: const Color(0xFFF4F4F4),
      appBar: AppBar(title: const Text('Promo des fêtes')),
      body: RefreshIndicator(
        onRefresh: () async {
          setState(() {
            _coupons = _loadCoupons();
            _drops = _loadDrops();
            _flash = _loadFlash();
          });
          await _coupons;
        },
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [AppColors.red, AppColors.redDark],
                  ),
                ),
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 22),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      festiveSeasonLabel(now) ?? 'Bons plans',
                      style: const TextStyle(color: AppColors.yellow, fontSize: 18, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Bonne année ${now.month == 12 ? now.year + 1 : now.year}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 34,
                        height: 1.1,
                        fontWeight: FontWeight.w900,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                    const SizedBox(height: 6),
                    if (now.month == 12)
                      Text(
                        'Nouvel an dans ${left.inDays} j ${left.inHours % 24} h',
                        style: const TextStyle(color: Colors.white),
                      ),
                    const Text(
                      'Coupons à heure fixe, baisses de prix et ventes flash.',
                      style: TextStyle(color: Colors.white),
                    ),
                  ],
                ),
              ),
            ),
            SliverToBoxAdapter(child: _CouponsSection(future: _coupons, now: now)),
            SliverToBoxAdapter(
              child: PromoProductStrip(
                future: _drops,
                title: 'Top baisses de prix',
                subtitle: 'Prix en baisse',
                ranked: true,
              ),
            ),
            SliverToBoxAdapter(
              child: PromoProductStrip(
                future: _flash,
                title: 'Ventes flash',
                subtitle: 'Pour quelques heures',
                ranked: false,
              ),
            ),
            const RecommendedProductsSliver(title: 'Bonnes affaires des fêtes'),
          ],
        ),
      ),
    );
  }
}

class _CouponsSection extends StatelessWidget {
  const _CouponsSection({required this.future, required this.now});

  final Future<List<Map<String, dynamic>>> future;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Coupons à heure fixe',
              style: TextStyle(color: AppColors.red, fontSize: 20, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          const Text('Copiez le code et entrez-le au moment de payer.',
              style: TextStyle(fontSize: 12.5, color: AppColors.textMuted)),
          const SizedBox(height: 10),
          FutureBuilder<List<Map<String, dynamic>>>(
            future: future,
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              final coupons = snap.data ?? const [];
              if (coupons.isEmpty) {
                return const Text('Aucun coupon pour le moment. Les prochains coupons apparaîtront ici.');
              }
              return Column(
                children: [for (final c in coupons) _CouponRow(coupon: c, now: now)],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _CouponRow extends StatelessWidget {
  const _CouponRow({required this.coupon, required this.now});

  final Map<String, dynamic> coupon;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final start = DateTime.tryParse('${coupon['starts_at']}')?.toLocal() ?? now;
    final open = !start.isAfter(now);
    final code = '${coupon['code'] ?? ''}';
    final who = coupon['scope'] == 'SHOP' ? '${coupon['shop_name'] ?? 'Boutique'}' : 'Toute la plateforme';
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: open ? AppColors.yellowSoft : const Color(0xFFF1F1F1),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: open ? AppColors.yellow : const Color(0xFFDDDDDD)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(festiveCouponLabel(coupon),
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: AppColors.red)),
                Text(who, style: const TextStyle(fontSize: 12.5)),
                if (coupon['first_order_only'] == true)
                  const Text('Première commande seulement', style: TextStyle(fontSize: 12)),
                Text(festiveCouponStart(start, now),
                    style: TextStyle(fontSize: 12, color: open ? AppColors.green : AppColors.textMuted)),
              ],
            ),
          ),
          if (open && code.isNotEmpty)
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppColors.red),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: code));
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Code $code copié : entrez-le au moment de payer.')),
                  );
                }
              },
              child: Text(code),
            )
          else
            const OutlinedButton(onPressed: null, child: Text('Bientôt')),
        ],
      ),
    );
  }
}
