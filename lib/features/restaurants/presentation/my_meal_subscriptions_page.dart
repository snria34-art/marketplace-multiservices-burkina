import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/format/fcfa_text.dart';
import '../data/meal_plan_repository.dart';
import '../domain/meal_plan_rules.dart';

/// Abonnements aux forfaits du client : statut, montant et annulation.
class MyMealSubscriptionsPage extends ConsumerStatefulWidget {
  const MyMealSubscriptionsPage({super.key});

  @override
  ConsumerState<MyMealSubscriptionsPage> createState() =>
      _MyMealSubscriptionsPageState();
}

class _MyMealSubscriptionsPageState
    extends ConsumerState<MyMealSubscriptionsPage> {
  late Future<List<Map<String, dynamic>>> _future;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<List<Map<String, dynamic>>> _load() {
    final repository = ref.read(mealPlanRepositoryProvider);
    return repository?.myMealSubscriptions() ?? Future.value(const []);
  }

  void _refresh() {
    setState(() {
      _future = _load();
    });
  }

  Future<void> _cancel(Map<String, dynamic> row) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Annuler cet abonnement ?'),
        content: const Text('Cette action est définitive.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Non'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Oui, annuler'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final repository = ref.read(mealPlanRepositoryProvider);
    if (repository == null) return;
    setState(() => _busy = true);
    try {
      await repository.cancelSubscription(row['id'].toString());
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Abonnement annulé.')),
      );
      _refresh();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(mealErrorMessage(error))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Mes forfaits')),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return const Center(
              child: Text('Impossible de charger vos abonnements.'),
            );
          }
          final rows = snapshot.data ?? const <Map<String, dynamic>>[];
          if (rows.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Vous n’avez aucun abonnement. Choisissez un forfait dans la fiche d’un restaurant.',
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.all(12),
            itemCount: rows.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (_, index) => _SubscriptionCard(
              row: rows[index],
              busy: _busy,
              onCancel: () => _cancel(rows[index]),
            ),
          );
        },
      ),
    );
  }
}

class _SubscriptionCard extends StatelessWidget {
  const _SubscriptionCard({
    required this.row,
    required this.busy,
    required this.onCancel,
  });

  final Map<String, dynamic> row;
  final bool busy;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final status = '${row['status']}';
    final mode = '${row['delivery_mode']}';
    final delivery = mode == 'DELIVERY';
    final address = row['delivery_address']?.toString() ?? '';
    final start = parseMealDate(row['start_date']);
    final end = parseMealDate(row['end_date']);
    final days =
        start == null || end == null ? 0 : mealDeliveryDays(start, end).length;
    final total = mealSubscriptionTotal(
      pricePerMonth: mealInt(row['price_per_month']),
      deliveryFeePerDay: mealInt(row['delivery_fee']),
      delivery: delivery,
      days: days,
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${row['restaurant_name'] ?? 'Restaurant'} · ${row['plan_name'] ?? 'Forfait'}',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Text(
              '${mealSlotLabel('${row['slot_time']}')} · ${mealDeliveryModeLabel(mode)}',
            ),
            if (delivery && address.isNotEmpty) Text('Adresse : $address'),
            Text(
              'Du ${mealDateLabel(start)} au ${mealDateLabel(end)} · '
              '$days livraisons',
            ),
            Text('Total : ${fcfaText(total)}'),
            Text('Statut : ${mealSubscriptionStatusLabel(status)}'),
            if (status == 'EN_ATTENTE_PAIEMENT')
              const Text('Réglez le restaurant : il confirmera votre paiement.'),
            if (status != 'ANNULE')
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: busy ? null : onCancel,
                  child: const Text('Annuler l’abonnement'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
