import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/widgets/secure_screen.dart';
import '../models/delivery_qr.dart';

/// QR de livraison du client : à présenter au livreur ou au point relais
/// seulement à la remise du colis. Le code n’est jamais affiché en chiffres.
/// Les captures d’écran sont bloquées pendant que le QR est affiché (Android).
class DeliveryQrCard extends ConsumerWidget {
  const DeliveryQrCard({super.key, required this.orderId});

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
        return SecureScreen(
          child: Card(
            color: const Color(0xFFEAF7EE),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  const ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.qr_code_scanner_outlined, color: Color(0xFF1FA83C)),
                    title: Text('QR de livraison'),
                    subtitle: Text(
                      'Présentez-le au livreur ou au point relais seulement quand vous recevez le colis.',
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    color: const Color(0xFFFFFFFF),
                    padding: const EdgeInsets.all(12),
                    child: QrImageView(
                      data: deliveryQrPayload(code),
                      size: 220,
                      backgroundColor: const Color(0xFFFFFFFF),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
