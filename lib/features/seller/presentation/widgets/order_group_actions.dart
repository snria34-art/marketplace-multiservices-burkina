import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/providers/repository_providers.dart';
import '../../../../core/security/personal_code.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/format/error_text.dart';

/// Boutons d'avancement d'une sous-commande (propriétaire ou agent).
/// Le serveur décide qui a le droit : un agent sans droit reçoit un refus clair.
class OrderGroupActions extends ConsumerStatefulWidget {
  const OrderGroupActions({
    super.key,
    required this.orderGroupId,
    required this.status,
    required this.onChanged,
    this.groupBuyStatus,
  });

  final String orderGroupId;
  final String status;
  final String? groupBuyStatus;
  final VoidCallback onChanged;

  @override
  ConsumerState<OrderGroupActions> createState() => _OrderGroupActionsState();
}

class _OrderGroupActionsState extends ConsumerState<OrderGroupActions> {
  bool _busy = false;

  static const _errors = {
    'not_authorized': 'Votre rôle ne permet pas cette action.',
    'invalid_group_transition': 'La commande a déjà changé d’étape. Actualisez.',
    'refusal_reason_required': 'Indiquez le motif du refus.',
    'personal_code_required': 'Confirmez avec votre code personnel.',
    'group_buy_not_complete':
        'Achat groupé pas encore complet : ne pas préparer.',
    'group_cancellation_after_dispatch_not_allowed':
        'Le colis est déjà parti : refus impossible.',
    'agent_day_not_open': 'Ouvrez votre journée avec votre code.',
  };

  String _message(Object error) {
    final text = error.toString();
    for (final e in _errors.entries) {
      if (text.contains(e.key)) return e.value;
    }
    return friendlyError(error);
  }

  Future<void> _move(String next, {String? note}) async {
    final client = ref.read(supabaseProvider);
    if (client == null || _busy) return;
    setState(() => _busy = true);
    try {
      await client.rpc('transition_order_group_status', params: {
        'p_order_group_id': widget.orderGroupId,
        'p_next_status': next,
        'p_note': note,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_done[next] ?? 'Commande mise à jour.')),
      );
      widget.onChanged();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(_message(error))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static const _done = {
    'CONFIRMED': 'Commande acceptée.',
    'PREPARING': 'Préparation commencée.',
    'READY_FOR_PICKUP': 'Commande prête : le code de retrait est disponible.',
    'CANCELLED': 'Commande refusée : le client sera remboursé.',
  };

  Future<void> _refuse() async {
    final reason = await showDialog<String>(
      context: context,
      builder: (_) => const _RefusalDialog(),
    );
    if (!mounted || reason == null) return;
    final ok = await confirmWithPersonalCode(
      context,
      ref,
      reason: 'Refuser cette commande',
    );
    if (!mounted || !ok) return;
    await _move('CANCELLED', note: reason);
  }

  @override
  Widget build(BuildContext context) {
    final waitingGroup = widget.groupBuyStatus != null &&
        widget.groupBuyStatus != 'SUCCESS';
    final buttons = <Widget>[];
    switch (widget.status) {
      case 'PAID':
        // Achat groupé pas encore complet : la base refuse l'acceptation.
        if (!waitingGroup) {
          buttons.add(_primary('Accepter', () => _move('CONFIRMED')));
        }
        buttons.add(_refuseButton());
      case 'CONFIRMED':
        if (!waitingGroup) {
          buttons.add(_primary('Préparer', () => _move('PREPARING')));
        }
        buttons.add(_refuseButton());
      case 'PREPARING':
        buttons.add(_primary('Prête', () => _move('READY_FOR_PICKUP')));
        buttons.add(_refuseButton());
    }
    if (buttons.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      child: _busy
          ? const LinearProgressIndicator(color: AppColors.red)
          : Wrap(spacing: 8, runSpacing: 8, children: buttons),
    );
  }

  Widget _primary(String label, VoidCallback onTap) => FilledButton(
        style: FilledButton.styleFrom(backgroundColor: AppColors.red),
        onPressed: onTap,
        child: Text(label),
      );

  Widget _refuseButton() => OutlinedButton(
        onPressed: _refuse,
        child: const Text('Refuser'),
      );
}

class _RefusalDialog extends StatefulWidget {
  const _RefusalDialog();

  @override
  State<_RefusalDialog> createState() => _RefusalDialogState();
}

class _RefusalDialogState extends State<_RefusalDialog> {
  final _controller = TextEditingController();
  String? _choice;
  static const _reasons = [
    'Rupture de stock',
    'Produit endommagé',
    'Prix ou fiche erronés',
    'Boutique fermée temporairement',
  ];

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = _choice ?? _controller.text.trim();
    return AlertDialog(
      title: const Text('Refuser la commande'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Le client sera remboursé et verra ce motif.',
              style: TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 8),
            RadioGroup<String>(
              groupValue: _choice,
              onChanged: (v) => setState(() => _choice = v),
              child: Column(
                children: [
                  for (final r in _reasons)
                    RadioListTile<String>(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: r,
                      title: Text(r),
                    ),
                ],
              ),
            ),
            TextField(
              controller: _controller,
              maxLength: 200,
              decoration: const InputDecoration(labelText: 'Autre motif'),
              onChanged: (_) => setState(() => _choice = null),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: text.length < 5 ? null : () => Navigator.pop(context, text),
          child: const Text('Refuser'),
        ),
      ],
    );
  }
}
