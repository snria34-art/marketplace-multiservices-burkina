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
import '../../../core/theme/app_colors.dart';
import '../../../core/geo/ewkb_point.dart';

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
  // Dernières données reçues : elles restent affichées pendant chaque
  // rechargement (pas de rond de chargement à la place de la carte).
  List<Map<String, dynamic>>? _packages;
  Object? _error;
  bool _loading = false;
  bool _reloadAgain = false;
  RealtimeChannel? _channel;
  Set<String>? _watchedCouriers;
  int _channelVersion = 0;
  Timer? _timer;
  List<Map<String, dynamic>> _route = const [];

  /// Gardé dès l'ouverture : `ref` ne doit plus servir pendant la fermeture
  /// de la page, sinon le canal de suivi du livreur resterait ouvert.
  SupabaseClient? _client;

  @override
  void initState() {
    super.initState();
    _client = ref.read(supabaseProvider);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _refresh();

      _timer = Timer.periodic(
        const Duration(seconds: 15),
        (_) {
          if (!mounted) return;
          _refresh();
        },
      );
    });
  }

  /// Recharge le suivi sans effacer ce qui est déjà affiché.
  Future<void> _refresh() async {
    if (_loading) {
      // Un changement est arrivé pendant le chargement : on recharge ensuite.
      _reloadAgain = true;
      return;
    }
    _loading = true;
    if (_packages == null && _error != null && mounted) {
      setState(() => _error = null);
    }
    try {
      final packages = await _load();
      if (!mounted) return;
      setState(() {
        _packages = packages;
        _error = null;
      });
      final couriers = deliveryCourierIds(packages);
      final watched = _watchedCouriers;
      if (watched == null ||
          watched.length != couriers.length ||
          !watched.containsAll(couriers)) {
        unawaited(_subscribeRealtime(couriers));
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error);
    } finally {
      _loading = false;
      if (_reloadAgain && mounted) {
        _reloadAgain = false;
        unawaited(_refresh());
      }
    }
  }

  /// (Ré)abonne le temps réel aux livreurs actuels de la commande : un livreur
  /// qui accepte après l'ouverture de la page est suivi aussi.
  Future<void> _subscribeRealtime(Set<String> courierIds) async {
    final client = ref.read(supabaseProvider);
    final repo = ref.read(deliveryRepositoryProvider);
    if (client == null || repo == null) return;

    _watchedCouriers = courierIds;
    final version = ++_channelVersion;
    final previous = _channel;
    _channel = null;
    if (previous != null) {
      await _removeChannelSafely(previous);
    }

    try {
      final channel = await repo.watchOrder(
        widget.orderId,
        () {
          if (!mounted) return;
          _refresh();
        },
        courierIds: courierIds,
        channelSuffix: '-$version',
      );

      if (!mounted || version != _channelVersion) {
        try {
          await client.removeChannel(channel);
        } catch (_) {
          // Best-effort cleanup of a subscription that is no longer needed.
        }
        return;
      }
      _channel = channel;
    } catch (_) {
      // The existing periodic refresh remains as a fallback if Realtime
      // subscription setup is temporarily unavailable.
      if (version == _channelVersion) _watchedCouriers = null;
    }
  }

  Future<List<Map<String, dynamic>>> _load() async {
    final repo = ref.read(deliveryRepositoryProvider);
    if (repo == null) return const [];
    final packages = await repo.packagesForOrder(widget.orderId);
    // Trajet : facultatif, jamais bloquant.
    try {
      _route = await repo.routePoints(widget.orderId);
    } catch (_) {
      // On garde le dernier trajet connu.
    }
    return packages;
  }

  @override
  void dispose() {
    _timer?.cancel();
    _channelVersion++;
    final channel = _channel;
    _channel = null;
    if (channel != null) {
      unawaited(_removeChannelSafely(channel));
    }
    super.dispose();
  }

  Future<void> _removeChannelSafely(RealtimeChannel channel) async {
    try {
      await _client?.removeChannel(channel);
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
      body: _body(),
    );
  }

  Widget _body() {
    final packages = _packages;
    if (packages == null) {
      if (_error == null) {
        return const Center(child: CircularProgressIndicator());
      }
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
                onPressed: _refresh,
                child: const Text('Réessayer'),
              ),
            ],
          ),
        ),
      );
    }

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
            if (_error != null)
              Container(
                color: const Color(0xFFFFF4E5),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: const Text(
                  'Mise à jour impossible pour le moment. Les dernières informations restent affichées.',
                  style: TextStyle(fontSize: 14),
                ),
              ),
            if (mapPoint != null || shopPoint != null || destPoint != null)
              _TrackingMap(
                key: const ValueKey('tracking-map'),
                courier: mapPoint,
                shop: shopPoint,
                dest: destPoint,
              ),
            for (final package in packages)
              _PackageCard(
                key: ValueKey('package-${package['id']}'),
                package: package,
              ),
          ],
        ),
        const RecommendedProductsSliver(),
      ],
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
      // Colonne geography : la base l'envoie en hexadécimal (EWKB).
      final ewkb = parseEwkbPoint(raw);
      if (ewkb != null && _valid(ewkb.lat, ewkb.lng)) {
        return LatLng(ewkb.lat, ewkb.lng);
      }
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
  static const green = AppColors.green;
  static const red = AppColors.red;
  static const muted = AppColors.textMuted;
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

/// Ligne « Livreur » d'un colis (livreur visible après son acceptation).
String deliveryCourierLine(Map<String, dynamic> package) {
  if (package['assignment'] is! Map) {
    return 'Livreur : en attente d’affectation';
  }
  final courier = package['courier'];
  final name =
      courier is Map ? (courier['name']?.toString() ?? '').trim() : '';
  return name.isEmpty ? 'Livreur affecté' : 'Livreur : $name';
}

/// Véhicule du livreur (« Moto · 11 AB 2233 »), ou null s'il n'est pas connu.
String? deliveryVehicleLine(Map<String, dynamic> package) {
  if (package['assignment'] is! Map) return null;
  final courier = package['courier'];
  if (courier is! Map) return null;
  final type = (courier['vehicle_type']?.toString() ?? '').trim();
  final plate = (courier['plate_number']?.toString() ?? '').trim();
  const labels = {
    'MOTO': 'Moto',
    'TRICYCLE': 'Tricycle',
    'VOITURE': 'Voiture',
    'VELO': 'Vélo',
    'PIETON': 'À pied',
    'A_PIED': 'À pied',
  };
  final upper = type.toUpperCase();
  final label = labels[upper] ??
      (type.isEmpty
          ? ''
          : '${upper[0]}${upper.substring(1).toLowerCase().replaceAll('_', ' ')}');
  final parts = [
    if (label.isNotEmpty) label,
    if (plate.isNotEmpty) plate,
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

class _PackageCard extends StatelessWidget {
  const _PackageCard({super.key, required this.package});

  final Map<String, dynamic> package;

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
    final courier = package['courier'] is Map
        ? Map<String, dynamic>.from(package['courier'] as Map)
        : null;
    final phone = (courier?['phone']?.toString() ?? '').trim();
    final vehicle = deliveryVehicleLine(package);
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
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      deliveryCourierLine(package),
                      style: const TextStyle(fontSize: 17),
                    ),
                    if (vehicle != null)
                      Text(
                        vehicle,
                        style: const TextStyle(
                          color: _TrackingColors.muted,
                          fontSize: 14,
                        ),
                      ),
                  ],
                ),
              ),
              if (phone.isNotEmpty)
                FilledButton.icon(
                  onPressed: () => _call(context, phone),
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
    super.key,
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
                  AppColors.info),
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
