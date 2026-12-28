import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../modules/application/module_controller.dart';
import '../transport_agent_labels.dart';

/// Ce que l'agent remplit pour s'inscrire.
class TransportAgentSignup {
  const TransportAgentSignup({
    required this.kind,
    required this.displayName,
    required this.zone,
    required this.phone,
    this.vehicleType,
    this.seatCount,
  });

  final String kind;
  final String displayName;
  final String zone;
  final String phone;
  final String? vehicleType;
  final int? seatCount;
}

/// Inscription d'un agent de transport : type, nom, zone, téléphone, véhicule.
class TransportAgentSignupDialog extends ConsumerStatefulWidget {
  const TransportAgentSignupDialog({super.key, this.initialKind});

  final String? initialKind;

  @override
  ConsumerState<TransportAgentSignupDialog> createState() => _TransportAgentSignupDialogState();
}

class _TransportAgentSignupDialogState extends ConsumerState<TransportAgentSignupDialog> {
  late String? _kind = widget.initialKind;
  String? _vehicle;
  final _name = TextEditingController();
  final _zone = TextEditingController();
  final _phone = TextEditingController();
  final _seats = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    _zone.dispose();
    _phone.dispose();
    _seats.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final modules = ref.watch(enabledModulesProvider);
    final enabled = modules.asData?.value;
    // Tant que la liste des services ouverts n'est pas connue, on ne propose
    // aucun métier (sinon un service fermé pourrait être choisi). En cas
    // d'erreur de chargement, on garde l'ancien comportement : tous.
    final loading = modules.isLoading && enabled == null;
    final kinds = {
      if (!loading)
        ...signupTransportKinds(enabled == null ? null : {for (final m in enabled) m.key}),
      // Un agent déjà inscrit garde son type, même si le module est fermé.
      if (widget.initialKind != null && transportAgentKinds[widget.initialKind] != null)
        widget.initialKind!: transportAgentKinds[widget.initialKind]!,
    };
    final kind = _kind;
    final vehicles = kind == null ? const <String, String>{} : transportVehicleChoices(kind);
    final seats = int.tryParse(_seats.text.trim());
    final ready = kind != null &&
        kinds.containsKey(kind) &&
        _name.text.trim().length >= 2 &&
        _zone.text.trim().length >= 2 &&
        _phone.text.trim().length >= 8 &&
        (vehicles.isEmpty || _vehicle != null) &&
        (kind != 'BUS' || (seats != null && seats >= 1 && seats <= 100));
    return AlertDialog(
      title: const Text('Devenir agent de transport'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<String>(
              // Reconstruit quand la liste change, pour ne jamais garder un
              // métier qui n'est plus proposé.
              key: ValueKey(kinds.keys.join(',')),
              initialValue: kinds.containsKey(_kind) ? _kind : null,
              decoration: InputDecoration(
                labelText: 'Votre activité',
                helperText: loading ? 'Chargement des services ouverts…' : null,
              ),
              items: [
                for (final e in kinds.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
              ],
              onChanged: (v) => setState(() {
                _kind = v;
                _vehicle = null;
              }),
            ),
            TextField(
              controller: _name,
              decoration: InputDecoration(
                labelText: kind == 'BUS' || kind == 'RENTAL' || kind == 'MECHANIC'
                    ? 'Nom de la compagnie ou du garage'
                    : 'Votre nom',
              ),
              onChanged: (_) => setState(() {}),
            ),
            TextField(
              controller: _zone,
              decoration: const InputDecoration(labelText: 'Zone (ville, quartiers)'),
              onChanged: (_) => setState(() {}),
            ),
            TextField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: 'Téléphone'),
              onChanged: (_) => setState(() {}),
            ),
            if (vehicles.isNotEmpty)
              DropdownButtonFormField<String>(
                key: ValueKey(kind),
                initialValue: _vehicle,
                decoration: const InputDecoration(labelText: 'Véhicule'),
                items: [
                  for (final e in vehicles.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
                ],
                onChanged: (v) => setState(() => _vehicle = v),
              ),
            if (kind == 'BUS')
              TextField(
                controller: _seats,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Nombre de places du car'),
                onChanged: (_) => setState(() {}),
              ),
            const SizedBox(height: 8),
            const Text(
              'Ensuite : la pièce d’identité et, si vous avez un véhicule à moteur, sa plaque et sa photo. '
              'L’équipe vérifie avant d’ouvrir votre espace.',
              style: TextStyle(fontSize: 12),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
        FilledButton(
          onPressed: ready
              ? () => Navigator.pop(
                    context,
                    TransportAgentSignup(
                      kind: kind,
                      displayName: _name.text.trim(),
                      zone: _zone.text.trim(),
                      phone: _phone.text.trim(),
                      vehicleType: _vehicle,
                      seatCount: kind == 'BUS' ? seats : null,
                    ),
                  )
              : null,
          child: const Text('Envoyer'),
        ),
      ],
    );
  }
}
