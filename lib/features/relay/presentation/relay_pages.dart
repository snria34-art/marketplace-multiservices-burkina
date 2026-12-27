import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/format/fcfa_text.dart';
import '../../../core/location/device_location_service.dart';
import '../../../core/providers/repository_providers.dart';

/// Message clair pour les erreurs des écrans de point relais.
String relayErrorLabel(Object error) {
  final t = error.toString();
  const known = {
    'not_relay_operator': 'Ce compte n’est pas responsable d’un point relais.',
    'relay_hand_over_not_allowed': 'Ce colis n’est pas prêt à être remis ici.',
    'relay_confirm_not_allowed': 'Ce colis n’attend plus de confirmation. Actualisez la page.',
    'relay_refuse_not_allowed': 'Ce colis n’attend plus de confirmation. Actualisez la page.',
    'delivery_code_invalid': 'Le code doit avoir 6 chiffres.',
    'delivery_qr_expired': 'Le code a expiré. Demandez au client d’afficher un nouveau code.',
    'delivery_already_done': 'Ce colis a déjà été remis : ce code a déjà servi.',
    'code_attempts_locked': 'Trop d’essais faux : ce code est bloqué 30 minutes.',
    'owner_only': 'Réservé au propriétaire.',
    'name_required': 'Donnez un nom au point relais.',
    'pickup_point_not_found': 'Point relais introuvable.',
    'pickup_point_position_invalid': 'Position GPS invalide. Touchez « Utiliser ma position actuelle ».',
  };
  for (final e in known.entries) {
    if (t.contains(e.key)) return e.value;
  }
  return 'Action impossible. Réessayez.';
}

/// Où en est un colis du point de vue du relais : 'ready' (à remettre),
/// 'to_confirm' (déposé par le livreur, réception à confirmer),
/// 'incoming' (en route vers le relais) ou 'done' (remis).
String relayPackageGroup(Map<String, dynamic> p) {
  if (p['collected_at'] != null) return 'done';
  if (p['received_at'] != null) return 'ready';
  if (p['dropped_at'] != null) return 'to_confirm';
  return 'incoming';
}

/// Écran du responsable d'un point relais : colis attendus et remise contre code.
class RelayOperatorPage extends ConsumerStatefulWidget {
  const RelayOperatorPage({super.key});

  @override
  ConsumerState<RelayOperatorPage> createState() => _RelayOperatorPageState();
}

