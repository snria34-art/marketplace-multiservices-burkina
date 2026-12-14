import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/format/fcfa_text.dart';
import '../data/meal_plan_repository.dart';
import '../domain/meal_plan_rules.dart';

/// Espace restaurant : forfaits mensuels, livraisons du jour et abonnements.
/// Le restaurant voit le nom du client et l’adresse de livraison, jamais son téléphone.
class SellerMealPlansPage extends ConsumerStatefulWidget {
  const SellerMealPlansPage({super.key, required this.restaurantId});

  final String restaurantId;

  @override
  ConsumerState<SellerMealPlansPage> createState() =>
      _SellerMealPlansPageState();
}

class _SellerMealPlansPageState extends ConsumerState<SellerMealPlansPage> {
  DateTime _day = mealDay(DateTime.now());
  late Future<List<Map<String, dynamic>>> _plans;
  late Future<List<Map<String, dynamic>>> _dayRows;
  late Future<List<Map<String, dynamic>>> _subscriptions;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Recharge les trois listes : forfaits, livraisons du jour, abonnements.
  void _load() {
    final repository = ref.read(mealPlanRepositoryProvider);
    final id = widget.restaurantId;
    _plans = repository?.allPlans(id) ?? Future.value(const []);
    _dayRows = repository?.dayList(id, _day) ?? Future.value(const []);
    _subscriptions =
        repository?.sellerSubscriptions(id) ?? Future.value(const []);
  }

  void _refresh() {
    setState(_load);
  }

