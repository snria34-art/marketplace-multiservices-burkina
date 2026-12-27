import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show FileOptions;

import '../../../core/providers/repository_providers.dart';
import '../../market_agents/data/market_agent_repository.dart';
import '../../market_agents/market_agent_labels.dart';
import '../../market_agents/presentation/market_dialogs.dart';
import '../../transport_agents/data/transport_agent_repository.dart';
import '../../transport_agents/presentation/transport_agent_signup_dialog.dart';
import '../../transport_agents/transport_agent_labels.dart';
import '../seller_request_view.dart';
import 'kyc_page.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/format/error_text.dart';
import '../../../core/media/safe_media_picker.dart';

/// Devenir fournisseur ou livreur : demande + pièce d'identité, puis validation
/// par l'administration. Les vendeurs sont ajoutés par le fournisseur lui-même.
class PartnerPage extends ConsumerStatefulWidget {
  const PartnerPage({super.key});

  @override
  ConsumerState<PartnerPage> createState() => _PartnerPageState();
}

class _PartnerPageState extends ConsumerState<PartnerPage> {
  late Future<Map<String, dynamic>> _future = _load();
  bool _busy = false;

  Future<Map<String, dynamic>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const {};
    final raw = await client.rpc('my_partner_status');
    final data = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    try {
      final kyc = await client.rpc('my_kyc');
      if (kyc is Map) data['kyc'] = Map<String, dynamic>.from(kyc);
    } catch (_) {}
    try {
      data['transport'] = await TransportAgentRepository(client).myAgents();
    } catch (_) {}
    try {
      data['market'] = await MarketAgentRepository(client).myAgent();
    } catch (_) {}
    return data;
  }

  Widget _kycRow(Map<String, dynamic>? kyc) {
    final status = kyc?['status']?.toString();
    final done = status == 'APPROVED' || status == 'PENDING';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        status == 'APPROVED' ? Icons.verified : Icons.badge_outlined,
        color: status == 'APPROVED' ? AppColors.green : AppColors.red,
      ),
      title: Text('Pièce d’identité : ${kycStatusLabel(status)}'),
      subtitle: done ? null : const Text('Obligatoire : recto, verso et photo du visage.'),
      trailing: done ? null : const Icon(Icons.chevron_right),
      onTap: done
          ? null
          : () async {
              await context.push('/identite');
              if (mounted) setState(() => _future = _load());
            },
    );
  }

  static const _errors = {
    'business_name_invalid': 'Nom commercial invalide (2 à 120 caractères).',
    'business_phone_invalid': 'Numéro de téléphone invalide.',
    'phone_invalid': 'Numéro de téléphone invalide.',
    'zone_required': 'Indiquez votre zone (ville ou quartiers).',
    'plate_invalid': 'Numéro de plaque invalide (4 à 20 caractères).',
    'vehicle_photo_missing': 'La photo du véhicule n’a pas été reçue. Réessayez.',
    'application_not_found': 'Envoyez d’abord votre demande de livreur.',
    'market_days_required': 'Choisissez au moins un jour de marché.',
  };

  Future<void> _run(Future<void> Function() action, String success) async {
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(success)));
      setState(() => _future = _load());
    } catch (error) {
      if (!mounted) return;
      final text = error.toString();
      var message = friendlyErrorWith('Envoi impossible', error);
      for (final e in _errors.entries) {
        if (text.contains(e.key)) {
          message = e.value;
          break;
        }
      }
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _askSeller() async {
    final values = await showDialog<List<String>>(
      context: context,
      builder: (_) => const _FormDialog(
        title: 'Devenir fournisseur',
        fields: ['Nom de l’entreprise ou de la boutique', 'Téléphone professionnel'],
        note: 'Ensuite : envoyez votre pièce d’identité. Après validation, vous publiez '
            'vos produits et ajoutez vous-même vos vendeurs.',
      ),
    );
    if (values == null) return;
    await _run(
      () => ref.read(supabaseProvider)!.rpc('request_seller_account', params: {
        'p_business_name': values[0],
        'p_business_phone': values[1],
      }),
      'Demande envoyée. Envoyez maintenant votre pièce d’identité.',
    );
  }

  Future<void> _askCourier() async {
    final values = await showDialog<List<String>>(
      context: context,
      builder: (_) => const _FormDialog(
        title: 'Devenir livreur',
        fields: ['Zone (ville, quartiers)', 'Téléphone'],
        choices: {'MOTO': 'Moto', 'VELO': 'Vélo', 'TRICYCLE': 'Tricycle', 'VOITURE': 'Voiture', 'A_PIED': 'À pied'},
        note: 'L’administration vérifie votre demande avant d’ouvrir les missions.',
      ),
    );
    if (values == null) return;
    await _run(
      () => ref.read(supabaseProvider)!.rpc('request_courier_account', params: {
        'p_zone': values[0],
        'p_phone': values[1],
        'p_vehicle_type': values[2],
      }),
      'Demande envoyée. Vous serez prévenu après la vérification.',
    );
    if (mounted && courierVehicleNeedsPlate(values[2])) await _addVehicle();
  }

  /// Plaque et photo du véhicule (moto, tricycle, voiture), en privé.
  /// Avec [transportKind] : véhicule d'un agent de transport (taxi, car, camion…).
  Future<void> _addVehicle({String? transportKind}) async {
    final result = await showDialog<(String, List<int>)>(
      context: context,
      builder: (_) => const _VehicleDialog(),
    );
    if (result == null || !mounted) return;
    await _run(() async {
      final client = ref.read(supabaseProvider)!;
      final user = client.auth.currentUser;
      if (user == null) throw StateError('not_authenticated');
      final path = '${user.id}/vehicle-${DateTime.now().millisecondsSinceEpoch}.jpg';
      await client.storage.from('kyc').uploadBinary(path, Uint8List.fromList(result.$2),
          fileOptions: const FileOptions(contentType: 'image/jpeg', upsert: true));
      if (transportKind != null) {
        await TransportAgentRepository(client).setVehicle(transportKind, result.$1, path);
      } else {
        await client.rpc('courier_set_vehicle', params: {
          'p_plate_number': result.$1,
          'p_vehicle_photo_path': path,
        });
      }
    }, 'Véhicule enregistré.');
  }

  Future<void> _askTransportAgent([String? kind]) async {
    final signup = await showDialog<TransportAgentSignup>(
      context: context,
      builder: (_) => TransportAgentSignupDialog(initialKind: kind),
    );
    if (signup == null || !mounted) return;
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    await _run(
      () => TransportAgentRepository(client).requestAgent(
        kind: signup.kind,
        displayName: signup.displayName,
        zone: signup.zone,
        phone: signup.phone,
        vehicleType: signup.vehicleType,
        seatCount: signup.seatCount,
      ),
      'Demande envoyée. Envoyez maintenant votre pièce d’identité.',
    );
    if (mounted && transportAgentNeedsVehicle(signup.kind, signup.vehicleType)) {
      await _addVehicle(transportKind: signup.kind);
    }
  }

  Future<void> _askMarketAgent() async {
    final signup = await showDialog<MarketAgentSignup>(
      context: context,
      builder: (_) => const MarketAgentSignupDialog(),
    );
    if (signup == null || !mounted) return;
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    await _run(
      () => MarketAgentRepository(client).requestAgent(
        displayName: signup.displayName,
        market: signup.market,
        phone: signup.phone,
        days: signup.days,
      ),
      'Demande envoyée. Envoyez maintenant votre pièce d’identité.',
    );
  }

  Widget _marketCard(Map<String, dynamic>? agent, Map<String, dynamic>? kyc) {
    final status = agent?['status']?.toString();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.shopping_basket_outlined, color: AppColors.green),
              title: Text('Agent d’achat au marché', style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text('Vous recevez les listes de condiments des clients, vous achetez au marché '
                  'les jours choisis, puis un livreur apporte les achats.'),
            ),
            if (agent != null) ...[
              Text('${agent['market']} • ${marketDaysText(agent['days'])} • '
                  '${_statusLabels[status] ?? status}'),
              if (agent['note'] != null) Text('Motif : ${agent['note']}'),
              _kycRow(kyc),
            ],
            const SizedBox(height: 8),
            if (status == 'APPROVED')
              FilledButton(
                onPressed: () => context.push('/agent-marche'),
                child: const Text('Espace marché'),
              )
            else if (agent == null || status == 'REJECTED')
              OutlinedButton(
                onPressed: _busy ? null : () => _askMarketAgent(),
                child: Text(agent == null ? 'Devenir agent d’achat' : 'Renvoyer ma demande'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _transportCard(List<Map<String, dynamic>> agents, Map<String, dynamic>? kyc) {
    final approved = agents.any((a) => a['status'] == 'APPROVED');
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.local_taxi, color: AppColors.red),
              title: Text('Transport et dépannage', style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text('Taxi, compagnie de bus, fret, colis, location de véhicules ou mécanicien. '
                  'Les clients vous paient directement.'),
            ),
            for (final a in agents) ...[
              Text('${transportKindLabel('${a['kind']}')} : ${a['display_name']} • '
                  '${_statusLabels[a['status']] ?? a['status']}'),
              if (a['vehicle_needed'] == true) _vehicleRow(a, transportKind: '${a['kind']}'),
              if (a['note'] != null) Text('Motif : ${a['note']}'),
              if (a['status'] == 'REJECTED')
                TextButton(
                  onPressed: _busy ? null : () => _askTransportAgent('${a['kind']}'),
                  child: const Text('Renvoyer ma demande'),
                ),
            ],
            if (agents.isNotEmpty) _kycRow(kyc),
            const SizedBox(height: 8),
            Wrap(spacing: 8, children: [
              if (approved)
                FilledButton(
                  onPressed: () => context.push('/agent-transport'),
                  child: const Text('Espace transport'),
                ),
              OutlinedButton(
                onPressed: _busy ? null : () => _askTransportAgent(),
                child: Text(agents.isEmpty ? 'Devenir agent de transport' : 'Ajouter une activité'),
              ),
            ]),
          ],
        ),
      ),
    );
  }

  Widget _vehicleRow(Map<String, dynamic> courier, {String? transportKind}) {
    final plate = courier['plate_number']?.toString() ?? '';
    final done = plate.isNotEmpty && courier['has_vehicle_photo'] == true;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        done ? Icons.two_wheeler : Icons.add_a_photo_outlined,
        color: done ? AppColors.green : AppColors.red,
      ),
      title: Text(done ? 'Véhicule : $plate' : 'Véhicule : à compléter'),
      subtitle: done ? null : const Text('Obligatoire : numéro de plaque et photo du véhicule.'),
      trailing: const Icon(Icons.chevron_right),
      onTap: _busy ? null : () => _addVehicle(transportKind: transportKind),
    );
  }

  Widget _sellerButton(SellerAction action) {
    switch (action) {
      case SellerAction.createShop:
        return FilledButton(
          onPressed: () => context.push('/seller/shop'),
          child: const Text('Créer ma boutique'),
        );
      case SellerAction.prepareShop:
        return OutlinedButton(
          onPressed: () => context.push('/seller/shop'),
          child: const Text('Voir ma boutique en attente'),
        );
      case SellerAction.openSpace:
        return OutlinedButton(
          onPressed: () => context.push('/seller/dashboard'),
          child: const Text('Mon espace fournisseur'),
        );
      case SellerAction.addStaff:
        return OutlinedButton.icon(
          onPressed: () => context.push('/seller/agents'),
          icon: const Icon(Icons.group_add_outlined),
          label: const Text('Ajouter mes vendeurs'),
        );
      case SellerAction.resend:
        return FilledButton(
          onPressed: _busy ? null : _askSeller,
          child: const Text('Renvoyer ma demande'),
        );
    }
  }

  static const _statusLabels = {
    'PENDING': 'En cours de vérification',
    'UNVERIFIED': 'En cours de vérification',
    'VERIFIED': 'Validé',
    'APPROVED': 'Validé',
    'REJECTED': 'Refusé',
  };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Devenir partenaire')),
      body: FutureBuilder<Map<String, dynamic>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(child: Text('Chargement impossible. ${friendlyError(snapshot.error)}'));
          }
          final data = snapshot.data ?? const {};
          final seller = data['seller'] is Map ? Map<String, dynamic>.from(data['seller'] as Map) : null;
          final courier = data['courier'] is Map ? Map<String, dynamic>.from(data['courier'] as Map) : null;
          final kyc = data['kyc'] is Map ? Map<String, dynamic>.from(data['kyc'] as Map) : null;
          // L'agent d'achat au marché a sa propre carte.
          final transport = data['transport'] is List
              ? (data['transport'] as List)
                  .whereType<Map>()
                  .map((e) => Map<String, dynamic>.from(e))
                  .where((e) => e['kind'] != 'MARKET')
                  .toList()
              : const <Map<String, dynamic>>[];
          final market = data['market'] is Map ? Map<String, dynamic>.from(data['market'] as Map) : null;
          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.storefront, color: AppColors.red),
                        title: Text('Devenir fournisseur',
                            style: TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text('Votre boutique, vos produits, l’encaissement Mobile Money. '
                            'Vos vendeurs : c’est vous qui les ajoutez à votre équipe.'),
                      ),
                      if (seller == null)
                        FilledButton(
                          onPressed: _busy ? null : _askSeller,
                          child: const Text('Devenir fournisseur'),
                        )
                      else ...[
                        Builder(builder: (context) {
                          final view = sellerRequestView(
                            status: seller['status']?.toString(),
                            shops: int.tryParse('${seller['shops'] ?? 0}') ?? 0,
                          );
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('${seller['business_name']} • ${view.label}'),
                              if (view.hint != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text(view.hint!,
                                      style: TextStyle(
                                          color: seller['status'] == 'REJECTED'
                                              ? AppColors.red
                                              : null)),
                                ),
                              _kycRow(kyc),
                              const SizedBox(height: 8),
                              Wrap(spacing: 8, runSpacing: 8, children: [
                                for (final action in view.actions) _sellerButton(action),
                              ]),
                            ],
                          );
                        }),
                      ],
                    ],
                  ),
                ),
              ),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.delivery_dining, color: AppColors.red),
                        title: Text('Livrer des colis',
                            style: TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text('Prenez des missions près de chez vous, payé par livraison.'),
                      ),
                      if (courier == null)
                        FilledButton(
                          onPressed: _busy ? null : _askCourier,
                          child: const Text('Devenir livreur'),
                        )
                      else ...[
                        Text('${courier['zone']} • '
                            '${_statusLabels[courier['status']] ?? courier['status']}'),
                        _kycRow(kyc),
                        if (courier['vehicle_needed'] == true) _vehicleRow(courier),
                        if (courier['note'] != null) Text('Motif : ${courier['note']}'),
                        const SizedBox(height: 8),
                        if (courier['status'] == 'APPROVED')
                          FilledButton(
                            onPressed: () => context.push('/courier'),
                            child: const Text('Espace livreur'),
                          )
                        else if (courier['status'] == 'REJECTED')
                          OutlinedButton(
                            onPressed: _busy ? null : _askCourier,
                            child: const Text('Renvoyer ma demande'),
                          ),
                      ],
                    ],
                  ),
                ),
              ),
              _transportCard(transport, kyc),
              _marketCard(market, kyc),
              ListTile(
                leading: const Icon(Icons.gavel_outlined),
                title: const Text('Règlement des partenaires'),
                subtitle: const Text('Ce que la Plateforme attend des boutiques, prestataires et livreurs'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push('/legal/reglement'),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _FormDialog extends StatefulWidget {
  const _FormDialog({
    required this.title,
    required this.fields,
    required this.note,
    this.choices,
  });

  final String title;
  final List<String> fields;
  final String note;
  final Map<String, String>? choices;

  @override
  State<_FormDialog> createState() => _FormDialogState();
}

class _FormDialogState extends State<_FormDialog> {
  late final List<TextEditingController> _controllers =
      [for (final _ in widget.fields) TextEditingController()];
  String? _choice;

  @override
  void dispose() {
    for (final c in _controllers) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final choices = widget.choices;
    final ready = _controllers.every((c) => c.text.trim().length >= 2) &&
        (choices == null || _choice != null);
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < widget.fields.length; i++)
              TextField(
                controller: _controllers[i],
                keyboardType: widget.fields[i].contains('éléphone')
                    ? TextInputType.phone
                    : TextInputType.text,
                decoration: InputDecoration(labelText: widget.fields[i]),
                onChanged: (_) => setState(() {}),
              ),
            if (choices != null)
              DropdownButtonFormField<String>(
                initialValue: _choice,
                decoration: const InputDecoration(labelText: 'Moyen de transport'),
                items: [
                  for (final e in choices.entries)
                    DropdownMenuItem(value: e.key, child: Text(e.value)),
                ],
                onChanged: (v) => setState(() => _choice = v),
              ),
            const SizedBox(height: 8),
            Text(widget.note, style: const TextStyle(fontSize: 12)),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
        FilledButton(
          onPressed: ready
              ? () => Navigator.pop(context, [
                    for (final c in _controllers) c.text.trim(),
                    if (choices != null) _choice!,
                  ])
              : null,
          child: const Text('Envoyer'),
        ),
      ],
    );
  }
}