class _RelayOperatorPageState extends ConsumerState<RelayOperatorPage> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic> _point = const {};
  List<Map<String, dynamic>> _packages = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    setState(() => _loading = true);
    try {
      final r = await client.rpc('my_relay_packages');
      final m = r is Map ? Map<String, dynamic>.from(r) : <String, dynamic>{};
      if (!mounted) return;
      setState(() {
        _point = m['point'] is Map ? Map<String, dynamic>.from(m['point'] as Map) : const {};
        _packages = [
          for (final x in (m['packages'] is List ? m['packages'] as List : const []))
            if (x is Map) Map<String, dynamic>.from(x),
        ];
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = relayErrorLabel(e);
        _loading = false;
      });
    }
  }

  Future<void> _handOver(Map<String, dynamic> p) async {
    final controller = TextEditingController();
    String? errorText;
    final code = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text('Remettre ${p['order_ref']}'),
          content: TextField(
            controller: controller,
            autofocus: true,
            keyboardType: TextInputType.number,
            maxLength: 6,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            onChanged: (_) {
              if (errorText != null) setLocal(() => errorText = null);
            },
            decoration: InputDecoration(
              labelText: 'Code de livraison du client (6 chiffres)',
              errorText: errorText,
              border: const OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
            FilledButton(
              onPressed: () {
                final value = controller.text.replaceAll(RegExp(r'\D'), '');
                if (value.length == 6) {
                  Navigator.pop(ctx, value);
                } else {
                  setLocal(() => errorText = 'Le code doit avoir 6 chiffres.');
                }
              },
              child: const Text('Valider'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (code == null || !mounted) return;
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    try {
      final ok = await client.rpc('relay_hand_over', params: {
        'p_package_id': p['id'],
        'p_code': code,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ok == true ? 'Colis remis au client.' : 'Code incorrect.')),
      );
      if (ok == true) _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(relayErrorLabel(e))));
      }
    }
  }

  /// Le relais confirme avoir reçu le colis du livreur : le client est prévenu.
  Future<void> _confirm(Map<String, dynamic> p) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Confirmer la réception de ${p['order_ref']} ?'),
        content: const Text('Vérifiez que le colis est bien là et en bon état.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Retour')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Confirmer')),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    await _call('relay_confirm_received', {'p_package_id': p['id']}, 'Réception confirmée. Le client est prévenu.');
  }

  /// Le relais refuse le colis : il retourne au livreur, l'équipe est prévenue.
  Future<void> _refuse(Map<String, dynamic> p) async {
    final controller = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Refuser ${p['order_ref']} ?'),
        content: TextField(
          controller: controller,
          maxLength: 300,
          decoration: const InputDecoration(
            labelText: 'Motif (colis abîmé, absent…)',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Retour')),
          FilledButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: const Text('Refuser')),
        ],
      ),
    );
    controller.dispose();
    if (reason == null || !mounted) return;
    await _call(
      'relay_refuse_package',
      {'p_package_id': p['id'], 'p_reason': reason.isEmpty ? null : reason},
      'Colis refusé. Le livreur et l’équipe sont prévenus.',
    );
  }

  Future<void> _call(String fn, Map<String, dynamic> params, String ok) async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    try {
      await client.rpc(fn, params: params);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ok)));
      _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(relayErrorLabel(e))));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final toConfirm = [for (final p in _packages) if (relayPackageGroup(p) == 'to_confirm') p];
    final ready = [for (final p in _packages) if (relayPackageGroup(p) == 'ready') p];
    final incoming = [for (final p in _packages) if (relayPackageGroup(p) == 'incoming') p];
    final done = [for (final p in _packages) if (relayPackageGroup(p) == 'done') p];
    String subtitle(Map<String, dynamic> p) {
      final cash = num.tryParse('${p['cash_to_collect']}') ?? 0;
      return [
        if ('${p['shop'] ?? ''}'.isNotEmpty) '${p['shop']}',
        if (cash > 0 && p['collected_at'] == null) 'À encaisser : ${fcfaText(cash)}',
      ].join(' · ');
    }
    Widget section(String title, List<Map<String, dynamic>> list, {bool action = false}) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text('$title (${list.length})',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            ),
            if (list.isEmpty) const ListTile(title: Text('Aucun colis.')),
            for (final p in list)
              ListTile(
                leading: const Icon(Icons.inventory_2_outlined),
                title: Text('${p['order_ref']}'),
                subtitle: Text(subtitle(p)),
                trailing: action
                    ? FilledButton(onPressed: () => _handOver(p), child: const Text('Remettre'))
                    : null,
              ),
          ],
        );
    return Scaffold(
      appBar: AppBar(title: Text(_point['name']?.toString() ?? 'Point relais')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!)))
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    children: [
                      if (toConfirm.isNotEmpty) ...[
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                          child: Text('Déposés par le livreur : à confirmer (${toConfirm.length})',
                              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                        ),
                        for (final p in toConfirm)
                          Card(
                            margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('${p['order_ref']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                                  if (subtitle(p).isNotEmpty) Text(subtitle(p)),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 8,
                                    children: [
                                      FilledButton(
                                        onPressed: () => _confirm(p),
                                        child: const Text('Confirmer la réception'),
                                      ),
                                      OutlinedButton(onPressed: () => _refuse(p), child: const Text('Refuser')),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                      section('À remettre aux clients', ready, action: true),
                      section('En route vers le relais', incoming),
                      section('Remis ces 7 derniers jours', done),
                      const SizedBox(height: 24),
                    ],
                  ),
                ),
    );
  }
}

/// Le propriétaire crée ou modifie un point relais et désigne son responsable.
class OwnerRelaysPage extends ConsumerStatefulWidget {
  const OwnerRelaysPage({super.key});

  @override
  ConsumerState<OwnerRelaysPage> createState() => _OwnerRelaysPageState();
}

class _OwnerRelaysPageState extends ConsumerState<OwnerRelaysPage> {
  final _name = TextEditingController();
  final _address = TextEditingController();
  final _city = TextEditingController();
  final _hours = TextEditingController();
  final _operator = TextEditingController();
  bool _saving = false;
  bool _locating = false;

  /// Point en cours de modification ; `null` = nouveau point.
  String? _editingId;
  bool _active = true;
  double? _latitude;
  double? _longitude;
  late Future<List<Map<String, dynamic>>> _future = _load();

