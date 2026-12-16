import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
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
  Map<String, Map<String, dynamic>> _contacts = const {};
  List<Map<String, dynamic>> _route = const [];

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

  Future<List<Map<String, dynamic>>> _load() async {
    final repo = ref.read(deliveryRepositoryProvider);
    if (repo == null) return const [];
    final packages = await repo.packagesForOrder(widget.orderId);
    // Contact du livreur et trajet : facultatifs, jamais bloquants.
    try {
      _contacts = await repo.courierContacts(widget.orderId);
    } catch (_) {
      _contacts = const {};
    }
    try {
      _route = await repo.routePoints(widget.orderId);
    } catch (_) {
      _route = const [];
    }
    return packages;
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

          // Carte en tête : livreur, boutique et adresse de livraison.
          LatLng? mapPoint;
          for (final package in packages) {
            final location = package['latest_location'];
            if (location is Map) {
              mapPoint = _parsePoint(location['location']);
              if (mapPoint != null) break;
            }
          }
          LatLng? shopPoint;
          LatLng? destPoint;
          for (final row in _route) {
            shopPoint ??= _latLng(row['shop_latitude'], row['shop_longitude']);
            destPoint ??= _latLng(row['dest_latitude'], row['dest_longitude']);
          }

          return CustomScrollView(
            slivers: [
              SliverList.list(
            children: [
              if (mapPoint != null || shopPoint != null || destPoint != null)
                _TrackingMap(
                  courier: mapPoint,
                  shop: shopPoint,
                  dest: destPoint,
                ),
              for (final package in packages)
                _PackageCard(
                  package: package,
                  contact: _contacts[package['id']?.toString() ?? ''],
                ),
            ],
              ),
              const RecommendedProductsSliver(),
            ],
          );
        },
      ),
    );
  }

  LatLng? _latLng(dynamic lat, dynamic lng) {
    final la = num.tryParse('$lat');
    final lo = num.tryParse('$lng');
    if (la == null || lo == null) return null;
    return _valid(la.toDouble(), lo.toDouble())
        ? LatLng(la.toDouble(), lo.toDouble())
        : null;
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

/// Date brute d'une étape de livraison (null si elle n'est pas enregistrée).
Object? deliveryStepTime(Map<String, dynamic> package, String step) {
  final assignment = package['assignment'];
  switch (step) {
    case 'CREATED':
      return package['created_at'];
    case 'ASSIGNED':
      return assignment is Map ? assignment['assigned_at'] : null;
    case 'PICKED_UP':
      return package['picked_up_at'];
    case 'DELIVERED':
      return package['delivered_at'];
    default:
      return null;
  }
}

class _PackageCard extends StatelessWidget {
  const _PackageCard({required this.package, this.contact});

  final Map<String, dynamic> package;
  final Map<String, dynamic>? contact;

  Future<void> _call(BuildContext context, String phone) async {
    final opened = await launchUrl(Uri(scheme: 'tel', path: phone));
    if (!opened && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Impossible de lancer l’appel.')),
      );
    }
  }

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
                      : contact == null
                          ? 'Livreur affecté'
                          : 'Livreur : ${contact!['courier_name'] ?? 'affecté'}',
                  style: const TextStyle(fontSize: 17),
                ),
              ),
              if ((contact?['courier_phone']?.toString() ?? '').isNotEmpty)
                FilledButton.icon(
                  onPressed: () =>
                      _call(context, contact!['courier_phone'].toString()),
                  icon: const Icon(Icons.call, size: 18),
                  label: const Text('Appeler'),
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
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _steps[i].$2,
                              style: const TextStyle(
                                color: _TrackingColors.muted,
                                fontSize: 15,
                              ),
                            ),
                            if (_when(deliveryStepTime(package, _steps[i].$1)) != null)
                              Text(
                                _when(deliveryStepTime(package, _steps[i].$1))!,
                                style: const TextStyle(
                                  color: _TrackingColors.muted,
                                  fontSize: 13,
                                ),
                              ),
                          ],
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

/// Carte de suivi : trajet boutique > livreur > adresse. On peut la réduire,
/// l'agrandir ou l'ouvrir en plein écran.
class _TrackingMap extends StatefulWidget {
  const _TrackingMap({
    this.courier,
    this.shop,
    this.dest,
    this.fullScreen = false,
  });

  final LatLng? courier;
  final LatLng? shop;
  final LatLng? dest;
  final bool fullScreen;

  @override
  State<_TrackingMap> createState() => _TrackingMapState();
}

class _TrackingMapState extends State<_TrackingMap> {
  // 0 = réduite, 1 = normale, 2 = grande
  int _level = 1;
  final _controller = MapController();

  List<LatLng> get _points => [
        if (widget.shop != null) widget.shop!,
        if (widget.courier != null) widget.courier!,
        if (widget.dest != null) widget.dest!,
      ];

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

