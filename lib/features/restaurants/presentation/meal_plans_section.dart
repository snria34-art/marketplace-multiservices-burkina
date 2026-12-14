import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/format/fcfa_text.dart';
import '../data/meal_plan_repository.dart';
import '../domain/meal_plan_rules.dart';

/// Forfaits mensuels d’un restaurant, affichés dans sa fiche. Le client choisit
/// un forfait, un créneau, le mode de service et une date de début.
class MealPlansSection extends ConsumerStatefulWidget {
  const MealPlansSection({
    super.key,
    required this.restaurantId,
    required this.restaurantName,
    required this.deliveryAvailable,
  });

  final String restaurantId;
  final String restaurantName;
  final bool deliveryAvailable;

  @override
  ConsumerState<MealPlansSection> createState() => _MealPlansSectionState();
}

class _MealPlansSectionState extends ConsumerState<MealPlansSection> {
  late Future<List<Map<String, dynamic>>> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<List<Map<String, dynamic>>> _load() {
    final repository = ref.read(mealPlanRepositoryProvider);
    return repository?.activePlans(widget.restaurantId) ??
        Future.value(const []);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Padding(
            padding: EdgeInsets.all(12),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        if (snapshot.hasError) {
          return const ListTile(
            title: Text('Forfaits indisponibles pour le moment.'),
          );
        }
        final plans = snapshot.data ?? const <Map<String, dynamic>>[];
        if (plans.isEmpty) {
          return const SizedBox.shrink();
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Text(
                'Forfaits mensuels',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            for (final plan in plans)
              _PlanTile(
                plan: plan,
                restaurantName: widget.restaurantName,
                deliveryAvailable: widget.deliveryAvailable,
              ),
          ],
        );
      },
    );
  }
}

class _PlanTile extends StatelessWidget {
  const _PlanTile({
    required this.plan,
    required this.restaurantName,
    required this.deliveryAvailable,
  });

  final Map<String, dynamic> plan;
  final String restaurantName;
  final bool deliveryAvailable;

  @override
  Widget build(BuildContext context) {
    final slots = mealSlotsOf(plan['slots']);
    final description = plan['description']?.toString() ?? '';
    final delivery = plan['delivery_offered'] == true && deliveryAvailable;
    final fee = mealInt(plan['delivery_fee']);
    final lines = [
      '${fcfaText(plan['price_per_month'])} par mois',
      if (description.isNotEmpty) description,
      'Créneaux : ${slots.map(mealSlotLabel).join(', ')}',
      if (delivery)
        (fee == 0 ? 'Livraison incluse' : 'Livraison : ${fcfaText(fee)} par jour')
      else
        'À emporter uniquement',
    ];
    return ListTile(
      isThreeLine: true,
      title: Text(plan['name']?.toString() ?? 'Forfait'),
      subtitle: Text(lines.join('\n')),
      trailing: FilledButton(
        onPressed: slots.isEmpty ? null : () => _subscribe(context),
        child: const Text('S’abonner'),
      ),
    );
  }

  Future<void> _subscribe(BuildContext context) async {
    final done = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _SubscribeSheet(
        plan: plan,
        restaurantName: restaurantName,
        deliveryAvailable: deliveryAvailable,
      ),
    );
    if (done == true && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Abonnement enregistré. Réglez le restaurant : il confirmera votre paiement.',
          ),
        ),
      );
    }
  }
}

class _SubscribeSheet extends ConsumerStatefulWidget {
  const _SubscribeSheet({
    required this.plan,
    required this.restaurantName,
    required this.deliveryAvailable,
  });

  final Map<String, dynamic> plan;
  final String restaurantName;
  final bool deliveryAvailable;

  @override
  ConsumerState<_SubscribeSheet> createState() => _SubscribeSheetState();
}

class _SubscribeSheetState extends ConsumerState<_SubscribeSheet> {
  final TextEditingController _address = TextEditingController();
  late final List<String> _slots;
  late final int _price;
  late final int _feePerDay;
  late final bool _canDeliver;
  late final DateTime _first;
  late final DateTime _last;
  late DateTime _start;
  String? _slot;
  String _mode = 'PICKUP';
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _slots = mealSlotsOf(widget.plan['slots']);
    _slot = _slots.isEmpty ? null : _slots.first;
    _price = mealInt(widget.plan['price_per_month']);
    _feePerDay = mealInt(widget.plan['delivery_fee']);
    _canDeliver =
        widget.plan['delivery_offered'] == true && widget.deliveryAvailable;
    final window = mealStartWindow(DateTime.now());
    _first = window.first;
    _last = window.last;
    _start = _first;
  }

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  Future<void> _pickStart() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _start,
      firstDate: _first,
      lastDate: _last,
    );
    if (picked != null && mounted) {
      setState(() => _start = mealDay(picked));
    }
  }

  Future<void> _submit() async {
    final slot = _slot;
    if (slot == null) {
      setState(() => _error = 'Choisissez un créneau.');
      return;
    }
    final address = _address.text.trim();
    if (_mode == 'DELIVERY' && address.length < 5) {
      setState(() {
        _error = 'Indiquez l’adresse de livraison (au moins 5 caractères).';
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final repository = ref.read(mealPlanRepositoryProvider);
      if (repository == null) {
        throw StateError('Connexion indisponible.');
      }
      await repository.subscribe(
        planId: widget.plan['id'].toString(),
        slotTime: slot,
        deliveryMode: _mode,
        address: _mode == 'DELIVERY' ? address : null,
        startDate: _start,
      );
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = mealErrorMessage(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final end = mealSubscriptionEnd(_start);
    final days = mealDeliveryDays(_start, end).length;
    final delivery = _mode == 'DELIVERY';
    final total = mealSubscriptionTotal(
      pricePerMonth: _price,
      deliveryFeePerDay: _feePerDay,
      delivery: delivery,
      days: days,
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        8,
        16,
        16 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Forfait ${widget.plan['name'] ?? ''} · ${widget.restaurantName}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text('${fcfaText(_price)} par mois'),
            const SizedBox(height: 16),
            const Text('Créneau'),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final slot in _slots)
                  ChoiceChip(
                    label: Text(mealSlotLabel(slot)),
                    selected: _slot == slot,
                    onSelected:
                        _busy ? null : (_) => setState(() => _slot = slot),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            const Text('Mode de service'),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('À emporter'),
                  selected: _mode == 'PICKUP',
                  onSelected: _busy
                      ? null
                      : (_) => setState(() => _mode = 'PICKUP'),
                ),
                if (_canDeliver)
                  ChoiceChip(
                    label: const Text('Livraison'),
                    selected: _mode == 'DELIVERY',
                    onSelected: _busy
                        ? null
                        : (_) => setState(() => _mode = 'DELIVERY'),
                  ),
              ],
            ),
            if (delivery) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _address,
                enabled: !_busy,
                decoration: const InputDecoration(
                  labelText: 'Adresse de livraison',
                  hintText: 'Quartier, repère, numéro de maison',
                ),
              ),
            ],
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: _busy ? null : _pickStart,
              icon: const Icon(Icons.event_outlined),
              label: Text('Début : ${mealDateLabel(_start)}'),
            ),
            const SizedBox(height: 8),
            Text(
              'Du ${mealDateLabel(_start)} au ${mealDateLabel(end)} · '
              '$days livraisons',
            ),
            const SizedBox(height: 4),
            Text('Total : ${fcfaText(total)}, à payer au restaurant'),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _busy || _slot == null ? null : _submit,
              child: Text(_busy ? 'Envoi…' : 'Confirmer l’abonnement'),
            ),
          ],
        ),
      ),
    );
  }
}