/// Véhicules qui demandent une plaque et une photo.
bool courierVehicleNeedsPlate(String? vehicleType) =>
    const {'MOTO', 'TRICYCLE', 'VOITURE'}.contains(vehicleType?.toUpperCase());

class _VehicleDialog extends StatefulWidget {
  const _VehicleDialog();

  @override
  State<_VehicleDialog> createState() => _VehicleDialogState();
}

class _VehicleDialogState extends State<_VehicleDialog> {
  final _plate = TextEditingController();
  List<int>? _photo;

  @override
  void dispose() {
    _plate.dispose();
    super.dispose();
  }

  Future<void> _take() async {
    final photo = await pickImageSafely(
      source: ImageSource.camera,
      maxWidth: 1600,
      imageQuality: 85,
    );
    if (photo == null) return;
    final bytes = await photo.readAsBytes();
    if (mounted) setState(() => _photo = bytes);
  }

  @override
  Widget build(BuildContext context) {
    final ready = _plate.text.trim().length >= 4 && _photo != null;
    return AlertDialog(
      title: const Text('Votre véhicule'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _plate,
              textCapitalization: TextCapitalization.characters,
              maxLength: 20,
              decoration: const InputDecoration(labelText: 'Numéro de plaque'),
              onChanged: (_) => setState(() {}),
            ),
            OutlinedButton.icon(
              onPressed: _take,
              icon: Icon(_photo == null ? Icons.photo_camera_outlined : Icons.check_circle,
                  color: _photo == null ? null : AppColors.green),
              label: Text(_photo == null
                  ? 'Photo du véhicule (plaque visible)'
                  : 'Photo prise : la reprendre'),
            ),
            const SizedBox(height: 8),
            const Text(
              'La photo reste privée : seule l’administration la voit pour valider votre compte.',
              style: TextStyle(fontSize: 12),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
        FilledButton(
          onPressed: ready ? () => Navigator.pop(context, (_plate.text.trim(), _photo!)) : null,
          child: const Text('Enregistrer'),
        ),
      ],
    );
  }
}

