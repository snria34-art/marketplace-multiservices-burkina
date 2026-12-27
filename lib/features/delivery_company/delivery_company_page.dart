import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/providers/repository_providers.dart';
import 'company_labels.dart';
import '../../core/format/input_parse.dart';
import '../../core/theme/app_colors.dart';
import '../common/presentation/handover_code.dart';

/// Espace du Chef des livreurs : entreprise, livreurs, commandes de livraison.
class DeliveryCompanyPage extends ConsumerStatefulWidget {
  const DeliveryCompanyPage({super.key});

  @override
  ConsumerState<DeliveryCompanyPage> createState() =>
      _DeliveryCompanyPageState();
}

class _DeliveryCompanyPageState extends ConsumerState<DeliveryCompanyPage> {
  late Future<Map<String, dynamic>?> _future = _load();

  Future<Map<String, dynamic>?> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return null;
    final rows = await client.rpc('my_delivery_company');
    if (rows is List && rows.isNotEmpty && rows.first is Map) {
      return Map<String, dynamic>.from(rows.first as Map);
    }
    return null;
  }

  void _reload() => setState(() => _future = _load());

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>?>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return Scaffold(
            appBar: AppBar(title: const Text('Chef des livreurs')),
            body: const Center(child: CircularProgressIndicator()),
          );
        }
        if (snapshot.hasError) {
          return Scaffold(
            appBar: AppBar(title: const Text('Chef des livreurs')),
            body: Center(
              child: TextButton(
                onPressed: _reload,
                child: const Text('Chargement impossible. Réessayer'),
              ),
            ),
          );
        }
        final company = snapshot.data;
        if (company == null) {
          return _RegisterForm(onDone: _reload);
        }
        if (company['status'] != 'APPROVED') {
          return Scaffold(
            appBar: AppBar(title: Text('${company['name']}')),
            body: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.hourglass_top, size: 48),
                  const SizedBox(height: 12),
                  Text(
                    companyStatusLabel(company['status']?.toString()),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  if ((company['review_note']?.toString() ?? '').isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text('Motif : ${company['review_note']}'),
                    ),
                  const SizedBox(height: 16),
                  OutlinedButton(
                    onPressed: _reload,
                    child: const Text('Actualiser'),
                  ),
                ],
              ),
            ),
          );
        }
        return _CompanyHome(company: company);
      },
    );
  }
}

class _RegisterForm extends ConsumerStatefulWidget {
  const _RegisterForm({required this.onDone});
  final VoidCallback onDone;

  @override
  ConsumerState<_RegisterForm> createState() => _RegisterFormState();
}

class _RegisterFormState extends ConsumerState<_RegisterForm> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _city = TextEditingController();
  final _address = TextEditingController();
  final _rccm = TextEditingController();
  final _ifu = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_name, _phone, _city, _address, _rccm, _ifu]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (_name.text.trim().length < 2 ||
        _phone.text.trim().length < 6 ||
        _city.text.trim().length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Nom, téléphone et ville sont obligatoires.')),
      );
      return;
    }
    setState(() => _busy = true);
    try {
      await ref.read(supabaseProvider)!.rpc('delivery_company_register', params: {
        'p_name': _name.text,
        'p_phone': _phone.text,
        'p_city': _city.text,
        'p_address': _address.text,
        'p_rccm': _rccm.text,
        'p_ifu': _ifu.text,
      });
      if (!mounted) return;
      widget.onDone();
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(companyError(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget field(TextEditingController c, String label,
            {TextInputType? type}) =>
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextField(
            controller: c,
            keyboardType: type,
            decoration: InputDecoration(labelText: label),
          ),
        );
    return Scaffold(
      appBar: AppBar(title: const Text('Créer mon entreprise de livraison')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Gérez vos propres livreurs et créez vos commandes de livraison. '
            'L’administrateur valide votre entreprise avant l’ouverture. '
            'Le prix de chaque course est fixé par le livreur.',
          ),
          const SizedBox(height: 16),
          field(_name, 'Nom de l’entreprise'),
          field(_phone, 'Téléphone de l’entreprise', type: TextInputType.phone),
          field(_city, 'Ville'),
          field(_address, 'Adresse (facultatif)'),
          field(_rccm, 'RCCM (facultatif)'),
          field(_ifu, 'IFU (facultatif)'),
          FilledButton(
            onPressed: _busy ? null : _submit,
            child: const Text('Envoyer ma demande'),
          ),
        ],
      ),
    );
  }
}

