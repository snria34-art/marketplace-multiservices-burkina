import 'package:material_ui/material_ui.dart';

import '../../../core/format/fcfa_text.dart';
import '../../delivery/qr_code_view.dart';
import '../data/product_qr.dart';

/// Carte « code QR d'un article » : code, nom, prix, boutique et consigne.
/// Sert dans l'espace vendeur et sur l'affiche à imprimer.
class ProductQrCard extends StatelessWidget {
  const ProductQrCard({
    super.key,
    required this.productId,
    this.name,
    this.price,
    this.shopName,
    this.qrSize = 240,
  });

  final String productId;
  final String? name;
  final Object? price;
  final String? shopName;
  final double qrSize;

  @override
  Widget build(BuildContext context) {
    final title = (name ?? '').trim();
    final shop = (shopName ?? '').trim();
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (shop.isNotEmpty)
            Text(
              shop,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 15,
                color: Color(0xFF555555),
                fontWeight: FontWeight.w600,
              ),
            ),
          if (title.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              title,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 20,
                color: Color(0xFF1A1A1A),
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
          if (price != null) ...[
            const SizedBox(height: 4),
            Text(
              fcfaText(price),
              style: const TextStyle(
                fontSize: 20,
                color: Color(0xFFCE1126),
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
          const SizedBox(height: 12),
          QrCodeView(
            data: productQrLink(productId),
            size: qrSize,
            semanticLabel: 'Code QR de l’article',
            paintKey: const ValueKey('product-qr-code'),
          ),
          const SizedBox(height: 12),
          const Text(
            'Scannez avec l’appareil photo pour voir l’article',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 15, color: Color(0xFF1A1A1A)),
          ),
          const SizedBox(height: 2),
          const Text(
            'Marketplace Multiservices Burkina',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: Color(0xFF666666)),
          ),
        ],
      ),
    );
  }
}
