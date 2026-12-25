import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/format/fcfa_text.dart';
import '../../../core/location/device_location_service.dart';
import '../../../core/theme/app_colors.dart';
import '../data/market_agent_repository.dart';
import '../market_agent_labels.dart';
import 'market_dialogs.dart';
import '../../common/presentation/handover_code.dart';
import '../../../core/format/error_text.dart';

/// Côté client : envoyer une liste de condiments à un agent d'achat au marché,
/// puis suivre ses listes (réponse de l'agent, livreur, total, note).
class MarketListPage extends ConsumerStatefulWidget {
  const MarketListPage({super.key});

  @override
  ConsumerState<MarketListPage> createState() => _MarketListPageState();
}

class _MarketListPageState extends ConsumerState<MarketListPage> with SingleTickerProviderStateMixin {
  late final _tabs = TabController(length: 2, vsync: this);
  final _items = TextEditingController();
  final _budget = TextEditingController();
  final _address = TextEditingController();
  final _phone = TextEditingController();
  final _note = TextEditingController();
  late final List<DateTime> _days = marketNextDays(DateTime.now());
  DateTime? _day;
  Future<List<Map<String, dynamic>>>? _agents;
  String? _agentId;
  ({double latitude, double longitude})? _position;
  late Future<List<Map<String, dynamic>>> _errands = _loadErrands();
  bool _busy = false;

  @override
  void dispose() {
    _tabs.dispose();
    _items.dispose();
    _budget.dispose();
    _address.dispose();
    _phone.dispose();
    _note.dispose();
    super.dispose();
  }

  MarketAgentRepository? get _repo => ref.read(marketAgentRepositoryProvider);

  Future<List<Map<String, dynamic>>> _loadErrands() async => await _repo?.myErrands() ?? const [];

  void _pickDay(DateTime day) => setState(() {
    _day = day;
    _agentId = null;
    _agents = _repo?.agentsForDay(day) ?? Future.value(const []);
  });

