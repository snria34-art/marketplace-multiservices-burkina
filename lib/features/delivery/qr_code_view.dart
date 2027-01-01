import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';

/// Dessine un code QR (noir sur blanc, marge blanche autour pour la lecture).
class QrCodeView extends StatelessWidget {
  const QrCodeView({
    super.key,
    required this.data,
    this.size = 220,
    this.semanticLabel = 'Code QR de livraison',
    this.paintKey = const ValueKey('delivery-qr-code'),
  });

  final String data;
  final double size;
  final String semanticLabel;
  final Key paintKey;

  @override
  Widget build(BuildContext context) {
    final image = _imageFor(data);
    return Semantics(
      label: semanticLabel,
      image: true,
      child: Container(
        width: size,
        height: size,
        color: Colors.white,
        padding: EdgeInsets.all(size * 0.06),
        child: CustomPaint(
          key: paintKey,
          painter: _QrPainter(image),
        ),
      ),
    );
  }
}

// Le compte à rebours redessine l'écran chaque seconde : on garde le dernier code
// calculé pour ne pas refaire le calcul du code QR à chaque fois.
String? _cachedData;
QrImage? _cachedImage;

QrImage _imageFor(String data) {
  if (_cachedData == data && _cachedImage != null) return _cachedImage!;
  final image = QrImage(
    QrCode.fromData(data: data, errorCorrectLevel: QrErrorCorrectLevel.M),
  );
  _cachedData = data;
  _cachedImage = image;
  return image;
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.image);

  final QrImage image;

  @override
  void paint(Canvas canvas, Size size) {
    final count = image.moduleCount;
    final cell = size.shortestSide / count;
    final paint = Paint()
      ..color = Colors.black
      ..isAntiAlias = false;
    for (var row = 0; row < count; row++) {
      for (var col = 0; col < count; col++) {
        if (image.isDark(row, col)) {
          // Un léger recouvrement évite les fines lignes blanches entre les cases.
          canvas.drawRect(
            Rect.fromLTWH(col * cell, row * cell, cell + 0.5, cell + 0.5),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _QrPainter oldDelegate) =>
      oldDelegate.image != image;
}