  void _fitAll() {
    final points = _points;
    if (points.isEmpty) return;
    if (points.length < 2) {
      _controller.move(points.first, 14);
      return;
    }
    _controller.fitCamera(CameraFit.coordinates(
      coordinates: points,
      padding: const EdgeInsets.all(48),
      maxZoom: 16,
    ));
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

  Marker _marker(LatLng point, IconData icon, String label, Color color) =>
      Marker(
        point: point,
        width: 110,
        height: 64,
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
                boxShadow: const [
                  BoxShadow(blurRadius: 3, color: Colors.black26)
                ],
              ),
              child: Text(label,
                  style: const TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w600)),
            ),
            Icon(icon, color: color, size: 28),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final points = _points;
    final map = FlutterMap(
      mapController: _controller,
      options: MapOptions(
        initialCenter: points.first,
        initialZoom: 14,
        initialCameraFit: points.length >= 2
            ? CameraFit.coordinates(
                coordinates: points,
                padding: const EdgeInsets.all(48),
                maxZoom: 16,
              )
            : null,
        minZoom: 5,
        maxZoom: 19,
      ),
      children: [
        TileLayer(
          urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
          userAgentPackageName: 'marketplace_multiservices_burkina',
          maxZoom: 19,
        ),
        if (points.length >= 2)
          PolylineLayer(
            polylines: [
              Polyline(
                points: points,
                strokeWidth: 4,
                color: _TrackingColors.green,
              ),
            ],
          ),
        MarkerLayer(
          markers: [
            if (widget.shop != null)
              _marker(widget.shop!, Icons.storefront, 'Boutique',
                  const Color(0xFF1F6FEB)),
            if (widget.dest != null)
              _marker(widget.dest!, Icons.location_on, 'Vous',
                  _TrackingColors.red),
            if (widget.courier != null)
              Marker(
                point: widget.courier!,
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
      bottom: 8,
      child: Wrap(
        direction: Axis.vertical,
        spacing: 6,
        runSpacing: 6,
        children: [
          if (widget.fullScreen)
            _button(Icons.close, 'Fermer', () => Navigator.of(context).pop())
          else ...[
            _button(Icons.fullscreen, 'Plein écran', () {
              Navigator.of(context).push(MaterialPageRoute<void>(
                fullscreenDialog: true,
                builder: (_) => Scaffold(
                  appBar: AppBar(title: const Text('Suivi de livraison')),
                  body: _TrackingMap(
                    courier: widget.courier,
                    shop: widget.shop,
                    dest: widget.dest,
                    fullScreen: true,
                  ),
                ),
              ));
            }),
            _button(Icons.unfold_more, 'Agrandir',
                _level < 2 ? () => setState(() => _level++) : null),
            _button(Icons.unfold_less, 'Réduire',
                _level > 0 ? () => setState(() => _level--) : null),
          ],
          _button(Icons.zoom_out_map, 'Tout voir', _fitAll),
          _button(Icons.add, 'Zoom +', () => _zoom(1)),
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


class _DeliveryEventRow extends StatelessWidget {
  const _DeliveryEventRow({
    required this.status,
    required this.createdAt,
    required this.isLatest,
  });

  final String status;
  final String? createdAt;
  final bool isLatest;

  @override
  Widget build(BuildContext context) {
    final date = DateTime.tryParse(createdAt ?? '');
    final local = date?.toLocal();
    final day = local == null
        ? null
        : local.day.toString().padLeft(2, '0');
    final month = local == null
        ? null
        : local.month.toString().padLeft(2, '0');
    final hour = local == null
        ? null
        : local.hour.toString().padLeft(2, '0');
    final minute = local == null
        ? null
        : local.minute.toString().padLeft(2, '0');
    final timestamp = local == null
        ? 'Date non disponible'
        : '$day/$month/${local.year} à $hour:$minute';

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            isLatest ? Icons.check_circle : Icons.circle_outlined,
            size: 20,
            color: isLatest
                ? Theme.of(context).colorScheme.primary
                : Theme.of(context).colorScheme.outline,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _deliveryStatusLabel(status),
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        fontWeight: isLatest ? FontWeight.w700 : FontWeight.w500,
                      ),
                ),
                const SizedBox(height: 2),
                Text(
                  timestamp,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          if (isLatest)
            const Text(
              'Dernière étape',
              style: TextStyle(fontSize: 11),
            ),
        ],
      ),
    );
  }

  static String _deliveryStatusLabel(String status) {
    switch (status) {
      case 'CREATED':
        return 'Commande de livraison créée';
      case 'READY_FOR_PICKUP':
        return 'Colis prêt à être récupéré';
      case 'ASSIGNED':
        return 'Un livreur a été affecté';
      case 'ACCEPTED':
        return 'Le livreur a accepté la course';
      case 'PICKED_UP':
        return 'Le colis a été récupéré';
      case 'IN_TRANSIT':
        return 'Le colis est en route';
      case 'DELIVERED':
        return 'Colis livré';
      case 'RETURNED':
        return 'Colis retourné';
      case 'DAMAGED':
        return 'Incident : colis endommagé';
      case 'LOST':
        return 'Incident : colis introuvable';
      case 'CANCELLED':
        return 'Livraison annulée';
      default:
        return status.isEmpty ? 'Étape de livraison' : status.replaceAll('_', ' ');
    }
  }
}
