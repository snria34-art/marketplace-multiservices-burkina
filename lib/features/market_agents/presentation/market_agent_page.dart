import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/format/fcfa_text.dart';
import '../../../core/theme/app_colors.dart';
import '../../transport_agents/transport_agent_labels.dart' show transportMapLink;
import '../data/market_agent_repository.dart';
import '../market_agent_labels.dart';
import 'market_dialogs.dart';
import '../../../core/format/status_text.dart';

/// Espace de l'agent d'achat : ses jours de marché, les listes reçues,
/// l'acceptation ou le refus, l'achat et l'appel au livreur.
class MarketAgentPage extends ConsumerStatefulWidget {
  const MarketAgentPage({super.key});

  @override
  ConsumerState<MarketAgentPage> createState() => _MarketAgentPageState();
}

class _MarketAgentPageState extends ConsumerState<MarketAgentPage> {
  late Future<(Map<String, dynamic>?, List<Map<String, dynamic>>, Map<String, dynamic>)> _future = _load();
  Timer? _refresh;
  bool _busy = false;

  MarketAgentRepository? get _repo => ref.read(marketAgentRepositoryProvider);

  @override
  void initState() {
    super.initState();
    _refresh = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted && !_busy) _reload();
    });
  }

  @override
  void dispose() {
    _refresh?.cancel();
    super.dispose();
  }

  Future<(Map<String, dynamic>?, List<Map<String, dynamic>>, Map<String, dynamic>)> _load() async {
    final repo = _repo;
    if (repo == null) return (null, const <Map<String, dynamic>>[], const <String, dynamic>{});
    final agent = await repo.myAgent();
    if (agent == null || agent['status'] != 'APPROVED') {
      return (agent, const <Map<String, dynamic>>[], const <String, dynamic>{});
    }
    return (agent, await repo.agentErrands(), await repo.earnings());
  }

  void _reload() => setState(() => _future = _load());

  void _snack(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _run(Future<void> Function() action, String success) async {
    setState(() => _busy = true);
    try {
      await action();
      _snack(success);
    } catch (error) {
      _snack(marketErrorMessage(error));
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _reload();
      }
    }
  }

  Future<void> _editProfile(Map<String, dynamic> agent) async {
    final repo = _repo;
    if (repo == null) return;
    final s = await showDialog<MarketAgentSignup>(
      context: context,
      builder: (_) => MarketAgentSignupDialog(initial: agent),
    );
    if (s == null || !mounted) return;
    await _run(() => repo.updateAgent(s.market, s.phone, s.days), 'Marché et jours enregistrés.');
  }

  Future<void> _refuse(Map<String, dynamic> e, {bool giveUp = false}) async {
    final repo = _repo;
    if (repo == null) return;
    final r = await showDialog<MarketRefusal>(
      context: context,
      builder: (_) => MarketRefuseDialog(budget: num.tryParse('${e['budget']}') ?? 0, giveUp: giveUp),
    );
    if (r == null || !mounted) return;
    await _run(
      () => repo.refuse('${e['id']}', r.reason, note: r.note, proposedAmount: r.proposedAmount),
      'Réponse envoyée au client.',
    );
  }

  Future<void> _bought(Map<String, dynamic> e) async {
    final repo = _repo;
    if (repo == null) return;
    final amount = await askMarketAmount(
      context,
      'Somme dépensée',
      help: 'Au plus ${fcfaText(e['budget'])}, le montant du client.',
    );
    if (amount == null || !mounted) return;
    await _run(() => repo.markBought('${e['id']}', amount), 'Achats notés. Le client est prévenu.');
  }

  Future<void> _pickCourier(Map<String, dynamic> e) async {
    final repo = _repo;
    if (repo == null) return;
    final picked = await showModalBottomSheet<(String, num?)>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _CourierSheet(load: () => repo.couriers('${e['id']}')),
    );
    if (picked == null || !mounted) return;
    await _run(() => repo.pickCourier('${e['id']}', picked.$1, picked.$2), 'Livreur appelé. Il va répondre.');
  }

  Future<void> _changeCourier(Map<String, dynamic> e) async {
    final repo = _repo;
    if (repo == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Changer de livreur ?'),
        content: Text('${e['courier_name'] ?? 'Le livreur'} sera prévenu que la course est retirée. Vous pourrez en appeler un autre.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Non')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Changer')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _run(() => repo.releaseCourier('${e['id']}'), 'Livreur libéré. Appelez-en un autre.');
  }

  Widget _errandCard(Map<String, dynamic> e) {
    final repo = _repo;
    final status = '${e['status']}';
    final actions = marketAgentActions(status, e['courier_status']?.toString());
    final phone = e['customer_phone']?.toString();
    final courierPhone = e['courier_phone']?.toString();
    final map = transportMapLink(e['delivery_address']);
    return Card(
      color: status == 'SENT' ? AppColors.yellowSoft : null,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${e['customer_name']} • ${marketDateText(e['market_date'])}',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            Text(marketStatusLabel(status)),
            const SizedBox(height: 6),
            MarketItemsList(items: e['items']),
            const SizedBox(height: 6),
            Text('Montant du client : ${fcfaText(e['budget'])}', style: const TextStyle(fontWeight: FontWeight.w700)),
            Text('Vos frais : ${fcfaText(e['agent_fee'])} • Livraison : ${e['address_label']}'),
            if (e['note'] != null) Text('« ${e['note']} »'),
            if (e['spent_amount'] != null) Text('Dépensé : ${fcfaText(e['spent_amount'])}'),
            if (e['refuse_label'] != null && status == 'REFUSED') Text('Votre réponse : ${e['refuse_label']}'),
            if (e['courier_status'] != null) Text(marketCourierLabel('${e['courier_status']}')),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                if (phone != null && phone.isNotEmpty)
                  TextButton.icon(
                    onPressed: () => launchUrl(Uri(scheme: 'tel', path: phone)),
                    icon: const Icon(Icons.phone),
                    label: const Text('Appeler le client'),
                  ),
                if (map != null)
                  TextButton.icon(
                    onPressed: () => launchUrl(Uri.parse(map), mode: LaunchMode.externalApplication),
                    icon: const Icon(Icons.map_outlined),
                    label: const Text('Adresse'),
                  ),
                if (courierPhone != null && courierPhone.isNotEmpty && status != 'DELIVERED')
                  TextButton.icon(
                    onPressed: () => launchUrl(Uri(scheme: 'tel', path: courierPhone)),
                    icon: const Icon(Icons.two_wheeler),
                    label: Text('Appeler ${e['courier_name'] ?? 'le livreur'}'),
                  ),
                if (repo != null)
                  for (final a in actions)
                    switch (a) {
                      MarketAgentAction.accept => FilledButton(
                        onPressed: _busy ? null : () => _run(() => repo.accept('${e['id']}'), 'Liste acceptée.'),
                        child: const Text('Accepter'),
                      ),
                      MarketAgentAction.refuse => OutlinedButton(
                        onPressed: _busy ? null : () => _refuse(e),
                        child: const Text('Refuser'),
                      ),
                      MarketAgentAction.markBought => FilledButton(
                        onPressed: _busy ? null : () => _bought(e),
                        child: const Text('Achats faits'),
                      ),
                      MarketAgentAction.pickCourier => FilledButton.icon(
                        onPressed: _busy ? null : () => _pickCourier(e),
                        icon: const Icon(Icons.two_wheeler),
                        label: const Text('Appeler un livreur'),
                      ),
                      MarketAgentAction.changeCourier => OutlinedButton.icon(
                        onPressed: _busy ? null : () => _changeCourier(e),
                        icon: const Icon(Icons.swap_horiz),
                        label: const Text('Changer de livreur'),
                      ),
                      MarketAgentAction.giveUp => TextButton(
                        onPressed: _busy ? null : () => _refuse(e, giveUp: true),
                        child: const Text('Abandonner'),
                      ),
                    },
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _notApproved(Map<String, dynamic>? agent) {
    final text = agent == null
        ? 'Vous n’êtes pas encore agent d’achat au marché.'
        : agent['status'] == 'REJECTED'
        ? 'Demande refusée. Motif : ${agent['note'] ?? '-'}'
        : 'Votre demande est en cours de vérification.';
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(text, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton(onPressed: () => context.push('/partenaire'), child: const Text('Espace partenaire')),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Espace marché'),
        actions: [IconButton(onPressed: _reload, icon: const Icon(Icons.refresh), tooltip: 'Actualiser')],
      ),
      body: FutureBuilder<(Map<String, dynamic>?, List<Map<String, dynamic>>, Map<String, dynamic>)>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting && !snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) return Center(child: Text(marketErrorMessage(snap.error!)));
          final (agent, errands, earnings) = snap.data!;
          if (agent == null || agent['status'] != 'APPROVED') return _notApproved(agent);
          final repo = _repo;
          final waiting = errands.where((e) => e['status'] == 'SENT').length;
          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              Card(
                child: Column(
                  children: [
                    SwitchListTile(
                      title: const Text('Disponible pour de nouvelles listes'),
                      value: agent['available'] == true,
                      onChanged: _busy || repo == null
                          ? null
                          : (v) =>
                                _run(() => repo.setAvailable(v), v ? 'Vous êtes disponible.' : 'Vous êtes en pause.'),
                    ),
                    ListTile(
                      leading: const Icon(Icons.storefront_outlined, color: AppColors.green),
                      title: Text('${agent['market']}'),
                      subtitle: Text(marketDaysText(agent['days'])),
                      trailing: const Icon(Icons.edit_outlined),
                      onTap: _busy ? null : () => _editProfile(agent),
                    ),
                    ListTile(
                      leading: const Icon(Icons.payments_outlined, color: AppColors.green),
                      title: Text('Gains : ${fcfaText(earnings['total'])}'),
                      subtitle: Text(
                        waiting == 0 ? 'Aucune liste en attente' : '${countText(waiting, 'liste(s)')} en attente de réponse',
                      ),
                    ),
                  ],
                ),
              ),
              if (errands.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('Aucune liste pour le moment. Vous recevrez une alerte.', textAlign: TextAlign.center),
                ),
              for (final e in errands) _errandCard(e),
            ],
          );
        },
      ),
    );
  }
}

