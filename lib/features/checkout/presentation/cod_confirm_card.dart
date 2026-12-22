import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/theme/app_colors.dart';

String codConfirmErrorLabel(Object e) {
  final s = e.toString();
  if (s.contains('order_not_owned')) return 'Cette commande n’est pas la vôtre.';
  if (s.contains('not_cod_order')) return 'Cette commande n’est pas en paiement à la livraison.';
  return 'Impossible de confirmer pour le moment. Réessayez.';
}

/// Demande au client de confirmer sa commande payée à la livraison.
/// Tant qu'il ne l'a pas fait, aucun livreur ne peut la prendre en charge
/// (les clients qui ont déjà reçu une commande sont dispensés).
class CodConfirmCard extends ConsumerStatefulWidget {
  const CodConfirmCard({super.key, required this.orderId, this.onConfirmed});

  final String orderId;
  final VoidCallback? onConfirmed;

  @override
  ConsumerState<CodConfirmCard> createState() => _CodConfirmCardState();
}

class _CodConfirmCardState extends ConsumerState<CodConfirmCard> {
  bool _needed = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    try {
      final r = await client.rpc('cod_confirmation_status', params: {'p_order_id': widget.orderId});
      if (mounted && r is Map) setState(() => _needed = r['needed'] == true);
    } catch (_) {
      // En cas d'erreur on n'affiche simplement pas la carte.
    }
  }

  Future<void> _confirm() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    setState(() => _busy = true);
    try {
      await client.rpc('confirm_cod_order', params: {'p_order_id': widget.orderId});
      if (!mounted) return;
      setState(() {
        _needed = false;
        _busy = false;
      });
      widget.onConfirmed?.call();
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(codConfirmErrorLabel(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_needed) return const SizedBox.shrink();
    return Card(
      color: AppColors.yellowSoft,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Confirmez votre commande',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 4),
            const Text(
              'Vous paierez à la livraison. Confirmez que vous êtes bien là pour la recevoir : '
              'un livreur sera alors désigné.',
            ),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: _busy ? null : _confirm,
              child: Text(_busy ? 'Confirmation…' : 'Je confirme ma commande'),
            ),
          ],
        ),
      ),
    );
  }
}
