import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../models/delivery_qr.dart';

/// Scanner plein écran du QR de livraison. Renvoie le code à 6 chiffres lu,
/// ou rien si l’on quitte l’écran sans scanner.
class DeliveryQrScannerPage extends StatefulWidget {
  const DeliveryQrScannerPage({super.key, this.title = 'Scanner le QR de livraison'});

  final String title;

  @override
  State<DeliveryQrScannerPage> createState() => _DeliveryQrScannerPageState();
}

class _DeliveryQrScannerPageState extends State<DeliveryQrScannerPage> {
  final MobileScannerController _controller = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    detectionSpeed: DetectionSpeed.noDuplicates,
  );
  bool _handled = false;
  bool _wrongCode = false;

  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    for (final barcode in capture.barcodes) {
      final code = parseDeliveryQr(barcode.rawValue);
      if (code != null) {
        _handled = true;
        Navigator.of(context).pop<String>(code);
        return;
      }
    }
    if (!_wrongCode) setState(() => _wrongCode = true);
  }

  @override
  void dispose() {
    unawaited(_controller.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: Column(
        children: [
          Expanded(
            child: MobileScanner(
              controller: _controller,
              onDetect: _onDetect,
              errorBuilder: (context, error) => const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'Caméra indisponible. Autorisez la caméra dans les réglages de votre téléphone ou de votre navigateur, puis réessayez.',
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              _wrongCode
                  ? 'Ce QR code n’est pas un QR de livraison.'
                  : 'Placez le QR code du client dans le cadre.',
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }
}
