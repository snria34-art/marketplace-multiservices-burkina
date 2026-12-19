import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/repository_providers.dart';
import 'kyc_page.dart';
import '../../../core/theme/app_colors.dart';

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
      var message = 'Envoi impossible : $text';
      for (final e in _errors.entries) {
        if (text.contains(e.key)) message = e.value;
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
            return Center(child: Text('Chargement impossible : ${snapshot.error}'));
          }
          final data = snapshot.data ?? const {};
          final seller = data['seller'] is Map ? Map<String, dynamic>.from(data['seller'] as Map) : null;
          final courier = data['courier'] is Map ? Map<String, dynamic>.from(data['courier'] as Map) : null;
          final kyc = data['kyc'] is Map ? Map<String, dynamic>.from(data['kyc'] as Map) : null;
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
                        Text('${seller['business_name']} • '
                            '${_statusLabels[seller['status']] ?? seller['status']}'),
                        _kycRow(kyc),
                        const SizedBox(height: 8),
                        Wrap(spacing: 8, children: [
                          if ((seller['shops'] ?? 0) == 0)
                            FilledButton(
                              onPressed: () => context.push('/seller/shop'),
                              child: const Text('Créer ma boutique'),
                            )
                          else
                            OutlinedButton(
                              onPressed: () => context.push('/seller/dashboard'),
                              child: const Text('Mon espace fournisseur'),
                            ),
                          if ((seller['shops'] ?? 0) != 0)
                            OutlinedButton.icon(
                              onPressed: () => context.push('/seller/agents'),
                              icon: const Icon(Icons.group_add_outlined),
                              label: const Text('Ajouter mes vendeurs'),
                            ),
                          if (seller['status'] == 'REJECTED')
                            OutlinedButton(
                              onPressed: _busy ? null : _askSeller,
                              child: const Text('Renvoyer ma demande'),
                            ),
                        ]),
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
