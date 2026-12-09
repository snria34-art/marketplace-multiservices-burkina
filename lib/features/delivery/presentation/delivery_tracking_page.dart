import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/repository_providers.dart';
import '../../catalog/presentation/widgets/product_grid.dart';
import '../data/delivery_repository.dart';

final deliveryRepositoryProvider = Provider<DeliveryRepository?>((ref) {
  final client = ref.watch(supabaseProvider);
  return client == null ? null : DeliveryRepository(client);
});

class DeliveryTrackingPage extends ConsumerStatefulWidget {
  const DeliveryTrackingPage({
    super.key,
    required this.orderId,
  });

  final String orderId;

  @override
  ConsumerState<DeliveryTrackingPage> createState() =>
      _DeliveryTrackingPageState();
}

class _DeliveryTrackingPageState
    extends ConsumerState<DeliveryTrackingPage> {
  late Future<List<Map<String, dynamic>>> _future;
  RealtimeChannel? _channel;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _future = _load();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _subscribeRealtime();

      _timer = Timer.periodic(
        const Duration(seconds: 15),
        (_) {
          if (!mounted) return;
          setState(() => _future = _load());
        },
      );
    });
  }

  Future<void> _subscribeRealtime() async {
    final client = ref.read(supabaseProvider);
    final repo = ref.read(deliveryRepositoryProvider);
    if (client == null || repo == null) return;

    try {
      final channel = await repo.watchOrder(
        widget.orderId,
        () {
          if (!mounted) return;
          setState(() => _future = _load());
        },
      );

      if (!mounted) {
        await client.removeChannel(channel);
        return;
      }
      _channel = channel;
    } catch (_) {
      // The existing periodic refresh remains as a fallback if Realtime
      // subscription setup is temporarily unavailable.
    }
  }

  Future<List<Map<String, dynamic>>> _load() {
    final repo = ref.read(deliveryRepositoryProvider);
    if (repo == null) return Future.value(const []);
    return repo.packagesForOrder(widget.orderId);
  }

  @override
  void dispose() {
    _timer?.cancel();
    final channel = _channel;
    _channel = null;
    if (channel != null) {
      unawaited(_removeChannelSafely(channel));
    }
    super.dispose();
  }

  Future<void> _removeChannelSafely(RealtimeChannel channel) async {
    try {
      await ref.read(supabaseProvider)?.removeChannel(channel);
    } catch (_) {
      // Disposal is best-effort; no unhandled async error should escape.
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Suivi de livraison'),
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }

          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.location_off_outlined, size: 40),
                    const SizedBox(height: 8),
                    const Text('Le suivi de livraison est momentanément indisponible.'),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: () => setState(() => _future = _load()),
                      child: const Text('Réessayer'),
                    ),
                  ],
                ),
              ),
            );
          }

          final packages =
              snapshot.data ?? const <Map<String, dynamic>>[];

          if (packages.isEmpty) {
            return const Center(
              child: Text('Aucun colis de livraison trouvé.'),
            );
          }

          // Carte en tête : dernière position connue d'un livreur.
          LatLng? mapPoint;
          for (final package in packages) {
            final location = package['latest_location'];
            if (location is Map) {
              mapPoint = _parsePoint(location['location']);
              if (mapPoint != null) break;
            }
          }

          return CustomScrollView(
            slivers: [
              SliverList.list(
            children: [
              if (mapPoint != null) _TrackingMap(point: mapPoint),
              for (final package in packages) _PackageCard(package: package),
            ],
              ),
              const RecommendedProductsSliver(),
            ],
          );
        },
      ),
    );
  }

  LatLng? _parsePoint(dynamic raw) {
    if (raw is Map) {
      final lat = num.tryParse(
        (raw['latitude'] ?? raw['lat']).toString(),
      );
      final lng = num.tryParse(
        (raw['longitude'] ?? raw['lng'] ?? raw['lon']).toString(),
      );
      if (lat != null &&
          lng != null &&
          _valid(lat.toDouble(), lng.toDouble())) {
        return LatLng(lat.toDouble(), lng.toDouble());
      }
    }

    if (raw is List && raw.length >= 2) {
      final lng = num.tryParse(raw[0].toString());
      final lat = num.tryParse(raw[1].toString());
      if (lat != null &&
          lng != null &&
          _valid(lat.toDouble(), lng.toDouble())) {
        return LatLng(lat.toDouble(), lng.toDouble());
      }
    }

    if (raw is String) {
      final normalized = raw
          .replaceFirst(
            RegExp(r'^SRID=[^;]+;', caseSensitive: false),
            '',
          )
          .trim();

      final match = RegExp(
        r'^POINT\s*\(\s*([-+]?\d+(?:\.\d+)?)\s+([-+]?\d+(?:\.\d+)?)\s*\)$',
        caseSensitive: false,
      ).firstMatch(normalized);

      if (match != null) {
        final lng = double.tryParse(match.group(1)!);
        final lat = double.tryParse(match.group(2)!);
        if (lat != null && lng != null && _valid(lat, lng)) {
          return LatLng(lat, lng);
        }
      }
    }

    return null;
  }

  bool _valid(double lat, double lng) =>
      lat.isFinite &&
      lng.isFinite &&
      lat >= -90 &&
      lat <= 90 &&
      lng >= -180 &&
      lng <= 180;
}

