import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/providers/repository_providers.dart';

/// Code de remise à 4 chiffres d'un colis, d'une course au marché ou d'une
/// course d'entreprise : le client (ou le destinataire) le donne au livreur à
/// l'arrivée. Sans ce code, la course ne peut pas être terminée.
bool isHandoverCode(String? value) => RegExp(r'^\d{4}$').hasMatch((value ?? '').trim());

const handoverCodeFormatError = 'Le code doit avoir 4 chiffres.';

/// Demande au livreur le code donné par le client. null si annulé.
Future<String?> askHandoverCode(BuildContext context, {String from = 'du client'}) async {
  final controller = TextEditingController();
  final code = await showDialog<String>(
    context: context,
    builder: (d) => AlertDialog(
      title: const Text('Code de remise'),
      content: TextField(
        controller: controller,
        autofocus: true,
        keyboardType: TextInputType.number,
        maxLength: 4,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: InputDecoration(
          labelText: 'Code à 4 chiffres $from',
          border: const OutlineInputBorder(),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d), child: const Text('Annuler')),
        FilledButton(onPressed: () => Navigator.pop(d, controller.text.trim()), child: const Text('Valider')),
      ],
    ),
  );
  controller.dispose();
  return code;
}

/// Affiche au client le code de remise d'une course en route (rien sinon).
/// [type] : 'PARCEL', 'MARKET_ERRAND' ou 'COMPANY_ORDER'.
class HandoverCodeTile extends ConsumerStatefulWidget {
  const HandoverCodeTile({super.key, required this.type, required this.id, required this.hint});

  final String type;
  final String id;

  /// Explication sous le code (à qui le donner).
  final String hint;

  @override
  ConsumerState<HandoverCodeTile> createState() => _HandoverCodeTileState();
}

class _HandoverCodeTileState extends ConsumerState<HandoverCodeTile> {
  late Future<String?> _code = _load();

  @override
  void didUpdateWidget(covariant HandoverCodeTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id || oldWidget.type != widget.type) _code = _load();
  }

  Future<String?> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return null;
    try {
      final r = await client.rpc('my_handover_code', params: {'p_type': widget.type, 'p_id': widget.id});
      final code = r?.toString();
      return isHandoverCode(code) ? code : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<String?>(
      future: _code,
      builder: (context, snapshot) {
        final code = snapshot.data;
        if (code == null) return const SizedBox.shrink();
        return Container(
          width: double.infinity,
          margin: const EdgeInsets.symmetric(vertical: 6),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            border: Border.all(color: Theme.of(context).colorScheme.primary),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Code de remise : $code',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, letterSpacing: 2),
              ),
              Text(widget.hint, style: const TextStyle(fontSize: 12)),
            ],
          ),
        );
      },
    );
  }
}
