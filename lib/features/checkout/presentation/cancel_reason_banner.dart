import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/theme/app_colors.dart';

/// Pourquoi une commande a été annulée, en mots simples.
String cancelReasonText(String? reason) {
  switch (reason) {
    case 'EXPIRED':
      return 'Commande annulée automatiquement : elle n’a pas été payée dans les 24 heures. '
          'Les articles ont été remis en vente. Vous pouvez recommander.';
    case 'CUSTOMER':
      return 'Vous avez annulé cette commande avant le paiement.';
    default:
      return 'Cette commande a été annulée.';
  }
}

/// Bandeau affiché sur le détail d'une commande annulée.
class CancelReasonBanner extends ConsumerWidget {
  const CancelReasonBanner({super.key, required this.orderId});

  final String orderId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final client = ref.read(supabaseProvider);
    if (client == null) return const SizedBox.shrink();
    return FutureBuilder<dynamic>(
      future: client.rpc('my_order_cancel_reason', params: {'p_order_id': orderId}),
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const SizedBox.shrink();
        }
        final reason = snap.hasError ? null : snap.data?.toString();
        return Card(
          child: ListTile(
            leading: const Icon(Icons.cancel_outlined, color: AppColors.red),
            title: const Text('Commande annulée'),
            subtitle: Text(cancelReasonText(reason)),
          ),
        );
      },
    );
  }
}