/// Liste des livreurs validés et disponibles : appeler, puis choisir.
class _CourierSheet extends StatefulWidget {
  const _CourierSheet({required this.load});

  final Future<List<Map<String, dynamic>>> Function() load;

  @override
  State<_CourierSheet> createState() => _CourierSheetState();
}

class _CourierSheetState extends State<_CourierSheet> {
  late final Future<List<Map<String, dynamic>>> _future = widget.load();

  Future<void> _choose(Map<String, dynamic> c) async {
    final fee = await askMarketAmount(
      context,
      'Prix de la livraison',
      help: 'Le prix convenu avec ${c['name']}. Il est ajouté à ce que le client paie.',
    );
    // « Annuler » ou montant vide : on reste sur la liste, aucun livreur n'est appelé.
    if (fee == null || fee < 0 || !mounted) return;
    Navigator.pop(context, ('${c['courier_id']}', fee));
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.7,
        child: FutureBuilder<List<Map<String, dynamic>>>(
          future: _future,
          builder: (context, snap) {
            if (snap.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snap.hasError) return Center(child: Text(marketErrorMessage(snap.error!)));
            final couriers = snap.data ?? const [];
            return ListView(
              padding: const EdgeInsets.all(12),
              children: [
                const Text('Choisir un livreur', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                const Text('Appelez-le pour vous mettre d’accord, puis choisissez-le.'),
                if (couriers.isEmpty)
                  const Padding(padding: EdgeInsets.all(16), child: Text('Aucun livreur disponible pour le moment.')),
                for (final c in couriers)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.two_wheeler, color: c['near'] == true ? AppColors.green : null),
                    title: Text('${c['name']}'),
                    subtitle: Text('${c['zone']}${c['near'] == true ? ' • proche' : ''}'),
                    trailing: Wrap(
                      children: [
                        IconButton(
                          tooltip: 'Appeler',
                          onPressed: () => launchUrl(Uri(scheme: 'tel', path: '${c['phone']}')),
                          icon: const Icon(Icons.phone),
                        ),
                        TextButton(onPressed: () => _choose(c), child: const Text('Choisir')),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