  /// Exécute une action, affiche le résultat, puis recharge les listes.
  Future<void> _run(Future<void> Function() action, String success) async {
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(success)));
      _refresh();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(mealErrorMessage(error))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _mark(Map<String, dynamic> row, String status) async {
    final repository = ref.read(mealPlanRepositoryProvider);
    if (repository == null) return;
    await _run(
      () => repository.markDelivery(
        subscriptionId: row['id'].toString(),
        day: _day,
        status: status,
      ),
      status == 'LIVRE' ? 'Livraison enregistrée.' : 'Absence enregistrée.',
    );
  }

  Future<void> _confirmPayment(Map<String, dynamic> row) async {
    final repository = ref.read(mealPlanRepositoryProvider);
    if (repository == null) return;
    await _run(
      () => repository.confirmPayment(row['id'].toString()),
      'Paiement confirmé : l’abonnement est actif.',
    );
  }

  Future<void> _cancelSubscription(Map<String, dynamic> row) async {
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
    if (confirmed != true) return;
    final repository = ref.read(mealPlanRepositoryProvider);
    if (repository == null) return;
    await _run(
      () => repository.cancelSubscription(row['id'].toString()),
      'Abonnement annulé.',
    );
  }

  Future<void> _editPlan(Map<String, dynamic>? plan) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _PlanForm(restaurantId: widget.restaurantId, plan: plan),
    );
    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Forfait enregistré.')),
      );
      _refresh();
    }
  }

  Future<void> _pickDay() async {
    final today = mealDay(DateTime.now());
    final picked = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: DateTime(today.year, today.month - 2, 1),
      lastDate: DateTime(today.year + 1, today.month, today.day),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _day = mealDay(picked);
      _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.restaurantId.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('Forfaits mensuels')),
        body: const Center(child: Text('Restaurant introuvable.')),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Forfaits mensuels')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _busy ? null : () => _editPlan(null),
        icon: const Icon(Icons.add),
        label: const Text('Nouveau forfait'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 96),
        children: [
          _heading('Mes forfaits'),
          _futureList(_plans, _plansList),
          _heading('Livraisons du jour'),
          _dayBar(),
          _futureList(_dayRows, _dayRowsList),
          _heading('Abonnements'),
          _futureList(_subscriptions, _subscriptionsList),
        ],
      ),
    );
  }

  Widget _heading(String text) {
    return Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 8),
      child: Text(text, style: Theme.of(context).textTheme.titleMedium),
    );
  }

  Widget _dayBar() {
    return Row(
      children: [
        Expanded(child: Text('Jour : ${mealDateLabel(_day)}')),
        OutlinedButton.icon(
          onPressed: _busy ? null : _pickDay,
          icon: const Icon(Icons.calendar_today_outlined, size: 18),
          label: const Text('Changer de jour'),
        ),
      ],
    );
  }

  Widget _futureList(
    Future<List<Map<String, dynamic>>> future,
    Widget Function(List<Map<String, dynamic>> rows) builder,
  ) {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        if (snapshot.hasError) {
          return const Padding(
            padding: EdgeInsets.all(16),
            child: Text('Impossible de charger ces données. Réessayez.'),
          );
        }
        return builder(snapshot.data ?? const <Map<String, dynamic>>[]);
      },
    );
  }

  Widget _plansList(List<Map<String, dynamic>> plans) {
    if (plans.isEmpty) {
      return const Text(
        'Aucun forfait pour le moment. Créez-en un avec « Nouveau forfait ».',
      );
    }
    return Column(
      children: [for (final plan in plans) _planCard(plan)],
    );
  }

  Widget _planCard(Map<String, dynamic> plan) {
    final slots = mealSlotsOf(plan['slots']);
    final delivery = plan['delivery_offered'] == true;
    final fee = mealInt(plan['delivery_fee']);
    final active = plan['active'] != false;
    final lines = [
      '${fcfaText(plan['price_per_month'])} par mois',
      'Créneaux : ${slots.map(mealSlotLabel).join(', ')}',
      if (delivery)
        (fee == 0 ? 'Livraison incluse' : 'Livraison : ${fcfaText(fee)} par jour')
      else
        'À emporter uniquement',
      if (!active) 'Non proposé aux clients (désactivé)',
    ];
    return Card(
      child: ListTile(
        isThreeLine: true,
        title: Text(plan['name']?.toString() ?? 'Forfait'),
        subtitle: Text(lines.join('\n')),
        trailing: const Icon(Icons.edit_outlined),
        onTap: _busy ? null : () => _editPlan(plan),
      ),
    );
  }

  Widget _dayRowsList(List<Map<String, dynamic>> rows) {
    if (rows.isEmpty) {
      return const Text('Aucune livraison prévue pour ce jour.');
    }
    // Une livraison se marque le jour même ou après coup, jamais à l’avance.
    final canMark = !mealDay(_day).isAfter(mealDay(DateTime.now()));
    return Column(
      children: [for (final row in rows) _dayRowCard(row, canMark)],
    );
  }

  Widget _dayRowCard(Map<String, dynamic> row, bool canMark) {
    final mode = row['delivery_mode'];
    final address = row['delivery_address']?.toString() ?? '';
    final mark = '${row['mark']}';
    final done = mark == 'LIVRE';
    final absent = mark == 'ABSENT';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${mealSlotLabel('${row['slot_time']}')} · ${row['customer_name'] ?? 'Client'}',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            Text(
              '${row['plan_name'] ?? 'Forfait'} · ${mealDeliveryModeLabel(mode)}',
            ),
            if ('$mode' == 'DELIVERY' && address.isNotEmpty)
              Text('Adresse : $address'),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: Text(mealMarkLabel(row['mark'], mode))),
                OutlinedButton(
                  onPressed: _busy || !canMark || absent
                      ? null
                      : () => _mark(row, 'ABSENT'),
                  child: const Text('Absent'),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed:
                      _busy || !canMark || done ? null : () => _mark(row, 'LIVRE'),
                  child: Text(mealDoneLabel(mode)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _subscriptionsList(List<Map<String, dynamic>> rows) {
    if (rows.isEmpty) {
      return const Text('Aucun abonnement pour le moment.');
    }
    return Column(
      children: [for (final row in rows) _subscriptionCard(row)],
    );
  }

  Widget _subscriptionCard(Map<String, dynamic> row) {
    final status = '${row['status']}';
    final mode = row['delivery_mode'];
    final address = row['delivery_address']?.toString() ?? '';
    final pending = status == 'EN_ATTENTE_PAIEMENT';
    final active = status == 'ACTIF';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${row['customer_name'] ?? 'Client'} · ${row['plan_name'] ?? 'Forfait'}',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            Text(
              '${mealSlotLabel('${row['slot_time']}')} · ${mealDeliveryModeLabel(mode)}',
            ),
            if ('$mode' == 'DELIVERY' && address.isNotEmpty)
              Text('Adresse : $address'),
            Text(
              'Du ${mealDateLabel(parseMealDate(row['start_date']))} '
              'au ${mealDateLabel(parseMealDate(row['end_date']))}',
            ),
            Text('${fcfaText(row['price_per_month'])} par mois'),
            Text('Statut : ${mealSubscriptionStatusLabel(status)}'),
            if (pending || active)
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (pending)
                    FilledButton(
                      onPressed: _busy ? null : () => _confirmPayment(row),
                      child: const Text('Paiement reçu'),
                    ),
                  TextButton(
                    onPressed: _busy ? null : () => _cancelSubscription(row),
                    child: const Text('Annuler'),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _PlanForm extends ConsumerStatefulWidget {
  const _PlanForm({required this.restaurantId, this.plan});

  final String restaurantId;
  final Map<String, dynamic>? plan;

  @override
  ConsumerState<_PlanForm> createState() => _PlanFormState();
}

class _PlanFormState extends ConsumerState<_PlanForm> {
  late final TextEditingController _name;
  late final TextEditingController _description;
  late final TextEditingController _price;
  late final TextEditingController _slots;
  late final TextEditingController _fee;
  late bool _deliveryOffered;
  late bool _active;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final plan = widget.plan;
    _name = TextEditingController(text: plan?['name']?.toString() ?? '');
    _description =
        TextEditingController(text: plan?['description']?.toString() ?? '');
    _price = TextEditingController(
      text: plan == null ? '' : '${mealInt(plan['price_per_month'])}',
    );
    _slots = TextEditingController(
      text: plan == null ? '' : mealSlotsOf(plan['slots']).join(', '),
    );
    _fee = TextEditingController(
      text: plan == null ? '0' : '${mealInt(plan['delivery_fee'])}',
    );
    _deliveryOffered = plan?['delivery_offered'] == true;
    _active = plan == null || plan['active'] != false;
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _price.dispose();
    _slots.dispose();
    _fee.dispose();
    super.dispose();
  }

  /// Contrôle de saisie avant envoi ; la base contrôle de nouveau.
  String? _problem(String name, int? price, List<String> slots, int? fee) {
    if (name.length < 2 || name.length > 60) {
      return 'Le nom doit comporter entre 2 et 60 caractères.';
    }
    if (price == null || price < 500 || price > 5000000) {
      return 'Le prix doit être compris entre 500 et 5 000 000 FCFA.';
    }
    if (slots.isEmpty || slots.any((slot) => !isValidMealSlot(slot))) {
      return 'Indiquez au moins un créneau au format HH:MM, par exemple 12:00.';
    }
    if (fee == null || fee < 0 || fee > 100000) {
      return 'Les frais de livraison doivent être compris entre 0 et 100 000 FCFA.';
    }
    return null;
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final price = int.tryParse(_price.text.replaceAll(' ', '').trim());
    final slots = _slots.text
        .split(',')
        .map((slot) => slot.trim())
        .where((slot) => slot.isNotEmpty)
        .toList();
    final fee = _deliveryOffered
        ? int.tryParse(_fee.text.replaceAll(' ', '').trim())
        : 0;
    final problem = _problem(name, price, slots, fee);
    if (problem != null || price == null || fee == null) {
      setState(() => _error = problem ?? 'Vérifiez le prix et les frais.');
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
      await repository.savePlan(
        restaurantId: widget.restaurantId,
        planId: widget.plan?['id']?.toString(),
        name: name,
        description: _description.text.trim(),
        price: price,
        slots: slots,
        deliveryOffered: _deliveryOffered,
        deliveryFee: fee,
        active: _active,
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
    final editing = widget.plan != null;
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
              editing ? 'Modifier le forfait' : 'Nouveau forfait',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _name,
              enabled: !_busy,
              decoration: const InputDecoration(
                labelText: 'Nom (ex. VIP, Ordinaire)',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _description,
              enabled: !_busy,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Description (facultatif)',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _price,
              enabled: !_busy,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Prix par mois (FCFA)',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _slots,
              enabled: !_busy,
              decoration: const InputDecoration(
                labelText: 'Créneaux (HH:MM, séparés par des virgules)',
                hintText: '12:00, 19:30',
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Livraison proposée'),
              value: _deliveryOffered,
              onChanged: _busy
                  ? null
                  : (value) => setState(() => _deliveryOffered = value),
            ),
            if (_deliveryOffered)
              TextField(
                controller: _fee,
                enabled: !_busy,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Frais de livraison par jour (FCFA, 0 = inclus)',
                ),
              ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Proposé aux clients'),
              value: _active,
              onChanged:
                  _busy ? null : (value) => setState(() => _active = value),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _busy ? null : _save,
              child: Text(_busy ? 'Enregistrement…' : 'Enregistrer'),
            ),
          ],
        ),
      ),
    );
  }
}
