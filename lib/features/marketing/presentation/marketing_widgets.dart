import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/providers/repository_providers.dart';
import '../../catalog/presentation/widgets/product_grid.dart';
import '../data/whatsapp_links.dart';
import '../../../core/theme/app_colors.dart';

/// Ouvre un lien dans l'application externe (WhatsApp, Facebook…).
Future<void> openExternalLink(BuildContext context, Uri uri) async {
  final messenger = ScaffoldMessenger.of(context);
  var opened = false;
  try {
    opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {}
  if (!opened) {
    messenger.showSnackBar(
      const SnackBar(content: Text('Impossible d’ouvrir le lien. WhatsApp est-il installé ?')),
    );
  }
}

Color _hex(String? value, Color fallback) {
  final v = (value ?? '').replaceAll('#', '');
  final n = int.tryParse(v, radix: 16);
  return v.length == 6 && n != null ? Color(0xFF000000 | n) : fallback;
}

// ---------------------------------------------------------------------------
// Bannières d'accueil (publicité de la plateforme, gérée par l'admin)
// ---------------------------------------------------------------------------
class HomeBannerCarousel extends ConsumerStatefulWidget {
  const HomeBannerCarousel({super.key});

  @override
  ConsumerState<HomeBannerCarousel> createState() => _HomeBannerCarouselState();
}

class _HomeBannerCarouselState extends ConsumerState<HomeBannerCarousel> {
  List<Map<String, dynamic>> _banners = const [];
  final _controller = PageController();
  Timer? _timer;
  int _index = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    try {
      final r = await client.rpc('home_banners');
      if (!mounted) return;
      setState(() {
        _banners = [for (final b in (r is List ? r : const [])) if (b is Map) Map<String, dynamic>.from(b)];
      });
      if (_banners.length > 1) {
        _timer = Timer.periodic(const Duration(seconds: 5), (_) {
          if (!_controller.hasClients) return;
          final next = (_index + 1) % _banners.length;
          _controller.animateToPage(next,
              duration: const Duration(milliseconds: 400), curve: Curves.easeOut);
        });
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    if (_banners.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 2),
      child: AspectRatio(
        aspectRatio: 3.2,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Stack(
            children: [
              PageView.builder(
                controller: _controller,
                itemCount: _banners.length,
                onPageChanged: (i) => setState(() => _index = i),
                itemBuilder: (_, i) {
                  final b = _banners[i];
                  final color = _hex(b['color']?.toString(), AppColors.red);
                  final image = b['image_url']?.toString();
                  final route = b['link_route']?.toString();
                  return InkWell(
                    onTap: route == null || route.isEmpty ? null : () => context.push(route),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ColoredBox(color: color),
                        if (image != null && image.isNotEmpty)
                          Image.network(image, fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => const SizedBox.shrink()),
                        if (image == null || image.isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 18),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('${b['title']}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
                                if ((b['subtitle'] ?? '').toString().isNotEmpty)
                                  Text('${b['subtitle']}',
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(color: Colors.white, fontSize: 14)),
                              ],
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
              if (_banners.length > 1)
                Positioned(
                  bottom: 6,
                  left: 0,
                  right: 0,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (var i = 0; i < _banners.length; i++)
                        Container(
                          width: i == _index ? 14 : 6,
                          height: 6,
                          margin: const EdgeInsets.symmetric(horizontal: 2),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: i == _index ? 1 : 0.5),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Produits sponsorisés (publicité des vendeurs)
// ---------------------------------------------------------------------------
class SponsoredStrip extends ConsumerStatefulWidget {
  const SponsoredStrip({super.key});

  @override
  ConsumerState<SponsoredStrip> createState() => _SponsoredStripState();
}

class _SponsoredStripState extends ConsumerState<SponsoredStrip> {
  List<Map<String, dynamic>> _items = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final catalog = ref.read(catalogRepositoryProvider);
    if (catalog == null) return;
    try {
      final items = await catalog.sponsored(limit: 8);
      if (!mounted) return;
      setState(() => _items = items);
      unawaited(catalog.recordAdEvents(
          [for (final p in items) '${p['id']}'], 'impression'));
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty) return const SizedBox.shrink();
    final catalog = ref.read(catalogRepositoryProvider);
    return Container(
      color: Colors.white,
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: Row(
              children: [
                Icon(Icons.campaign, color: AppColors.red, size: 20),
                SizedBox(width: 4),
                Text('Sponsorisé', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              ],
            ),
          ),
          SizedBox(
            height: 250,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              itemCount: _items.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, i) {
                final p = _items[i];
                final path = firstProductImagePath(p);
                return SizedBox(
                  width: 140,
                  child: ProductTile(
                    product: p,
                    imageUrl: path == null || catalog == null
                        ? Future.value(null)
                        : catalog.productImageUrl(path),
                    onOpen: () {
                      unawaited(catalog?.recordAdEvents(['${p['id']}'], 'click'));
                      context.push('/product/${p['id']}');
                    },
                    onAdd: () => addProductToCart(context, ref, p),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Communauté : chaîne, groupe et support WhatsApp de la plateforme
// ---------------------------------------------------------------------------
class CommunityCard extends ConsumerStatefulWidget {
  const CommunityCard({super.key});

  @override
  ConsumerState<CommunityCard> createState() => _CommunityCardState();
}

class _CommunityCardState extends ConsumerState<CommunityCard> {
  Map<String, String> _links = const {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    try {
      final r = await client.rpc('community_links');
      if (!mounted || r is! Map) return;
      setState(() => _links = {
            for (final e in r.entries)
              if (e.value is String && (e.value as String).isNotEmpty) '${e.key}': e.value as String,
          });
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    if (_links.isEmpty) return const SizedBox.shrink();
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Rejoignez notre communauté',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            const Text('Bons plans et publicités de la plateforme.',
                style: TextStyle(color: Colors.black54)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final entry in communityLinkLabels.entries)
                  if (_links[entry.key] != null)
                    ActionChip(
                      avatar: Icon(
                        entry.key.startsWith('whatsapp') ? Icons.chat : Icons.public,
                        size: 18,
                        color: entry.key.startsWith('whatsapp') ? const Color(0xFF25D366) : null,
                      ),
                      label: Text(entry.value),
                      onPressed: () => openExternalLink(context, Uri.parse(_links[entry.key]!)),
                    ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