  @override
  void dispose() {
    for (final c in [_name, _address, _city, _hours, _operator]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<List<Map<String, dynamic>>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    // Liste complète (points fermés et responsable compris) réservée au propriétaire.
    final r = await client.rpc('owner_list_pickup_points');
    return [
      for (final x in (r is List ? r : const []))
        if (x is Map) Map<String, dynamic>.from(x),
    ];
  }

  void _say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  void _startEdit(Map<String, dynamic> p) {
    String text(String key) => p[key]?.toString() ?? '';
    setState(() {
      _editingId = p['id']?.toString();
      _name.text = text('name');
      _address.text = text('address');
      _city.text = text('city');
      _hours.text = text('opening_hours');
      _operator.text = text('operator_user_id');
      _active = p['active'] != false;
      _latitude = (p['latitude'] as num?)?.toDouble();
      _longitude = (p['longitude'] as num?)?.toDouble();
    });
  }

  void _resetForm() {
    for (final c in [_name, _address, _city, _hours, _operator]) {
      c.clear();
    }
    setState(() {
      _editingId = null;
      _active = true;
      _latitude = null;
      _longitude = null;
    });
  }

  /// Remplit la position avec celle du téléphone (à faire sur place).
  Future<void> _useCurrentPosition() async {
    if (_locating) return;
    setState(() => _locating = true);
    try {
      final position = await DeviceLocationService.current();
      if (!mounted) return;
      setState(() {
        _latitude = position.latitude;
        _longitude = position.longitude;
      });
      _say('Position ajoutée. Touchez « Enregistrer » pour la garder.');
    } catch (e) {
      // DeviceLocationService explique déjà le problème en français
      // (GPS coupé, autorisation refusée).
      final text = e is StateError ? e.message : '';
      _say(text.isNotEmpty
          ? 'Position indisponible : $text'
          : 'Position indisponible : activez le GPS et autorisez la localisation.');
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _save() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    final operator = _operator.text.trim();
    if (operator.isNotEmpty && !RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(operator)) {
      _say('Identifiant du responsable invalide (36 caractères).');
      return;
    }
    final editing = _editingId != null;
    setState(() => _saving = true);
    try {
      await client.rpc('owner_upsert_pickup_point', params: {
        'p_id': _editingId,
        'p_name': _name.text,
        'p_address': _address.text,
        'p_city': _city.text,
        'p_latitude': _latitude,
        'p_longitude': _longitude,
        'p_opening_hours': _hours.text,
        'p_operator_user_id': operator.isEmpty ? null : operator,
        'p_active': _active,
      });
      if (!mounted) return;
      _resetForm();
      setState(() => _future = _load());
      _say(editing ? 'Point relais modifié.' : 'Point relais ajouté.');
    } catch (e) {
      _say(relayErrorLabel(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget field(TextEditingController c, String label) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: TextField(
            controller: c,
            decoration: InputDecoration(labelText: label, border: const OutlineInputBorder(), isDense: true),
          ),
        );
    final editing = _editingId != null;
    final hasPosition = _latitude != null && _longitude != null;
    return Scaffold(
      appBar: AppBar(title: const Text('Points relais')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(editing ? 'Modifier le point relais' : 'Ajouter un point relais',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          field(_name, 'Nom du commerce'),
          field(_address, 'Adresse et repère'),
          field(_city, 'Ville'),
          field(_hours, 'Horaires'),
          field(_operator, 'Identifiant du compte responsable'),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(hasPosition ? Icons.check_circle : Icons.my_location,
                color: hasPosition ? Colors.green : null),
            title: Text(hasPosition
                ? 'Position : ${_latitude!.toStringAsFixed(5)}, ${_longitude!.toStringAsFixed(5)}'
                : 'Position GPS non renseignée'),
            subtitle: const Text('Placez-vous dans le commerce pour une position exacte.'),
            trailing: hasPosition
                ? IconButton(
                    tooltip: 'Retirer la position',
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(() {
                      _latitude = null;
                      _longitude = null;
                    }),
                  )
                : null,
          ),
          OutlinedButton.icon(
            onPressed: _locating || _saving ? null : _useCurrentPosition,
            icon: _locating
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.my_location),
            label: Text(_locating ? 'Recherche de la position…' : 'Utiliser ma position actuelle'),
          ),
          if (editing)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _active,
              onChanged: _saving ? null : (v) => setState(() => _active = v),
              title: const Text('Point relais ouvert'),
              subtitle: Text(_active
                  ? 'Les clients peuvent le choisir.'
                  : 'Fermé : les clients ne le voient plus.'),
            ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(_saving
                ? 'Enregistrement…'
                : editing
                    ? 'Enregistrer'
                    : 'Ajouter'),
          ),
          if (editing)
            TextButton(
              onPressed: _saving ? null : _resetForm,
              child: const Text('Annuler la modification'),
            ),
          const Divider(height: 32),
          FutureBuilder<List<Map<String, dynamic>>>(
            future: _future,
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snap.hasError) {
                return Column(
                  children: [
                    Text(relayErrorLabel(snap.error!), textAlign: TextAlign.center),
                    TextButton(
                      onPressed: () => setState(() => _future = _load()),
                      child: const Text('Réessayer'),
                    ),
                  ],
                );
              }
              final list = snap.data ?? const [];
              if (list.isEmpty) return const Text('Aucun point relais.');
              return Column(
                children: [
                  for (final p in list)
                    ListTile(
                      leading: Icon(
                        p['active'] == false ? Icons.store_mall_directory_outlined : Icons.storefront_outlined,
                        color: p['active'] == false ? Colors.grey : null,
                      ),
                      title: Text('${p['name']}'),
                      subtitle: Text([
                        '${p['city'] ?? ''} ${p['address'] ?? ''}'.trim(),
                        if (p['active'] == false) 'Fermé',
                      ].where((x) => x.isNotEmpty).join(' • ')),
                      trailing: const Icon(Icons.edit_outlined),
                      selected: p['id']?.toString() == _editingId,
                      onTap: _saving ? null : () => _startEdit(p),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