class _MapBadge extends StatelessWidget {
  const _MapBadge();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(8),
            boxShadow: const [BoxShadow(blurRadius: 4, color: Colors.black26)],
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.delivery_dining, color: _TrackingColors.green, size: 18),
              SizedBox(width: 4),
              Text('Livreur', style: TextStyle(fontWeight: FontWeight.w600)),
            ],
          ),
        ),
        const Icon(Icons.location_on, color: _TrackingColors.green, size: 30),
      ],
    );
  }
}

class _TrackingColors {
  static const green = Color(0xFF1FA83C);
  static const red = Color(0xFFE5322D);
  static const muted = Color(0xFF8C8C8C);
}

/// Étapes normales d'un colis, dans l'ordre.
const _steps = [
  ('CREATED', 'Colis préparé par la boutique'),
  ('READY_FOR_PICKUP', 'Prêt pour l’enlèvement'),
  ('ASSIGNED', 'Livreur désigné'),
  ('PICKED_UP', 'Colis récupéré par le livreur'),
  ('IN_TRANSIT', 'En route vers vous'),
  ('DELIVERED', 'Livré'),
];

const _incidents = {
  'RETURNED': 'Colis retourné à la boutique',
  'DAMAGED': 'Colis endommagé — le service client vous contacte',
  'LOST': 'Colis perdu — le service client vous contacte',
  'CANCELLED': 'Livraison annulée',
};

class _PackageCard extends StatelessWidget {
  const _PackageCard({required this.package});

  final Map<String, dynamic> package;

  String _short(String id) =>
      id.length > 8 ? id.substring(0, 8).toUpperCase() : id.toUpperCase();

  String? _when(Object? raw) {
    final date = DateTime.tryParse(raw?.toString() ?? '')?.toLocal();
    if (date == null) return null;
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(date.day)}/${two(date.month)}/${date.year} '
        '${two(date.hour)}:${two(date.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final id = package['id']?.toString() ?? '';
    final status = package['status']?.toString().toUpperCase() ?? '';
    final assignment = package['assignment'] is Map
        ? Map<String, dynamic>.from(package['assignment'] as Map)
        : null;
    final current = _steps.indexWhere((step) => step.$1 == status);
    final incident = _incidents[status];
    final delivered = status == 'DELIVERED';
    final headline = incident ??
        (current >= 0 ? _steps[current].$2 : 'Suivi en cours');
    final headlineTime = _when(
      delivered
          ? package['delivered_at']
          : status == 'PICKED_UP'
              ? package['picked_up_at']
              : package['updated_at'],
    );

