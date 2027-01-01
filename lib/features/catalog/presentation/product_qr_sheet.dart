import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../marketing/data/whatsapp_links.dart';
import '../data/product_qr.dart';
import 'product_qr_card.dart';

/// Espace vendeur : le code QR d'un article, à montrer au client, partager,
/// imprimer ou télécharger. Le client le scanne et arrive sur la fiche.
Future<void> showProductQrSheet(
  BuildContext context, {
  required String productId,
  String? name,
  Object? price,
  String? shopName,
  String? status,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: Colors.white,
    builder: (sheetContext) => _ProductQrSheet(
      productId: productId,
      name: name,
      price: price,
      shopName: shopName,
      status: status,
    ),
  );
}

class _ProductQrSheet extends StatelessWidget {
  const _ProductQrSheet({
    required this.productId,
    this.name,
    this.price,
    this.shopName,
    this.status,
  });

  final String productId;
  final String? name;
  final Object? price;
  final String? shopName;
  final String? status;

  Future<void> _copy(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: productQrLink(productId)));
    if (!context.mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(content: Text('Lien de l’article copié.')),
    );
  }

  Future<void> _whatsapp(BuildContext context) async {
    final label = (name ?? '').trim().isEmpty ? 'Mon article' : name!.trim();
    final ok = await launchUrl(
      whatsappShareUri('$label sur Marketplace Burkina 👉 ${productQrLink(productId)}'),
      mode: LaunchMode.externalApplication,
    );
    if (!ok && context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('WhatsApp ne s’ouvre pas sur cet appareil.')),
      );
    }
  }

  Future<void> _poster(BuildContext context) async {
    if (kIsWeb) {
      Navigator.of(context).pop();
      await context.push('/affiche/$productId');
      return;
    }
    // Dans l'App : l'affiche s'ouvre sur le site, où le navigateur sait
    // l'imprimer et l'enregistrer.
    final ok = await launchUrl(
      Uri.parse(productQrPosterLink(productId)),
      mode: LaunchMode.externalApplication,
    );
    if (!ok && context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Le navigateur ne s’ouvre pas.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final notOnSale = status != null && status != 'ACTIVE';
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Code QR de l’article',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            const Text(
              'Collez-le sur l’article ou en boutique. Le client le scanne et arrive sur la fiche.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Color(0xFF555555)),
            ),
            if (notOnSale) ...[
              const SizedBox(height: 8),
              Container(
                key: const ValueKey('product-qr-not-on-sale'),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF6CC),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Text(
                  'Cet article n’est pas en vente : le client verra la fiche une fois l’article en vente.',
                  style: TextStyle(color: Color(0xFF1A1A1A)),
                ),
              ),
            ],
            const SizedBox(height: 8),
            Center(
              child: ProductQrCard(
                productId: productId,
                name: name,
                price: price,
                shopName: shopName,
                qrSize: 220,
              ),
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              key: const ValueKey('product-qr-poster'),
              onPressed: () => _poster(context),
              icon: const Icon(Icons.print_outlined),
              label: const Text('Imprimer ou télécharger'),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _copy(context),
                    icon: const Icon(Icons.link),
                    label: const Text('Copier le lien'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _whatsapp(context),
                    icon: const Icon(Icons.share_outlined),
                    label: const Text('WhatsApp'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
