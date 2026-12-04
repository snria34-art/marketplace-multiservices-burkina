import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/repository_providers.dart';

/// Devenir vendeur ou livreur : demande puis validation par l'administration.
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
    return raw is Map ? Map<String, dynamic>.from(raw) : const {};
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
        title: 'Devenir vendeur',
        fields: ['Nom commercial', 'Téléphone professionnel'],
        note: 'Après validation, votre boutique et vos produits pourront être publiés.',
      ),
    );
    if (values == null) return;
    await _run(
      () => ref.read(supabaseProvider)!.rpc('request_seller_account', params: {
        'p_business_name': values[0],
        'p_business_phone': values[1],
      }),
      'Demande envoyée. Créez maintenant votre boutique.',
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
                        leading: Icon(Icons.storefront, color: Color(0xFFE5322D)),
                        title: Text('Vendre sur la plateforme',
                            style: TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text('Boutique, produits, achats groupés, encaissement Mobile Money.'),
                      ),
                      if (seller == null)
                        FilledButton(
                          onPressed: _busy ? null : _askSeller,
                          child: const Text('Devenir vendeur'),
                        )
                      else ...[
                        Text('${seller['business_name']} • '
                            '${_statusLabels[seller['status']] ?? seller['status']}'),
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
                              child: const Text('Mon espace vendeur'),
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
                        leading: Icon(Icons.delivery_dining, color: Color(0xFFE5322D)),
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