    return Container(
      margin: const EdgeInsets.only(top: 8),
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.inventory_2_outlined, size: 30),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  '${package['shop_name'] ?? 'Boutique'} · Colis ${_short(id)}',
                  style: const TextStyle(fontSize: 17),
                ),
              ),
              OutlinedButton(
                onPressed: id.isEmpty
                    ? null
                    : () {
                        Clipboard.setData(ClipboardData(text: id));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Numéro copié.')),
                        );
                      },
                child: const Text('Copier'),
              ),
            ],
          ),
          const Divider(height: 24),
          Row(
            children: [
              const Icon(Icons.person_outline, size: 30),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  assignment == null
                      ? 'Livreur : en attente d’affectation'
                      : 'Livreur affecté',
                  style: const TextStyle(fontSize: 17),
                ),
              ),
            ],
          ),
          const Divider(height: 24),
          // Étape actuelle, en vert (ou rouge en cas d'incident)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                incident != null ? Icons.error : Icons.check_circle,
                color: incident != null
                    ? _TrackingColors.red
                    : _TrackingColors.green,
                size: 28,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      headline,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: incident != null
                            ? _TrackingColors.red
                            : _TrackingColors.green,
                      ),
                    ),
                    if (headlineTime != null)
                      Text(
                        headlineTime,
                        style: const TextStyle(
                          color: _TrackingColors.green,
                          fontSize: 15,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (incident == null) ...[
            const SizedBox(height: 10),
            // Frise des étapes déjà franchies (de la plus récente à la plus ancienne)
            for (var i = current - 1; i >= 0; i--)
              Padding(
                padding: const EdgeInsets.only(left: 9, bottom: 2),
                child: Row(
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: const BoxDecoration(
                        color: Color(0xFFCCCCCC),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 21),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Text(
                          _steps[i].$2,
                          style: const TextStyle(
                            color: _TrackingColors.muted,
                            fontSize: 15,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

/// Carte de suivi : on peut la réduire, l'agrandir ou l'ouvrir en plein écran.
class _TrackingMap extends StatefulWidget {
  const _TrackingMap({required this.point, this.fullScreen = false});

  final LatLng point;
  final bool fullScreen;

  @override
  State<_TrackingMap> createState() => _TrackingMapState();
}

class _TrackingMapState extends State<_TrackingMap> {
  // 0 = réduite, 1 = normale, 2 = grande
  int _level = 1;
  final _controller = MapController();

  double _height(BuildContext context) {
    final screen = MediaQuery.of(context).size.height;
    switch (_level) {
      case 0:
        return 130;
      case 2:
        return screen * 0.65;
      default:
        return 240;
    }
  }

  void _zoom(double delta) {
    final camera = _controller.camera;
    _controller.move(
        camera.center, (camera.zoom + delta).clamp(5.0, 19.0).toDouble());
  }

  Widget _button(IconData icon, String tip, VoidCallback? onTap) => Material(
        color: Colors.white,
        elevation: 2,
        shape: const CircleBorder(),
        child: IconButton(
          tooltip: tip,
          visualDensity: VisualDensity.compact,
          icon: Icon(icon, size: 20),
          onPressed: onTap,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final map = FlutterMap(
      mapController: _controller,
      options: MapOptions(
        initialCenter: widget.point,
        initialZoom: 14,
        minZoom: 5,
        maxZoom: 19,
      ),
      children: [
        TileLayer(
          urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
          userAgentPackageName: 'marketplace_multiservices_burkina',
          maxZoom: 19,
        ),
        MarkerLayer(
          markers: [
            Marker(
              point: widget.point,
              width: 140,
              height: 70,
              child: const _MapBadge(),
            ),
          ],
        ),
        SimpleAttributionWidget(
          source: const Text('OpenStreetMap contributors'),
        ),
      ],
    );

    final controls = Positioned(
      right: 8,
      top: 8,
      child: Column(
        children: [
          if (widget.fullScreen)
            _button(Icons.close, 'Fermer', () => Navigator.of(context).pop())
          else ...[
            _button(Icons.fullscreen, 'Plein écran', () {
              Navigator.of(context).push(MaterialPageRoute<void>(
                fullscreenDialog: true,
                builder: (_) => Scaffold(
                  appBar: AppBar(title: const Text('Suivi de livraison')),
                  body: _TrackingMap(point: widget.point, fullScreen: true),
                ),
              ));
            }),
            const SizedBox(height: 6),
            _button(Icons.unfold_more, 'Agrandir',
                _level < 2 ? () => setState(() => _level++) : null),
            const SizedBox(height: 6),
            _button(Icons.unfold_less, 'Réduire',
                _level > 0 ? () => setState(() => _level--) : null),
          ],
          const SizedBox(height: 6),
          _button(Icons.add, 'Zoom +', () => _zoom(1)),
          const SizedBox(height: 6),
          _button(Icons.remove, 'Zoom -', () => _zoom(-1)),
        ],
      ),
    );

    if (widget.fullScreen) {
      return Stack(children: [Positioned.fill(child: map), controls]);
    }
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      height: _height(context),
      child: Stack(children: [Positioned.fill(child: map), controls]),
    );
  }
}
