import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/web/web_image.dart' as web_image;
import '../../../core/widgets/app_back_button.dart';
import '../data/product_qr.dart';
import 'product_qr_card.dart';

/// Affiche d'un article à imprimer ou télécharger (sur le site) : code QR,
/// nom, prix et boutique. Ouverte depuis l'espace vendeur.
class ProductQrPosterPage extends ConsumerStatefulWidget {
  const ProductQrPosterPage({super.key, required this.productId});

  final String productId;

  @override
  ConsumerState<ProductQrPosterPage> createState() =>
      _ProductQrPosterPageState();
}

class _ProductQrPosterPageState extends ConsumerState<ProductQrPosterPage> {
  final _boundary = GlobalKey();
  late final Future<Map<String, dynamic>?> _future = _load();

  /// Image de l'affiche, préparée à l'avance : l'impression doit s'ouvrir
  /// pendant l'appui, sinon le navigateur bloque le nouvel onglet.
  String? _png;

  Future<Map<String, dynamic>?> _load() async {
    final repo = ref.read(catalogRepositoryProvider);
    if (repo == null) return null;
    try {
      return await repo.product(widget.productId);
    } catch (_) {
      // Sans réseau ou article retiré : l'affiche garde le code QR seul.
      return null;
    }
  }

  void _prepareImage() {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || _png != null) return;
      final boundary = _boundary.currentContext?.findRenderObject();
      if (boundary is! RenderRepaintBoundary) return;
      try {
        final image = await boundary.toImage(pixelRatio: 3);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        if (bytes == null || !mounted) return;
        setState(() {
          _png = 'data:image/png;base64,${base64Encode(bytes.buffer.asUint8List())}';
        });
      } catch (_) {
        // L'image n'a pas pu être préparée : les boutons restent grisés.
      }
    });
  }

  void _notice(String text) {
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4F4F4),
      appBar: AppBar(
        leading: const AppBackButton(),
        title: const Text('Affiche de l’article'),
        centerTitle: true,
      ),
      body: FutureBuilder<Map<String, dynamic>?>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final product = snapshot.data;
          final shop = product?['shops'] is Map
              ? Map<String, dynamic>.from(product!['shops'] as Map)
              : const <String, dynamic>{};
          final name = product?['name']?.toString();
          _prepareImage();
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (product == null)
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: Text(
                    'Cet article n’est pas en vente pour le moment : l’affiche montre le code seul.',
                    textAlign: TextAlign.center,
                  ),
                ),
              Center(
                child: RepaintBoundary(
                  key: _boundary,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 380),
                    child: ProductQrCard(
                      productId: widget.productId,
                      name: name,
                      price: product?['price'],
                      shopName: shop['name']?.toString(),
                      qrSize: 300,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              if (kIsWeb) ...[
                Center(
                  child: Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      FilledButton.icon(
                        key: const ValueKey('poster-print'),
                        onPressed: _png == null
                            ? null
                            : () {
                                if (!web_image.printImageDataUrl(
                                  _png!,
                                  name ?? 'Code QR de l’article',
                                )) {
                                  _notice('Autorisez les fenêtres pour imprimer.');
                                }
                              },
                        icon: const Icon(Icons.print_outlined),
                        label: const Text('Imprimer'),
                      ),
                      OutlinedButton.icon(
                        key: const ValueKey('poster-download'),
                        onPressed: _png == null
                            ? null
                            : () => web_image.downloadDataUrl(
                                  _png!,
                                  productQrFileName(name ?? ''),
                                ),
                        icon: const Icon(Icons.download_outlined),
                        label: const Text('Télécharger l’image'),
                      ),
                    ],
                  ),
                ),
              ] else
                const Text(
                  'Pour imprimer, ouvrez cette affiche sur le site depuis votre espace vendeur.',
                  textAlign: TextAlign.center,
                ),
            ],
          );
        },
      ),
    );
  }
}
