import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/repository_providers.dart';
import '../data/seller_repository.dart';
import '../../../core/format/fcfa_text.dart';

final sellerFinanceRepositoryProvider = Provider<SellerRepository?>((ref) {
  final client = ref.watch(supabaseProvider);
  return client == null ? null : SellerRepository(client);
});

class SellerFinancePage extends ConsumerStatefulWidget {
  const SellerFinancePage({super.key});

  @override
  ConsumerState<SellerFinancePage> createState() => _SellerFinancePageState();
}

class _SellerFinancePageState extends ConsumerState<SellerFinancePage> {
  late Future<_FinanceSnapshot> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<_FinanceSnapshot> _load() async {
    final repo = ref.read(sellerFinanceRepositoryProvider);
    if (repo == null) {
      throw StateError('Authentification requise.');
    }
    final sellerId = await repo.sellerId();
    if (sellerId == null) {
      throw StateError('Compte vendeur introuvable.');
    }

    final results = await Future.wait<dynamic>([
      repo.balance(sellerId),
      repo.payouts(sellerId),
      repo.client
          .from('seller_ledger')
          .select('entry_type,amount,currency,reference_id,created_at')
          .eq('seller_id', sellerId)
          .order('created_at', ascending: false)
          .limit(100),
    ]);
    final ledger = results[2] as List;

    // Soldes détaillés calculés depuis les écritures (si le serveur les fournit).
    Map<String, dynamic>? breakdown;
    try {
      final raw = await repo.client.rpc('my_seller_balance');
      if (raw is Map) breakdown = Map<String, dynamic>.from(raw);
    } catch (_) {
      breakdown = null;
    }

    return _FinanceSnapshot(
      breakdown: breakdown,
      balance: results[0] as num,
      payouts: results[1] as List<Map<String, dynamic>>,
      ledger: ledger
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList(),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Finance vendeur'),
        actions: [
          IconButton(
            onPressed: () => setState(() => _future = _load()),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: FutureBuilder<_FinanceSnapshot>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'Impossible de charger les informations financières. Réessayez.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: () => setState(() => _future = _load()),
                      icon: const Icon(Icons.refresh),
                      label: const Text('Réessayer'),
                    ),
                  ],
                ),
              ),
            );
          }

          final data = snapshot.data;
          if (data == null) return const SizedBox.shrink();

          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              _BalanceCard(balance: data.balance, breakdown: data.breakdown),
              const SizedBox(height: 12),
              Text(
                'Demandes de paiement',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              if (data.payouts.isEmpty)
                const Text('Aucune demande de paiement.')
              else
                ...data.payouts.map(
                  (row) => Card(
                    child: ListTile(
                      leading: Icon(switch (row['status']?.toString()) {
                        'PAID' => Icons.check_circle_outline,
                        'FAILED' => Icons.error_outline,
                        _ => Icons.hourglass_empty,
                      }),
                      title: Text(
                        '${fcfaText(row['amount'])} • ${payoutStatusText(row['status'])}',
                      ),
                      subtitle: Text(payoutDetailsText(row)),
                    ),
                  ),
                ),
              const SizedBox(height: 12),
              Text(
                'Journal financier',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              ...data.ledger.map(
                (row) => ListTile(
                  leading: const Icon(Icons.receipt_long_outlined),
                  title: Text(_entryLabels[row['entry_type']] ??
                      row['entry_type']?.toString() ??
                      '-'),
                  subtitle: Text(_date(row['created_at'])),
                  trailing: Text(
                    fcfaText(row['amount']),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _FinanceSnapshot {
  const _FinanceSnapshot({
    required this.breakdown,
    required this.balance,
    required this.payouts,
    required this.ledger,
  });

  final Map<String, dynamic>? breakdown;
  final num balance;
  final List<Map<String, dynamic>> payouts;
  final List<Map<String, dynamic>> ledger;
}

const _entryLabels = {
  'SALE': 'Vente',
  'COMMISSION': 'Commission plateforme',
  'REFUND': 'Remboursement client',
  'COMMISSION_REVERSAL': 'Commission rendue',
  'SALE_REVERSAL': 'Vente annulée',
  'PAYOUT': 'Versement demandé',
  'PAYOUT_REVERSAL': 'Versement échoué (recrédité)',
  'ADJUSTMENT': 'Ajustement',
  'COUPON': 'Coupon de la boutique',
  'DELIVERY': 'Livraison payée par la boutique',
};

const _payoutLabels = {
  'PENDING': 'En attente',
  'PAID': 'Payé',
  'FAILED': 'Échoué',
};

const _payoutProviderLabels = {
  'ORANGE_MONEY': 'Orange Money',
  'WAVE': 'Wave',
  'MOOV_MONEY': 'Moov Money',
};

/// « En attente », « Payé » ou « Échoué ».
String payoutStatusText(Object? status) =>
    _payoutLabels[status?.toString()] ?? 'En attente';

/// Détails d'une demande de versement : moyen, dates, référence ou motif.
String payoutDetailsText(Map<String, dynamic> row) {
  final status = row['status']?.toString();
  final provider = _payoutProviderLabels[row['provider']?.toString()] ??
      row['provider']?.toString() ??
      'Mobile Money';
  final requested = _date(row['requested_at']);
  final reason = row['failure_reason']?.toString().trim() ?? '';
  final reference = row['provider_reference']?.toString().trim() ?? '';
  return [
    provider,
    if (requested != '-') 'Demandé le $requested',
    if (status == 'PAID' && _date(row['paid_at']) != '-')
      'Payé le ${_date(row['paid_at'])}',
    if (status == 'PAID' && reference.isNotEmpty) 'Référence : $reference',
    if (status == 'FAILED')
      reason.isEmpty
          ? 'Échoué : le montant est revenu sur votre solde.'
          : 'Motif : $reason. Le montant est revenu sur votre solde.',
  ].join('\n');
}

String _date(Object? value) {
  final d = DateTime.tryParse(value?.toString() ?? '')?.toLocal();
  if (d == null) return '-';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)}/${d.year} ${two(d.hour)}:${two(d.minute)}';
}

class _BalanceCard extends StatelessWidget {
  const _BalanceCard({required this.balance, required this.breakdown});

  final num balance;
  final Map<String, dynamic>? breakdown;

  @override
  Widget build(BuildContext context) {
    final b = breakdown;
    String f(Object? v) => fcfaText(v);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Disponible pour un versement'),
            Text(
              f(b?['payout_available'] ?? b?['available'] ?? balance),
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
            ),
            if (b != null) ...[
              const SizedBox(height: 8),
              _line('En attente (commandes en cours ou en délai de retour)', f(b['pending'])),
              _line('Bloqué : cash à la livraison non remis', f(b['cod_pending_remittance'])),
              _line('Ventes', f(b['gross_sales'])),
              _line('Commissions', '− ${f(b['commissions'])}'),
              _line('Remboursements', '− ${f(b['refunds'])}'),
              _line('Coupons de la boutique', '− ${f(b['coupons'])}'),
              if (b['delivery_paid_by_seller'] == true || ((b['deliveries'] as num?) ?? 0) > 0)
                _line('Livraisons payées par la boutique', '− ${f(b['deliveries'])}'),
              _line('Déjà versé', '− ${f(b['paid_out'])}'),
            ],
          ],
        ),
      ),
    );
  }

  Widget _line(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            Expanded(child: Text(label, style: const TextStyle(fontSize: 13))),
            Text(value, style: const TextStyle(fontSize: 13)),
          ],
        ),
      );
}
