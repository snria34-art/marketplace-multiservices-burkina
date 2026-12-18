import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/repository_providers.dart';

/// URL affichable d’un logo : une URL complète est utilisée telle quelle ; un chemin
/// du bucket « shop-media » devient une URL signée valable une heure.
final shopLogoUrlProvider =
    FutureProvider.family<String?, String>((ref, raw) async {
  final value = raw.trim();
  if (value.isEmpty) return null;
  if (value.startsWith('http')) return value;
  final client = ref.watch(supabaseProvider);
  if (client == null) return null;
  return client.storage.from('shop-media').createSignedUrl(value, 3600);
});

/// Logo de boutique. Le repli s’affiche tant que l’image n’est pas disponible.
class ShopLogoImage extends ConsumerWidget {
  const ShopLogoImage({
    super.key,
    required this.raw,
    required this.fallback,
    this.width,
    this.height,
  });

  final String raw;
  final Widget fallback;
  final double? width;
  final double? height;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (raw.trim().isEmpty) return fallback;
    return ref.watch(shopLogoUrlProvider(raw)).when(
          data: (url) => url == null
              ? fallback
              : Image.network(
                  url,
                  width: width,
                  height: height,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => fallback,
                ),
          loading: () => fallback,
          error: (_, _) => fallback,
        );
  }
}
