import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../../core/widgets/app_back_button.dart';
import '../data/product_qr.dart';

/// Le client scanne le code QR d'un fournisseur et arrive sur la fiche de
/// l'article. Seuls les codes d'articles de l'App sont ouverts.
class ProductScanPage extends StatefulWidget {
  const ProductScanPage({super.key});

  @override
  State<ProductScanPage> createState() => _ProductScanPageState();
}

class _ProductScanPageState extends State<ProductScanPage> {
  final MobileScannerController _scanner =
      MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  String? _message;
  String? _last;
  bool _opening = false;

  @override
  void dispose() {
    unawaited(_scanner.dispose());
    super.dispose();
  }

  void _handle(String raw, {required bool typed}) {
    if (_opening) return;
    if (!typed && raw == _last) return;
    _last = raw;
    final id = productIdFromScan(raw);
    if (id == null) {
      setState(() => _message = 'Ce code n’est pas celui d’un article de l’App.');
      return;
    }
    _opening = true;
    // Remplace le scanner : le retour depuis la fiche ramène à l'écran d'avant.
    context.pushReplacement('/product/$id');
  }

  Future<void> _type() async {
    final c = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Coller le lien de l’article'),
        content: TextField(
          controller: c,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Lien de l’article'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(d, c.text), child: const Text('Ouvrir')),
        ],
      ),
    );
    c.dispose();
    if (value != null && mounted) _handle(value, typed: true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: const AppBackButton(),
        title: const Text('Scanner un article'),
        actions: [
          IconButton(
            onPressed: _type,
            icon: const Icon(Icons.keyboard),
            tooltip: 'Coller le lien',
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: MobileScanner(
              controller: _scanner,
              onDetect: (capture) {
                for (final code in capture.barcodes) {
                  final raw = code.rawValue;
                  if (raw != null && raw.isNotEmpty) {
                    _handle(raw, typed: false);
                    break;
                  }
                }
              },
              errorBuilder: (context, error) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'La caméra ne s’ouvre pas. Vous pouvez aussi scanner le code avec l’appareil photo du téléphone.',
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 8),
                      FilledButton(onPressed: _type, child: const Text('Coller le lien de l’article')),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Container(
            key: const ValueKey('product-scan-message'),
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            color: _message == null ? Colors.white : const Color(0xFFFDECEC),
            child: Text(
              _message ?? 'Visez le code QR affiché par le vendeur.',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }
}