class _CompanyHome extends ConsumerStatefulWidget {
  const _CompanyHome({required this.company});
  final Map<String, dynamic> company;

  @override
  ConsumerState<_CompanyHome> createState() => _CompanyHomeState();
}

class _CompanyHomeState extends ConsumerState<_CompanyHome> {
  late num? _fixedFee = num.tryParse('${widget.company['fixed_fee']}');
  late num? _groupFee = num.tryParse('${widget.company['group_fee']}');
  late Future<List<Map<String, dynamic>>> _orders = _loadList('company_orders');
  late Future<List<Map<String, dynamic>>> _couriers =
      _loadList('company_couriers');

  Future<List<Map<String, dynamic>>> _loadList(String fn) async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    final rows = await client.rpc(fn);
    return [
      if (rows is List)
        for (final r in rows)
          if (r is Map) Map<String, dynamic>.from(r),
    ];
  }

  void _reload() => setState(() {
        _orders = _loadList('company_orders');
        _couriers = _loadList('company_couriers');
      });

  Future<void> _run(Future<void> Function() job, String ok) async {
    try {
      await job();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ok)));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(companyError(e))));
    }
    if (mounted) _reload();
  }

  Future<void> _addCourier() async {
    final code = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Ajouter un livreur'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Demandez au livreur son code (visible dans son espace livreur). '
              'Il devra accepter votre invitation.',
            ),
            TextField(
              controller: code,
              textCapitalization: TextCapitalization.characters,
              maxLength: 8,
              decoration: const InputDecoration(labelText: 'Code livreur'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Annuler')),
          FilledButton(
            onPressed: () => Navigator.pop(d, code.text),
            child: const Text('Inviter'),
          ),
        ],
      ),
    );
    code.dispose();
    if (value == null || value.trim().isEmpty) return;
    await _run(
      () => ref.read(supabaseProvider)!.rpc('company_add_courier', params: {'p_code': value}),
      'Invitation envoyée.',
    );
  }

  Future<void> _newOrder(List<Map<String, dynamic>> couriers) async {
    final active = couriers.where((c) => c['status'] == 'ACTIVE').toList();
    final name = TextEditingController();
    final phone = TextEditingController();
    final pickup = TextEditingController();
    final pickupCity = TextEditingController();
    final sector = TextEditingController();
    final city = TextEditingController();
    final line = TextEditingController();
    final desc = TextEditingController();
    final weight = TextEditingController();
    final cash = TextEditingController();
    final fee = TextEditingController();
    String? courier;
    String? error;
    var sending = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setD) => AlertDialog(
          title: const Text('Nouvelle commande de livraison'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: name, decoration: const InputDecoration(labelText: 'Nom du destinataire')),
                TextField(
                  controller: phone,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(
                    labelText: 'Téléphone du destinataire',
                    helperText: phoneHelpText,
                  ),
                ),
                const SizedBox(height: 8),
                TextField(controller: pickup, decoration: const InputDecoration(labelText: 'Retrait : adresse')),
                TextField(controller: pickupCity, decoration: const InputDecoration(labelText: 'Retrait : ville')),
                const SizedBox(height: 8),
                TextField(controller: line, decoration: const InputDecoration(labelText: 'Livraison : adresse précise')),
                TextField(controller: sector, decoration: const InputDecoration(labelText: 'Livraison : secteur ou quartier')),
                TextField(controller: city, decoration: const InputDecoration(labelText: 'Livraison : ville')),
                const SizedBox(height: 8),
                TextField(controller: desc, decoration: const InputDecoration(labelText: 'Contenu du colis (facultatif)')),
                TextField(
                  controller: weight,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Poids en kg (facultatif)'),
                ),
                TextField(
                  controller: cash,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(labelText: 'Somme à encaisser (FCFA, facultatif)'),
                ),
                TextField(
                  controller: fee,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(
                    labelText: 'Prix de la course (facultatif)',
                    helperText: 'Laissez vide : le livreur fixe son prix.',
                  ),
                ),
                DropdownButtonFormField<String?>(
                  initialValue: courier,
                  decoration: const InputDecoration(labelText: 'Livreur (facultatif)'),
                  items: [
                    const DropdownMenuItem<String?>(value: null, child: Text('Affecter plus tard')),
                    for (final c in active)
                      DropdownMenuItem<String?>(
                        value: c['courier_id'].toString(),
                        child: Text('${c['name']}'),
                      ),
                  ],
                  onChanged: (v) => courier = v,
                ),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(error!, style: const TextStyle(color: AppColors.red)),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: sending ? null : () => Navigator.pop(d, false),
              child: const Text('Annuler'),
            ),
            FilledButton(
              onPressed: sending
                  ? null
                  : () async {
                      if (name.text.trim().length < 2 ||
                          pickup.text.trim().isEmpty ||
                          line.text.trim().isEmpty) {
                        setD(() => error = 'Destinataire, adresse de retrait et adresse de livraison sont obligatoires.');
                        return;
                      }
                      final recipientPhone = normalizeBurkinaPhone(phone.text);
                      if (recipientPhone == null) {
                        setD(() => error = 'Téléphone du destinataire : $phoneHelpText');
                        return;
                      }
                      final weightText = weight.text.trim().replaceAll(',', '.');
                      final weightKg = weightText.isEmpty ? null : num.tryParse(weightText);
                      if (weightText.isNotEmpty && (weightKg == null || weightKg <= 0)) {
                        setD(() => error = 'Poids invalide : écrivez un nombre en kg, par exemple 2,5.');
                        return;
                      }
                      final client = ref.read(supabaseProvider);
                      if (client == null) return;
                      setD(() {
                        sending = true;
                        error = null;
                      });
                      try {
                        // Envoi depuis la fenêtre : si le serveur refuse, ce qui a été
                        // tapé reste à l'écran pour être corrigé.
                        await client.rpc('company_create_order', params: {
                          'p_recipient_name': name.text.trim(),
                          'p_recipient_phone': recipientPhone,
                          'p_pickup_address': {
                            'address_line': pickup.text.trim(),
                            'city': pickupCity.text.trim(),
                          },
                          'p_delivery_address': {
                            'address_line': line.text.trim(),
                            'sector': sector.text.trim(),
                            'city': city.text.trim(),
                          },
                          'p_description': desc.text,
                          'p_weight_kg': weightKg,
                          'p_cash_to_collect': num.tryParse(cash.text) ?? 0,
                          'p_agreed_fee': num.tryParse(fee.text),
                          'p_courier_id': courier,
                        });
                        if (!d.mounted) return;
                        Navigator.pop(d, true);
                      } catch (e) {
                        if (!d.mounted) return;
                        setD(() {
                          sending = false;
                          error = companyError(e);
                        });
                      }
                    },
              child: Text(sending ? 'Envoi…' : 'Créer'),
            ),
          ],
        ),
      ),
    );
    for (final c in [name, phone, pickup, pickupCity, sector, city, line, desc, weight, cash, fee]) {
      c.dispose();
    }
    if (ok != true || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Commande créée.')));
    _reload();
  }

  Future<void> _assign(Map<String, dynamic> order, List<Map<String, dynamic>> couriers) async {
    final active = couriers.where((c) => c['status'] == 'ACTIVE').toList();
    if (active.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Aucun livreur actif : invitez d’abord un livreur.')),
      );
      return;
    }
    final id = await showDialog<String>(
      context: context,
      builder: (d) => SimpleDialog(
        title: const Text('Affecter à'),
        children: [
          for (final c in active)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(d, c['courier_id'].toString()),
              child: Text('${c['name']} · ${c['active_orders']} en cours'),
            ),
        ],
      ),
    );
    if (id == null) return;
    await _run(
      () => ref.read(supabaseProvider)!.rpc('company_assign_order',
          params: {'p_order_id': order['id'], 'p_courier_id': id}),
      'Course affectée, le livreur est prévenu.',
    );
  }

  Future<void> _cancel(Map<String, dynamic> order, {bool returnToSender = false, bool returnReceived = false}) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(returnReceived
            ? 'Colis récupéré ?'
            : returnToSender
                ? 'Livraison impossible ?'
                : 'Annuler cette commande ?'),
        content: returnReceived
            ? const Text('Confirmez que le colis est revenu : la course sera close.')
            : returnToSender
                ? const Text('Le livreur garde la course et rapporte le colis à l’adresse de départ.')
                : null,
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Non')),
          FilledButton(
            onPressed: () => Navigator.pop(d, true),
            child: Text(returnReceived
                ? 'Colis récupéré'
                : returnToSender
                    ? 'Faire revenir le colis'
                    : 'Annuler la commande'),
          ),
        ],
      ),
    );
    if (yes != true) return;
    await _run(
      () => ref.read(supabaseProvider)!.rpc('company_cancel_order', params: {'p_order_id': order['id']}),
      returnReceived
          ? 'Course close : colis récupéré.'
          : returnToSender
              ? 'Le livreur rapporte le colis à l’adresse de départ.'
              : 'Commande annulée.',
    );
  }

  Future<void> _tariff() async {
    final fixed = TextEditingController(text: _fixedFee?.round().toString() ?? '');
    final group = TextEditingController(text: _groupFee?.round().toString() ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Mes tarifs'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: fixed,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(
                labelText: 'Montant fixe par livraison (FCFA)',
                helperText: 'Appliqué aux nouvelles commandes sans prix.',
              ),
            ),
            TextField(
              controller: group,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(
                labelText: 'Prix par course en livraison groupée (FCFA)',
                helperText: 'Pour plusieurs livraisons confiées ensemble.',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Enregistrer')),
        ],
      ),
    );
    final f = num.tryParse(fixed.text);
    final g = num.tryParse(group.text);
    fixed.dispose();
    group.dispose();
    if (ok != true) return;
    await _run(() async {
      await ref.read(supabaseProvider)!.rpc('company_set_tariff',
          params: {'p_fixed_fee': f, 'p_group_fee': g});
      _fixedFee = f;
      _groupFee = g;
    }, 'Tarifs enregistrés.');
  }

  Future<void> _groupPrice(List<Map<String, dynamic>> orders) async {
    final open = orders
        .where((o) => const ['CREATED', 'ASSIGNED', 'ACCEPTED'].contains(o['status']))
        .toList();
    if (open.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Il faut au moins 2 commandes en cours.')),
      );
      return;
    }
    final chosen = <String>{};
    final fee = TextEditingController(text: _groupFee?.round().toString() ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setD) => AlertDialog(
          title: const Text('Prix de livraison groupée'),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: fee,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(labelText: 'Prix par course (FCFA)'),
                ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final o in open)
                        CheckboxListTile(
                          dense: true,
                          value: chosen.contains(o['id'].toString()),
                          onChanged: (v) => setD(() {
                            if (v == true) {
                              chosen.add(o['id'].toString());
                            } else {
                              chosen.remove(o['id'].toString());
                            }
                          }),
                          title: Text('${o['tracking_code']} · ${companyAddressText(o['delivery_address'])}'),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
            FilledButton(
              onPressed: chosen.length < 2 ? null : () => Navigator.pop(d, true),
              child: const Text('Appliquer'),
            ),
          ],
        ),
      ),
    );
    final value = num.tryParse(fee.text);
    fee.dispose();
    if (ok != true || value == null) return;
    await _run(
      () => ref.read(supabaseProvider)!.rpc('company_apply_group_fee',
          params: {'p_order_ids': chosen.toList(), 'p_fee': value}),
      'Prix de groupe appliqué.',
    );
  }

  Future<void> _setFee(Map<String, dynamic> order) async {
    final c = TextEditingController();
    final v = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Prix de la course'),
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
      () => ref.read(supabaseProvider)!.rpc('company_set_order_fee',
          params: {'p_order_id': order['id'], 'p_fee': fee}),
      'Prix enregistré.',
    );
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text('${widget.company['name']}'),
          bottom: const TabBar(tabs: [Tab(text: 'Commandes'), Tab(text: 'Livreurs')]),
          actions: [IconButton(onPressed: _reload, icon: const Icon(Icons.refresh))],
        ),
        body: TabBarView(children: [_ordersTab(), _couriersTab()]),
      ),
    );
  }

  Widget _ordersTab() {
    return FutureBuilder<List<List<Map<String, dynamic>>>>(
      future: Future.wait([_orders, _couriers]),
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snap.hasError) {
          return Center(child: TextButton(onPressed: _reload, child: const Text('Chargement impossible. Réessayer')));
        }
        final orders = snap.data![0];
        final couriers = snap.data![1];
        return Stack(
          children: [
            ListView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 88),
                    itemCount: orders.length + 1,
                    itemBuilder: (_, i) {
                      if (i == 0) {
                        return Card(
                          child: ListTile(
                            leading: const Icon(Icons.payments_outlined),
                            title: Text(
                              'Fixe : ${companyFeeLabel(_fixedFee)} · Groupé : ${companyFeeLabel(_groupFee)}',
                            ),
                            subtitle: orders.isEmpty
                                ? const Text('Aucune commande. Créez la première.')
                                : null,
                            trailing: Wrap(
                              children: [
                                IconButton(
                                  tooltip: 'Prix groupé',
                                  icon: const Icon(Icons.layers_outlined),
                                  onPressed: () => _groupPrice(orders),
                                ),
                                IconButton(
                                  tooltip: 'Mes tarifs',
                                  icon: const Icon(Icons.edit_outlined),
                                  onPressed: _tariff,
                                ),
                              ],
                            ),
                          ),
                        );
                      }
                      final o = orders[i - 1];
                      final status = o['status']?.toString();
                      return Card(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('${o['tracking_code']} · ${companyOrderStatusLabel(status)}',
                                  style: const TextStyle(fontWeight: FontWeight.w700)),
                              Text('De : ${companyAddressText(o['pickup_address'])}'),
                              Text('À : ${companyAddressText(o['delivery_address'])}'),
                              Text('Destinataire : ${o['recipient_name']}'),
                              if (o['courier_name'] != null) Text('Livreur : ${o['courier_name']}'),
                              Text('Prix : ${companyFeeLabel(o['agreed_fee'])}'),
                              if ((num.tryParse('${o['cash_to_collect']}') ?? 0) > 0)
                                Text('À encaisser : ${companyFeeLabel(o['cash_to_collect'])}'),
                              if (const ['ASSIGNED', 'ACCEPTED', 'PICKED_UP', 'RETURNING'].contains(status))
                                HandoverCodeTile(
                                  key: ValueKey('handover-${o['id']}-$status'),
                                  type: 'COMPANY_ORDER',
                                  id: '${o['id']}',
                                  hint: status == 'RETURNING'
                                      ? 'Donnez ce code au livreur quand il vous rapporte le colis.'
                                      : 'Transmettez ce code au destinataire : le livreur le lui demandera à la remise.',
                                ),
                              Wrap(
                                spacing: 8,
                                children: [
                                  if (status == 'CREATED' || status == 'ASSIGNED')
                                    TextButton(
                                      onPressed: () => _assign(o, couriers),
                                      child: Text(status == 'CREATED' ? 'Affecter' : 'Changer de livreur'),
                                    ),
                                  if (status == 'CREATED' || status == 'ASSIGNED' || status == 'ACCEPTED')
                                    TextButton(onPressed: () => _setFee(o), child: const Text('Prix')),
                                  if (status == 'CREATED' || status == 'ASSIGNED' || status == 'ACCEPTED')
                                    TextButton(onPressed: () => _cancel(o), child: const Text('Annuler')),
                                  if (status == 'PICKED_UP')
                                    TextButton(
                                      onPressed: () => _cancel(o, returnToSender: true),
                                      child: const Text('Livraison impossible'),
                                    ),
                                  if (status == 'RETURNING')
                                    TextButton(
                                      onPressed: () => _cancel(o, returnReceived: true),
                                      child: const Text('Colis récupéré'),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
            Positioned(
              right: 16,
              bottom: 16,
              child: FloatingActionButton.extended(
                onPressed: () => _newOrder(couriers),
                icon: const Icon(Icons.add),
                label: const Text('Nouvelle commande'),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _couriersTab() {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _couriers,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final rows = snap.data ?? const [];
        return ListView(
          padding: const EdgeInsets.all(12),
          children: [
            FilledButton.icon(
              onPressed: _addCourier,
              icon: const Icon(Icons.person_add_alt),
              label: const Text('Ajouter un livreur par son code'),
            ),
            const SizedBox(height: 8),
            if (rows.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('Aucun livreur pour le moment.'))),
            for (final c in rows)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.delivery_dining),
                  title: Text('${c['name']}'),
                  subtitle: Text(
                    '${companyCourierStatusLabel(c['status']?.toString())}'
                    '${c['status'] == 'ACTIVE' ? ' · ${c['active_orders']} en cours' : ''}',
                  ),
                  trailing: IconButton(
                    tooltip: 'Retirer',
                    icon: const Icon(Icons.person_remove_outlined),
                    onPressed: () => _run(
                      () => ref.read(supabaseProvider)!.rpc('company_remove_courier', params: {'p_courier_id': c['courier_id']}),
                      'Livreur retiré.',
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
