import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/format/error_text.dart';
import '../../../core/format/fcfa_text.dart';
import '../../../core/format/status_text.dart';

/// Rapport équipe (propriétaire, gérant) : ventes comptoir, commandes traitées,
/// écarts de caisse par personne ; caisses de la période.
class StaffReportPage extends ConsumerStatefulWidget {
  const StaffReportPage({super.key});

  @override
  ConsumerState<StaffReportPage> createState() => _StaffReportPageState();
}

class _StaffReportPageState extends ConsumerState<StaffReportPage> {
  int _days = 1;
  late Future<Map<String, dynamic>> _future = _load();

  static const _roles = {
    'OWNER': 'Propriétaire',
    'MANAGER': 'Gérant',
    'VENDEUR': 'Vendeur',
    'CAISSIER': 'Caissier',
    'PREPARATEUR': 'Préparateur',
    'LIVREUR': 'Livreur',
  };

  String _d(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  String _f(Object? v) => '${amountText(v)} F';

  Future<Map<String, dynamic>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const {};
    final today = DateTime.now().toUtc();
    final r = await client.rpc('seller_staff_report', params: {
      'p_from': _d(today.subtract(Duration(days: _days - 1))),
      'p_to': _d(today),
    });
    return r is Map ? Map<String, dynamic>.from(r) : const {};
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Rapport équipe')),
      body: FutureBuilder<Map<String, dynamic>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            final t = '${snap.error}';
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  t.contains('report_forbidden')
                      ? 'Rapport réservé au propriétaire et au gérant.'
                      : t.contains('agent_day_not_open')
                          ? 'Ouvrez d’abord votre journée.'
                          : friendlyError(snap.error),
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }
          final d = snap.data ?? const {};
          final people = (d['people'] as List? ?? const []).whereType<Map>().toList();
          final sessions = (d['cash_sessions'] as List? ?? const []).whereType<Map>().toList();
          final totals = d['totals'] is Map ? d['totals'] as Map : const {};
          return RefreshIndicator(
            onRefresh: () async => setState(() => _future = _load()),
            child: ListView(
              padding: const EdgeInsets.all(12),
              children: [
                SegmentedButton<int>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 1, label: Text('Aujourd’hui')),
                    ButtonSegment(value: 7, label: Text('7 jours')),
                    ButtonSegment(value: 30, label: Text('30 jours')),
                  ],
                  selected: {_days},
                  onSelectionChanged: (v) => setState(() {
                    _days = v.first;
                    _future = _load();
                  }),
                ),
                const SizedBox(height: 12),
                Card(
                  child: ListTile(
                    title: Text('Comptoir ${_f(totals['counter'])} · En ligne ${_f(totals['online'])}'),
                    subtitle: const Text('Les ventes au comptoir sont encaissées directement par la boutique.'),
                  ),
                ),
                const SizedBox(height: 8),
                const Text('Par personne', style: TextStyle(fontWeight: FontWeight.w700)),
                for (final p in people)
                  Card(
                    child: ListTile(
                      title: Text('${p['name']} · ${_roles[p['role']] ?? p['role']}'),
                      subtitle: Text(
                        'Comptoir : ${countText(p['counter_sales'], 'vente(s)')}, ${_f(p['counter_total'])}'
                        '${(p['voided'] as num? ?? 0) > 0 ? ', ${countText(p['voided'], 'annulée(s)')}' : ''}\n'
                        'Commandes : ${countText(p['orders_accepted'], 'acceptée(s)')}, ${countText(p['orders_ready'], 'prête(s)')}, '
                        '${countText(p['orders_refused'], 'refusée(s)')}'
                        '${(num.tryParse('${p['cash_difference']}') ?? 0) != 0 ? '\nÉcart de caisse : ${_f(p['cash_difference'])}' : ''}',
                      ),
                      isThreeLine: true,
                    ),
                  ),
                const SizedBox(height: 8),
                const Text('Caisses', style: TextStyle(fontWeight: FontWeight.w700)),
                if (sessions.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(8),
                    child: Text('Aucune caisse sur la période.'),
                  ),
                for (final s in sessions)
                  Card(
                    child: ListTile(
                      leading: Icon(
                        s['status'] == 'OPEN' ? Icons.lock_open : Icons.lock,
                        color: (num.tryParse('${s['difference']}') ?? 0) != 0 ? AppColors.danger : null,
                      ),
                      title: Text('${s['user_name'] ?? ''} · ${s['shop_name'] ?? ''}'),
                      subtitle: Text(
                        '${s['status'] == 'OPEN' ? 'Ouverte' : 'Clôturée'} · attendu ${_f(s['expected_cash'])}'
                        '${s['counted_cash'] == null ? '' : ' · compté ${_f(s['counted_cash'])}'}'
                        '${(num.tryParse('${s['difference']}') ?? 0) != 0 ? ' · écart ${_f(s['difference'])}' : ''}'
                        '${s['note'] == null ? '' : '\n${s['note']}'}',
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
