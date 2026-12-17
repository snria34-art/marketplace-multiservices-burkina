import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/widgets/account_session_action_button.dart';
import '../data/provider_modules.dart';
import '../data/provider_repository.dart';

class ProviderApplicationPage extends ConsumerStatefulWidget {
  const ProviderApplicationPage({super.key});

  @override
  ConsumerState<ProviderApplicationPage> createState() =>
      _ProviderApplicationPageState();
}

class _ProviderApplicationPageState
    extends ConsumerState<ProviderApplicationPage> {
  static IconData _icon(String type) => switch (type) {
        'TAXI' => Icons.local_taxi_outlined,
        'MOTO_TAXI' => Icons.two_wheeler,
        'VTC' => Icons.directions_car_outlined,
        'VEHICLE_RENTAL' => Icons.car_rental,
        'TRANSPORT_COMPANY' => Icons.directions_bus_outlined,
        'FREIGHT' => Icons.local_shipping_outlined,
        'COURIER' => Icons.delivery_dining,
        'MECHANIC' => Icons.build_outlined,
        'ACCOMMODATION' => Icons.hotel_outlined,
        'REAL_ESTATE' => Icons.home_work_outlined,
        'EVENTS' => Icons.event_outlined,
        'EMPLOYER' => Icons.work_outline,
        'PROFESSIONAL' => Icons.gavel_outlined,
        'TRAINING' => Icons.school_outlined,
        'BEAUTY' => Icons.spa_outlined,
        'HOME_SERVICES' => Icons.plumbing_outlined,
        'DIGITAL' => Icons.computer_outlined,
        'CREATIVE' => Icons.camera_alt_outlined,
        _ => Icons.storefront_outlined,
      };

  final _name = TextEditingController();
  final _description = TextEditingController();
  String _type = 'BEAUTY';
  bool _submitting = false;
  String? _submittedId;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final name = _name.text.trim();
    if (name.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Indiquez un nom de prestataire valide.')),
      );
      return;
    }

    final repo = ref.read(providerRepositoryProvider);
    if (repo == null || _submitting) return;

    setState(() => _submitting = true);
    try {
      final result = await repo.apply(
        type: _type,
        name: name,
        description: _description.text.trim(),
      );
      if (!mounted) return;
      setState(() => _submittedId = result);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Demande non envoyée : ${providerErrorMessage(error)}')),
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Devenir prestataire'),
        actions: const [AccountSessionActionButton()],
      ),
      body: _submittedId != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.verified_user_outlined, size: 52),
                    const SizedBox(height: 12),
                    Text(
                      'Demande envoyée',
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Votre dossier est en attente de vérification. '
                      'Pour que l’équipe puisse le valider, envoyez aussi '
                      'votre pièce d’identité et une photo de votre visage.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: () => context.push('/identite'),
                      icon: const Icon(Icons.badge_outlined),
                      label: const Text('Envoyer ma pièce d’identité'),
                    ),
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: () => context.go('/provider'),
                      child: const Text('Voir mon espace prestataire'),
                    ),
                  ],
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  'Proposez vos services sur Marketplace Multiservices Burkina.',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Choisissez votre activité et envoyez une demande. '
                  'La validation des informations et des justificatifs '
                  'sera effectuée avant l’activation du profil.',
                ),
                const SizedBox(height: 20),
                DropdownButtonFormField<String>(
                  initialValue: _type,
                  decoration: const InputDecoration(
                    labelText: 'Type de prestataire',
                    border: OutlineInputBorder(),
                  ),
                  isExpanded: true,
                  items: providerTypeLabels.entries
                      .map(
                        (item) => DropdownMenuItem(
                          value: item.key,
                          child: Row(
                            children: [
                              Icon(_icon(item.key), size: 20),
                              const SizedBox(width: 10),
                              Flexible(
                                child: Text(
                                  item.value,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: _submitting
                      ? null
                      : (value) {
                          if (value != null) setState(() => _type = value);
                        },
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _name,
                  maxLength: 100,
                  decoration: const InputDecoration(
                    labelText: 'Nom public / Nom de l’entreprise',
                    hintText: 'Ex. Taxi Wendpanga, Transport du Centre…',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _description,
                  maxLength: 1000,
                  minLines: 3,
                  maxLines: 5,
                  decoration: const InputDecoration(
                    labelText: 'Présentation de votre activité',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  child: ListTile(
                    leading: Icon(_icon(_type)),
                    title: Text(providerTypeLabels[_type] ?? _type),
                    subtitle: const Text(
                      'Activation après vérification de votre identité par l’équipe.',
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                FilledButton.icon(
                  onPressed: _submitting ? null : _submit,
                  icon: _submitting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.send_outlined),
                  label: const Text('Envoyer ma demande'),
                ),
              ],
            ),
    );
  }
}
