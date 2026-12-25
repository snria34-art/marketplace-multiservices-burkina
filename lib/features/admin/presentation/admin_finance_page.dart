import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/security/personal_code.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/format/fcfa_text.dart';
import '../../../core/format/error_text.dart';

/// Finances plateforme : soldes du grand livre, rapprochement, taux de commission.
class AdminFinancePage extends ConsumerStatefulWidget {
  const AdminFinancePage({super.key});

  @override
  ConsumerState<AdminFinancePage> createState() => _AdminFinancePageState();
}

class _AdminFinancePageState extends ConsumerState<AdminFinancePage> {
  late Future<List<Map<String, dynamic>>> _balances = _loadBalances();
  Map<String, dynamic>? _lastRun;
  bool _running = false;

  Future<List<Map<String, dynamic>>> _loadBalances() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    final rows = await client.rpc('admin_ledger_balances');
    if (rows is! List) return const [];
    return rows.map((r) => Map<String, dynamic>.from(r as Map)).toList();
  }

  Future<void> _reconcile() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    setState(() => _running = true);
    try {
      final raw = await client.rpc('admin_run_reconciliation');
      if (!mounted) return;
      setState(() {
        _lastRun = raw is Map ? Map<String, dynamic>.from(raw) : null;
        _balances = _loadBalances();
      });
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Rapprochement impossible. ${friendlyError(error)}')));
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  Future<void> _setGlobalRate() async {
    final result = await showDialog<(double, String)>(
      context: context,
      builder: (_) => const _RateDialog(),
    );
    if (!mounted || result == null) return;
    final ok = await confirmWithPersonalCode(
      context,
      ref,
      reason: 'Modifier le taux de commission',
    );
    if (!mounted || !ok) return;
    final client = ref.read(supabaseProvider);
    try {
      await client!.rpc('admin_set_commission_rule', params: {
        'p_scope': 'GLOBAL',
        'p_scope_id': null,
        'p_rate': result.$1,
        'p_note': result.$2,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Taux global de ${result.$1} % appliqué aux prochaines commandes.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Enregistrement impossible. ${friendlyError(error)}')));
    }
  }

  static const _issueLabels = {
    'journal_desequilibre': 'Écriture déséquilibrée',
    'solde_vendeur_ecart': 'Écart entre registre vendeur et grand livre',
    'paiement_non_comptabilise': 'Paiement confirmé non comptabilisé',
    'fonds_client_non_soldes': 'Commande clôturée avec argent client non soldé',
    'commission_globale_absente': 'Aucun taux de commission global',
  };

  @override
  Widget build(BuildContext context) {
    final issues = (_lastRun?['issues'] as List?) ?? const [];
    return Scaffold(
      appBar: AppBar(title: const Text('Finances plateforme')),
      body: RefreshIndicator(
        onRefresh: () async {
          setState(() => _balances = _loadBalances());
          await _balances;
        },
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _running ? null : _reconcile,
                    icon: const Icon(Icons.rule),
                    label: Text(_running ? 'Contrôle…' : 'Contrôler les comptes'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _setGlobalRate,
                    icon: const Icon(Icons.percent),
                    label: const Text('Taux de commission'),
                  ),
                ),
              ],
            ),
            if (_lastRun != null)
              Card(
                color: _lastRun!['ok'] == true
                    ? AppColors.greenSoft
                    : AppColors.redSoft,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _lastRun!['ok'] == true
                            ? 'Comptes équilibrés : aucun écart.'
                            : '${issues.length} point(s) à vérifier',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      for (final i in issues.whereType<Map>())
                        Text('• ${_issueLabels[i['type']] ?? i['type']}'
                            '${i['message'] != null ? ' : ${i['message']}' : ''}'),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 8),
            Text('Comptes', style: Theme.of(context).textTheme.titleLarge),
            FutureBuilder<List<Map<String, dynamic>>>(
              future: _balances,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: CircularProgressIndicator()),
                  );
                }
                if (snapshot.hasError) {
                  return Text('Chargement impossible. ${friendlyError(snapshot.error)}');
                }
                final rows = snapshot.data ?? const <Map<String, dynamic>>[];
                return Column(
                  children: [
                    for (final r in rows)
                      ListTile(
                        dense: true,
                        title: Text(r['account_name']?.toString() ?? ''),
                        subtitle: Text(r['account_code']?.toString() ?? ''),
                        trailing: Text(
                          fcfaText(r['balance']),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                  ],
                );
              },
            ),
            const SizedBox(height: 8),
            const Text(
              'Les écritures sont créées automatiquement (paiements, ventes, '
              'commissions, remboursements, versements) et ne peuvent pas être '
              'modifiées. Un contrôle complet tourne chaque nuit à 02 h 10.',
              style: TextStyle(fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}

class _RateDialog extends StatefulWidget {
  const _RateDialog();

  @override
  State<_RateDialog> createState() => _RateDialogState();
}

class _RateDialogState extends State<_RateDialog> {
  final _rate = TextEditingController();
  final _note = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _rate.dispose();
    _note.dispose();
    super.dispose();
  }

  void _save() {
    final rate = double.tryParse(_rate.text.trim().replaceAll(',', '.'));
    if (rate == null || rate < 0 || rate > 100) {
      setState(() => _error = 'Entre 0 et 100.');
      return;
    }
    if (_note.text.trim().length < 3) {
      setState(() => _error = 'Indiquez le motif.');
      return;
    }
    Navigator.pop(context, (rate, _note.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Taux de commission global'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _rate,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: 'Taux (%)',
              errorText: _error,
            ),
          ),
          TextField(
            controller: _note,
            decoration: const InputDecoration(labelText: 'Motif'),
          ),
          const SizedBox(height: 8),
          const Text(
            'S’applique aux commandes passées à partir de maintenant. '
            'Les taux par catégorie ou par fournisseur restent prioritaires.',
            style: TextStyle(fontSize: 12),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
        FilledButton(onPressed: _save, child: const Text('Enregistrer')),
      ],
    );
  }
}
