import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/format/fcfa_text.dart';

/// Mes coupons : coupons reçus (privés) et coupons de la plateforme.
/// Un appui copie le code, à saisir au paiement.
class MyCouponsPage extends ConsumerStatefulWidget {
  const MyCouponsPage({super.key});

  @override
  ConsumerState<MyCouponsPage> createState() => _MyCouponsPageState();
}

class _MyCouponsPageState extends ConsumerState<MyCouponsPage> {
  late Future<List<Map<String, dynamic>>> _future = _load();

  Future<List<Map<String, dynamic>>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    final data = await client.rpc('my_coupons');
    return [
      for (final c in (data is List ? data : const []))
        if (c is Map) Map<String, dynamic>.from(c),
    ];
  }

  String _amount(Map<String, dynamic> c) {
    final v = num.tryParse('${c['discount_value']}') ?? 0;
    return c['discount_type'] == 'PERCENT' ? '−${v.round()} %' : '−${amountText(v)} F';
  }

  String _state(Map<String, dynamic> c) {
    if (c['used'] == true) return 'Déjà utilisé';
    if (c['usable'] == true) return 'Utilisable';
    if (c['first_order_only'] == true) return 'Réservé à la première commande';
    return 'Expiré ou épuisé';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Mes coupons')),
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
                child: const Text('Erreur de chargement. Réessayer'),
              ),
            );
          }
          final list = snap.data ?? const [];
          if (list.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Aucun coupon pour le moment.\nLes boutiques et la plateforme '
                  'peuvent vous en offrir : vous serez prévenu par notification.',
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }
          return RefreshIndicator(
            onRefresh: () async => setState(() => _future = _load()),
            child: ListView.separated(
              padding: const EdgeInsets.all(12),
              itemCount: list.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (_, i) {
                final c = list[i];
                final usable = c['usable'] == true;
                final min = num.tryParse('${c['min_order_amount']}') ?? 0;
                final ends = DateTime.tryParse('${c['ends_at']}')?.toLocal();
                return Opacity(
                  opacity: usable ? 1 : 0.5,
                  child: Card(
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: !usable
                          ? null
                          : () async {
                              await Clipboard.setData(ClipboardData(text: '${c['code']}'));
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                                content: Text('Code ${c['code']} copié : collez-le au paiement.'),
                              ));
                            },
                      child: Row(
                        children: [
                          Container(
                            width: 104,
                            height: 96,
                            color: AppColors.red,
                            alignment: Alignment.center,
                            child: Text(
                              _amount(c),
                              style: const TextStyle(
                                  color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800),
                            ),
                          ),
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    c['scope'] == 'PLATFORM'
                                        ? 'Coupon Marketplace'
                                        : 'Coupon ${c['shop_name'] ?? 'boutique'}',
                                    style: const TextStyle(fontWeight: FontWeight.w700),
                                  ),
                                  Text(min > 0 ? 'Dès ${fcfaText(min)} d’achat' : 'Sans minimum'),
                                  if (c['first_order_only'] == true)
                                    const Text('Première commande'),
                                  Text(
                                    'Code ${c['code']} • ${_state(c)}'
                                    '${ends == null ? '' : ' • jusqu’au ${ends.day}/${ends.month}'}',
                                    style: const TextStyle(color: Colors.black54, fontSize: 12),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          if (usable)
                            const Padding(
                              padding: EdgeInsets.only(right: 12),
                              child: Icon(Icons.copy, color: AppColors.red),
                            ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}