  void _snack(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _run(Future<void> Function() action, String success) async {
    setState(() => _busy = true);
    try {
      await action();
      _snack(success);
      if (mounted) setState(() => _errands = _loadErrands());
    } catch (error) {
      _snack(marketErrorMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _usePosition() async {
    try {
      final p = await DeviceLocationService.current();
      if (!mounted) return;
      setState(() => _position = (latitude: p.latitude, longitude: p.longitude));
    } catch (error) {
      _snack('Position impossible. ${friendlyError(error)}');
    }
  }

  Future<void> _send() async {
    final repo = _repo;
    final day = _day;
    final agentId = _agentId;
    final items = parseMarketItems(_items.text);
    final budget = num.tryParse(_budget.text.replaceAll(RegExp(r'\s'), ''));
    if (repo == null || day == null || agentId == null || items.isEmpty || budget == null) return;
    await _run(() async {
      await repo.sendList(
        agentId: agentId,
        day: day,
        items: items,
        budget: budget,
        address: {
          'label': _address.text.trim(),
          if (_position != null) 'latitude': _position!.latitude,
          if (_position != null) 'longitude': _position!.longitude,
        },
        phone: _phone.text.trim(),
        note: _note.text.trim().isEmpty ? null : _note.text.trim(),
      );
      _items.clear();
      _budget.clear();
      _note.clear();
      _tabs.animateTo(1);
    }, 'Liste envoyée. L’agent va répondre.');
  }

  bool get _ready =>
      _day != null &&
      _agentId != null &&
      parseMarketItems(_items.text).isNotEmpty &&
      (num.tryParse(_budget.text.replaceAll(RegExp(r'\s'), '')) ?? 0) >= 500 &&
      _address.text.trim().length >= 3 &&
      _phone.text.trim().length >= 8;

  Widget _form() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('1. Le jour du marché', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        SizedBox(
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final d in _days)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(marketDateText(marketDateParam(d))),
                    selected: _day == d,
                    onSelected: (_) => _pickDay(d),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        const Text('2. Votre agent', style: TextStyle(fontWeight: FontWeight.w700)),
        if (_agents == null)
          const Padding(padding: EdgeInsets.all(8), child: Text('Choisissez d’abord un jour.'))
        else
          FutureBuilder<List<Map<String, dynamic>>>(
            future: _agents,
            builder: (context, snap) {
              if (snap.connectionState == ConnectionState.waiting) {
                return const Padding(padding: EdgeInsets.all(8), child: LinearProgressIndicator());
              }
              if (snap.hasError) return Text(marketErrorMessage(snap.error!));
              final agents = snap.data ?? const [];
              if (agents.isEmpty) {
                return const Padding(
                  padding: EdgeInsets.all(8),
                  child: Text('Aucun agent au marché ce jour-là. Essayez un autre jour.'),
                );
              }
              return Column(
                children: [
                  for (final a in agents)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        _agentId == '${a['agent_id']}' ? Icons.radio_button_checked : Icons.radio_button_off,
                        color: _agentId == '${a['agent_id']}' ? AppColors.green : null,
                      ),
                      title: Text('${a['name']}'),
                      subtitle: Text('${a['market']} • ${_ratingText(a['rating'])}'),
                      onTap: () => setState(() => _agentId = '${a['agent_id']}'),
                    ),
                ],
              );
            },
          ),
        const SizedBox(height: 12),
        const Text('3. Votre liste', style: TextStyle(fontWeight: FontWeight.w700)),
        TextField(
          controller: _items,
          minLines: 4,
          maxLines: 10,
          decoration: const InputDecoration(
            hintText: 'Un produit par ligne, par exemple :\nTomates : 2 tas\nOignons : 1 kg\nSoumbala',
          ),
          onChanged: (_) => setState(() {}),
        ),
        TextField(
          controller: _budget,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Montant pour les produits (FCFA)',
            helperText: 'L’agent accepte si ce montant suffit.',
          ),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 12),
        const Text('4. La livraison', style: TextStyle(fontWeight: FontWeight.w700)),
        TextField(
          controller: _address,
          decoration: const InputDecoration(labelText: 'Adresse (quartier, repère)'),
          onChanged: (_) => setState(() {}),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _usePosition,
            icon: Icon(_position == null ? Icons.my_location : Icons.check_circle, color: AppColors.green),
            label: Text(_position == null ? 'Ajouter ma position' : 'Position ajoutée'),
          ),
        ),
        TextField(
          controller: _phone,
          keyboardType: TextInputType.phone,
          decoration: const InputDecoration(labelText: 'Votre téléphone'),
          onChanged: (_) => setState(() {}),
        ),
        TextField(
          controller: _note,
          maxLength: 300,
          decoration: const InputDecoration(labelText: 'Un mot pour l’agent (facultatif)'),
        ),
        const Text(
          'Vous payez à la livraison : les achats, les frais de l’agent et la livraison.',
          style: TextStyle(fontSize: 12),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _busy || !_ready ? null : _send,
          icon: const Icon(Icons.send),
          label: const Text('Envoyer la liste'),
        ),
      ],
    );
  }

  String _ratingText(Object? rating) {
    if (rating is! Map || (num.tryParse('${rating['count']}') ?? 0) == 0) return 'Nouveau';
    return '★ ${rating['average']} (${rating['count']} avis)';
  }

  Widget _errandCard(Map<String, dynamic> e) {
    final repo = _repo;
    final id = '${e['id']}';
    final status = '${e['status']}';
    final agentPhone = e['agent_phone']?.toString();
    final courierPhone = e['courier_phone']?.toString();
    final proposed = num.tryParse('${e['proposed_amount']}');
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${e['agent_name'] ?? 'Agent'} • ${e['market']}', style: const TextStyle(fontWeight: FontWeight.w700)),
            Text(
              '${marketDateText(e['market_date'])} • ${marketStatusLabel(status)}',
              style: TextStyle(color: status == 'REFUSED' ? AppColors.red : AppColors.green),
            ),
            const SizedBox(height: 6),
            MarketItemsList(items: e['items']),
            const SizedBox(height: 6),
            Text('Votre montant : ${fcfaText(e['budget'])}'),
            if (status == 'REFUSED') ...[
              Text('Raison : ${e['refuse_label']}', style: const TextStyle(color: AppColors.red)),
              if (e['refuse_note'] != null) Text('« ${e['refuse_note']} »'),
              if (proposed != null) Text('Montant proposé : ${fcfaText(proposed)}'),
            ],
            if (e['spent_amount'] != null) ...[
              Text(
                'Achats : ${fcfaText(e['spent_amount'])} • Agent : ${fcfaText(e['agent_fee'])}'
                '${e['delivery_fee'] == null ? '' : ' • Livraison : ${fcfaText(e['delivery_fee'])}'}',
              ),
              Text(
                'À payer à la livraison : ${fcfaText(e['total_to_pay'])}',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ],
            if (e['courier_status'] != null && status != 'DELIVERED')
              Text(marketCourierLabel('${e['courier_status']}')),
            if (const {'ACCEPTED', 'BOUGHT', 'PICKED_UP'}.contains(status))
              HandoverCodeTile(
                key: ValueKey('handover-$id'),
                type: 'MARKET_ERRAND',
                id: id,
                hint: 'Donnez ce code au livreur seulement quand vous recevez vos achats.',
              ),
            Wrap(
              spacing: 8,
              children: [
                if (agentPhone != null && agentPhone.isNotEmpty && status != 'DELIVERED')
                  TextButton.icon(
                    onPressed: () => launchUrl(Uri(scheme: 'tel', path: agentPhone)),
                    icon: const Icon(Icons.phone),
                    label: const Text('Appeler l’agent'),
                  ),
                if (courierPhone != null && courierPhone.isNotEmpty && status != 'DELIVERED')
                  TextButton.icon(
                    onPressed: () => launchUrl(Uri(scheme: 'tel', path: courierPhone)),
                    icon: const Icon(Icons.two_wheeler),
                    label: Text('Appeler ${e['courier_name'] ?? 'le livreur'}'),
                  ),
                if (repo != null && marketCustomerCanResend(status, marketDate: e['market_date']) && proposed != null)
                  FilledButton(
                    onPressed: _busy ? null : () => _run(() => repo.resend(id, proposed), 'Liste renvoyée.'),
                    child: Text('Renvoyer avec ${fcfaText(proposed)}'),
                  ),
                if (repo != null && marketCustomerCanResend(status, marketDate: e['market_date']))
                  OutlinedButton(
                    onPressed: _busy
                        ? null
                        : () async {
                            final amount = await askMarketAmount(
                              context,
                              'Nouveau montant',
                              initial: proposed ?? num.tryParse('${e['budget']}'),
                            );
                            if (amount == null || !mounted) return;
                            await _run(() => repo.resend(id, amount), 'Liste renvoyée.');
                          },
                    child: const Text('Changer le montant'),
                  ),
                if (repo != null && marketCustomerCanCancel(status))
                  TextButton(
                    onPressed: _busy ? null : () => _run(() => repo.cancel(id), 'Liste annulée.'),
                    child: const Text('Annuler'),
                  ),
                if (repo != null && marketCustomerCanRate(e))
                  FilledButton(
                    onPressed: _busy
                        ? null
                        : () async {
                            final r = await showDialog<(int, String)>(
                              context: context,
                              builder: (_) => const MarketRatingDialog(),
                            );
                            if (r == null || !mounted) return;
                            await _run(() => repo.rate(id, r.$1, r.$2.isEmpty ? null : r.$2), 'Merci pour votre note.');
                          },
                    child: const Text('Noter l’agent'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _myLists() {
    return RefreshIndicator(
      onRefresh: () async {
        setState(() => _errands = _loadErrands());
        await _errands;
      },
      child: FutureBuilder<List<Map<String, dynamic>>>(
        future: _errands,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) return ListView(children: [Text(marketErrorMessage(snap.error!))]);
          final errands = snap.data ?? const [];
          if (errands.isEmpty) {
            return ListView(
              children: const [
                Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('Aucune liste pour le moment.', textAlign: TextAlign.center),
                ),
              ],
            );
          }
          return ListView(padding: const EdgeInsets.all(12), children: [for (final e in errands) _errandCard(e)]);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Courses au marché'),
        bottom: TabBar(
          controller: _tabs,
          tabs: const [
            Tab(text: 'Nouvelle liste'),
            Tab(text: 'Mes listes'),
          ],
        ),
      ),
      body: TabBarView(controller: _tabs, children: [_form(), _myLists()]),
    );
  }
}
