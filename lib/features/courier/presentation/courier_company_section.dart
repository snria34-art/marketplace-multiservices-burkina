import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/providers/repository_providers.dart';
import '../../delivery_company/company_labels.dart';
import '../../common/presentation/handover_code.dart';

/// Espace « entreprise » du livreur : son code, les invitations et les courses
/// confiées par le Chef des livreurs. Le prix est fixé par le livreur.
class CourierCompanySection extends ConsumerStatefulWidget {
  const CourierCompanySection({super.key, this.refreshTick = 0});

  /// Change quand la page livreur s'actualise : la section se recharge.
  final int refreshTick;

  @override
  ConsumerState<CourierCompanySection> createState() =>
      _CourierCompanySectionState();
}

class _CourierCompanySectionState extends ConsumerState<CourierCompanySection> {
  late Future<_Data> _future = _load();

  @override
  void didUpdateWidget(covariant CourierCompanySection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshTick != widget.refreshTick) _future = _load();
  }

  Future<List<Map<String, dynamic>>> _list(String fn) async {
    final rows = await ref.read(supabaseProvider)!.rpc(fn);
    return [
      if (rows is List)
        for (final r in rows)
          if (r is Map) Map<String, dynamic>.from(r),
    ];
  }

  Future<_Data> _load() async {
    if (ref.read(supabaseProvider) == null) return const _Data('', [], []);
    final code = await ref.read(supabaseProvider)!.rpc('courier_my_code');
    return _Data(
      code?.toString() ?? '',
      await _list('courier_company_invitations'),
      await _list('courier_company_orders'),
    );
  }

  void _reload() => setState(() => _future = _load());

  Future<void> _run(Future<void> Function() job, {String? ok}) async {
    try {
      await job();
      if (ok != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ok)));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(companyError(e))));
      }
    }
    if (mounted) _reload();
  }

  /// Colis livré : le destinataire donne le code à 4 chiffres reçu de l'entreprise.
  Future<void> _deliver(Map<String, dynamic> o) async {
    final code = await askHandoverCode(context, from: 'du destinataire');
    if (code == null || !mounted) return;
    if (!isHandoverCode(code)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text(handoverCodeFormatError)));
      return;
    }
    await _run(() async {
      final r = await ref.read(supabaseProvider)!.rpc('courier_company_order_step',
          params: {'p_order_id': o['id'], 'p_step': 'deliver', 'p_code': code});
      if (r == null) throw StateError('handover_code_wrong');
    }, ok: 'Colis livré.');
  }

  /// Colis rapporté : l'entreprise donne son code à 4 chiffres en le récupérant.
  Future<void> _returned(Map<String, dynamic> o) async {
    final code = await askHandoverCode(context, from: 'de l’entreprise');
    if (code == null || !mounted) return;
    if (!isHandoverCode(code)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text(handoverCodeFormatError)));
      return;
    }
    await _run(() async {
      final r = await ref.read(supabaseProvider)!.rpc('courier_company_order_step',
          params: {'p_order_id': o['id'], 'p_step': 'return', 'p_code': code});
      if (r == null) throw StateError('handover_code_wrong');
    }, ok: 'Colis rapporté.');
  }

  Future<void> _step(Map<String, dynamic> o, String step) async {
    if (step == 'deliver') return _deliver(o);
    if (step == 'return') return _returned(o);
    final title = switch (step) {
      'accept' => 'Accepter cette course ?',
      'pickup' => 'Colis récupéré ?',
      'return' => 'Colis rapporté à l’adresse de départ ?',
      _ => 'Colis livré ?',
    };
    final yes = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(title),
        content: Text(
          'De : ${companyAddressText(o['pickup_address'])}\n'
          'À : ${companyAddressText(o['delivery_address'])}',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Retour')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Confirmer')),
        ],
      ),
    );
    if (yes != true) return;
    await _run(() => ref.read(supabaseProvider)!.rpc('courier_company_order_step',
        params: {'p_order_id': o['id'], 'p_step': step}));
  }

  Future<void> _fee(Map<String, dynamic> o) async {
    final c = TextEditingController();
    final v = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Votre prix pour cette course'),
        content: TextField(
          controller: c,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: const InputDecoration(labelText: 'FCFA'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(d, c.text), child: const Text('Enregistrer')),
        ],
      ),
    );
    c.dispose();
    final fee = num.tryParse(v ?? '');
    if (fee == null) return;
    await _run(
      () => ref.read(supabaseProvider)!.rpc('courier_set_company_order_fee',
          params: {'p_order_id': o['id'], 'p_fee': fee}),
      ok: 'Prix enregistré.',
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_Data>(
      future: _future,
      builder: (context, snap) {
        final data = snap.data;
        if (data == null) return const SizedBox.shrink();
        return Card(
          child: ExpansionTile(
            leading: const Icon(Icons.business_center_outlined),
            title: Text(data.orders.isEmpty
                ? 'Mon entreprise de livraison'
                : 'Entreprise · ${data.orders.length} course${data.orders.length > 1 ? 's' : ''}'),
            initiallyExpanded: data.orders.isNotEmpty || data.invitations.any((i) => i['status'] == 'INVITED'),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(child: Text('Mon code livreur : ${data.code}', style: const TextStyle(fontWeight: FontWeight.w700))),
                  IconButton(
                    tooltip: 'Copier',
                    icon: const Icon(Icons.copy, size: 18),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: data.code));
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Code copié.')));
                    },
                  ),
                ],
              ),
              const Text('Donnez ce code à votre Chef des livreurs pour qu’il vous invite.'),
              for (final i in data.invitations)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('${i['company_name']} · ${i['city']}'),
                  subtitle: Text(i['status'] == 'INVITED' ? 'Invitation reçue' : 'Vous en faites partie'),
                  trailing: i['status'] == 'INVITED'
                      ? Wrap(children: [
                          TextButton(
                            onPressed: () => _run(() => ref.read(supabaseProvider)!.rpc('courier_answer_company_invitation',
                                params: {'p_company_id': i['company_id'], 'p_accept': false})),
                            child: const Text('Refuser'),
                          ),
                          FilledButton(
                            onPressed: () => _run(() => ref.read(supabaseProvider)!.rpc('courier_answer_company_invitation',
                                params: {'p_company_id': i['company_id'], 'p_accept': true}), ok: 'Vous avez rejoint l’entreprise.'),
                            child: const Text('Accepter'),
                          ),
                        ])
                      : null,
                ),
              for (final o in data.orders)
                Card(
                  margin: const EdgeInsets.only(top: 8),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${o['company_name']} · ${o['tracking_code']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                        Text(companyOrderStatusLabel(o['status']?.toString())),
                        Text('De : ${companyAddressText(o['pickup_address'])}'),
                        Text('À : ${companyAddressText(o['delivery_address'])}'),
                        Text('Destinataire : ${o['recipient_name']}${(o['recipient_phone'] ?? '').toString().isEmpty ? '' : ' · ${o['recipient_phone']}'}'),
                        Text('Prix : ${companyFeeLabel(o['agreed_fee'])}'),
                        if ((num.tryParse('${o['cash_to_collect']}') ?? 0) > 0)
                          Text('À encaisser : ${companyFeeLabel(o['cash_to_collect'])}'),
                        if (o['status'] == 'RETURNING')
                          const Text('Livraison impossible : rapportez le colis à l’adresse de départ. '
                              'L’entreprise vous donnera son code à 4 chiffres.',
                              style: TextStyle(fontSize: 12)),
                        if (o['status'] == 'PICKED_UP')
                          const Text('À la remise, demandez au destinataire le code à 4 chiffres.',
                              style: TextStyle(fontSize: 12)),
                        Wrap(
                          spacing: 8,
                          children: [
                            if (o['status'] == 'ASSIGNED' || o['status'] == 'ACCEPTED')
                              TextButton(onPressed: () => _fee(o), child: const Text('Mon prix')),
                            if (o['status'] == 'ASSIGNED')
                              FilledButton(onPressed: () => _step(o, 'accept'), child: const Text('Accepter')),
                            if (o['status'] == 'ACCEPTED')
                              FilledButton(onPressed: () => _step(o, 'pickup'), child: const Text('Colis récupéré')),
                            if (o['status'] == 'PICKED_UP')
                              FilledButton(onPressed: () => _step(o, 'deliver'), child: const Text('Colis livré')),
                            if (o['status'] == 'RETURNING')
                              FilledButton(onPressed: () => _step(o, 'return'), child: const Text('Colis rapporté')),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _Data {
  const _Data(this.code, this.invitations, this.orders);
  final String code;
  final List<Map<String, dynamic>> invitations;
  final List<Map<String, dynamic>> orders;
}
