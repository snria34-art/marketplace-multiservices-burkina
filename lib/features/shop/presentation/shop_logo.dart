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

/// Bandeau de la photo de couverture d’une boutique, vu par les clients.
/// Rien ne s’affiche si la photo manque ou ne charge pas.
class ShopCoverBanner extends ConsumerWidget {
  const ShopCoverBanner({super.key, required this.raw, this.height = 140});

  final String raw;
  final double height;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (raw.trim().isEmpty) return const SizedBox.shrink();
    return ref.watch(shopLogoUrlProvider(raw)).when(
          data: (url) => url == null
              ? const SizedBox.shrink()
              : Image.network(
                  url,
                  width: double.infinity,
                  height: height,
                  fit: BoxFit.cover,
                  semanticLabel: 'Photo de couverture de la boutique',
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
          loading: () => SizedBox(height: height),
          error: (_, _) => const SizedBox.shrink(),
        );
  }
}
