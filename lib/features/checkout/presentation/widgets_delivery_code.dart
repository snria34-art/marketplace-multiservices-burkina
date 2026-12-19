import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/theme/app_colors.dart';

/// Code de livraison du client : à donner au livreur uniquement à la remise du colis.
class DeliveryCodeCard extends ConsumerWidget {
  const DeliveryCodeCard({super.key, required this.orderId});

  final String orderId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final client = ref.watch(supabaseProvider);
    if (client == null) return const SizedBox.shrink();
    return FutureBuilder<dynamic>(
      future: client
          .rpc('my_order_delivery_code', params: {'p_order_id': orderId})
          .catchError((_) => null),
      builder: (context, snapshot) {
        final code = snapshot.data?.toString();
        if (code == null || code.isEmpty || code == 'null') {
          return const SizedBox.shrink();
        }
        return Card(
          color: AppColors.greenSoft,
          child: ListTile(
            leading: const Icon(Icons.lock_outline, color: AppColors.green),
            title: const Text('Code de livraison'),
            subtitle: const Text(
              'Donnez-le au livreur seulement quand vous recevez le colis.',
            ),
            trailing: Text(
              code,
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                letterSpacing: 3,
              ),
            ),
          ),
        );
      },
    );
  }
}
