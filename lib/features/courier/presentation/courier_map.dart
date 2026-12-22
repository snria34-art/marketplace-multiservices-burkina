import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import '../../../core/theme/app_colors.dart';

/// Nature d'un point sur la carte du livreur.
enum CourierPointKind { shop, client }

/// Point de retrait (boutique) ou de livraison (client) d'une mission.
class CourierMapPoint {
  const CourierMapPoint({
    required this.kind,
    required this.point,
    required this.label,
    required this.number,
  });

  final CourierPointKind kind;
  final LatLng point;
  final String label;

  /// Numéro de la mission dans la liste (1, 2, 3…).
  final int number;
}

/// Lit une coordonnée reçue sous forme de texte ; null si absente ou hors limites.
double? parseCoordinate(String? raw, {required bool isLatitude}) {
  final value = double.tryParse((raw ?? '').trim().replaceAll(',', '.'));
  if (value == null || value.isNaN) return null;
  final limit = isLatitude ? 90 : 180;
  if (value < -limit || value > limit) return null;
  return value;
}

/// Points à afficher pour les missions du livreur : boutique de retrait puis client.
/// Une position (0, 0) est ignorée : c'est presque toujours une valeur vide.
List<CourierMapPoint> courierMapPoints(List<Map<String, dynamic>> items) {
  final points = <CourierMapPoint>[];
  for (var i = 0; i < items.length; i++) {
    final item = items[i];
    final number = i + 1;

    final shopLat = parseCoordinate(item['shop_latitude']?.toString(), isLatitude: true);
    final shopLon = parseCoordinate(item['shop_longitude']?.toString(), isLatitude: false);
    if (shopLat != null && shopLon != null && !(shopLat == 0 && shopLon == 0)) {
      points.add(CourierMapPoint(
        kind: CourierPointKind.shop,
        point: LatLng(shopLat, shopLon),
        label: item['shop_name']?.toString() ?? 'Boutique',
        number: number,
      ));
    }

    final lat = parseCoordinate(item['delivery_latitude']?.toString(), isLatitude: true);
    final lon = parseCoordinate(item['delivery_longitude']?.toString(), isLatitude: false);
    if (lat != null && lon != null && !(lat == 0 && lon == 0)) {
      points.add(CourierMapPoint(
        kind: CourierPointKind.client,
        point: LatLng(lat, lon),
        label: item['delivery_address_line']?.toString() ?? 'Client',
        number: number,
      ));
    }
  }
  return points;
}

/// Distance à vol d'oiseau, lisible (« 850 m » ou « 3,4 km »).
String distanceLabel(LatLng from, LatLng to) {
  final meters = const Distance()(from, to);
  if (meters < 1000) return '${meters.round()} m';
  return '${(meters / 1000).toStringAsFixed(1).replaceAll('.', ',')} km';
}

const _shopColor = AppColors.warning;
const _clientColor = AppColors.danger;
const _meColor = AppColors.green;

/// Carte des missions : livreur en bleu, boutiques en orange, clients en rouge.
class CourierMapCard extends StatefulWidget {
  const CourierMapCard({
    super.key,
    required this.points,
    required this.me,
    required this.onLocateMe,
    this.locating = false,
  });

  final List<CourierMapPoint> points;
  final LatLng? me;
  final VoidCallback onLocateMe;
  final bool locating;

  @override
  State<CourierMapCard> createState() => _CourierMapCardState();
}

class _CourierMapCardState extends State<CourierMapCard> {
  final MapController _controller = MapController();
  bool _ready = false;

  List<LatLng> get _allPoints => [
        for (final p in widget.points) p.point,
        if (widget.me != null) widget.me!,
      ];

  void _fit() {
    if (!_ready) return;
    final all = _allPoints;
    if (all.isEmpty) return;
    if (all.length == 1) {
      _controller.move(all.first, 15);
      return;
    }
    _controller.fitCamera(
      CameraFit.coordinates(
        coordinates: all,
        padding: const EdgeInsets.all(48),
        maxZoom: 16,
      ),
    );
  }

  @override
  void didUpdateWidget(CourierMapCard old) {
    super.didUpdateWidget(old);
    final changed = old.points.length != widget.points.length ||
        (old.me == null) != (widget.me == null);
    if (changed) WidgetsBinding.instance.addPostFrameCallback((_) => _fit());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final all = _allPoints;
    final center = all.isNotEmpty ? all.first : const LatLng(12.3714, -1.5197); // Ouagadougou
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 260,
            child: Stack(
              children: [
                FlutterMap(
                  mapController: _controller,
                  options: MapOptions(
                    initialCenter: center,
                    initialZoom: all.isEmpty ? 12 : 14,
                    minZoom: 5,
                    maxZoom: 19,
                    onMapReady: () {
                      _ready = true;
                      _fit();
                    },
                  ),
                  children: [
                    TileLayer(
                      urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                      userAgentPackageName: 'marketplace_multiservices_burkina',
                      maxZoom: 19,
                    ),
                    MarkerLayer(
                      markers: [
                        for (final p in widget.points)
                          Marker(
                            point: p.point,
                            width: 44,
                            height: 52,
                            alignment: Alignment.topCenter,
                            child: _Pin(point: p),
                          ),
                        if (widget.me != null)
                          Marker(
                            point: widget.me!,
                            width: 28,
                            height: 28,
                            child: const _MeDot(),
                          ),
                      ],
                    ),
                    SimpleAttributionWidget(
                      source: const Text('OpenStreetMap contributors'),
                    ),
                  ],
                ),
                Positioned(
                  right: 8,
                  top: 8,
                  child: Column(
                    children: [
                      _RoundButton(
                        tooltip: 'Ma position',
                        onPressed: widget.locating ? null : widget.onLocateMe,
                        child: widget.locating
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.my_location, size: 20),
                      ),
                      const SizedBox(height: 8),
                      _RoundButton(
                        tooltip: 'Tout voir',
                        onPressed: _fit,
                        child: const Icon(Icons.zoom_out_map, size: 20),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: Wrap(
              spacing: 14,
              runSpacing: 4,
              children: const [
                _LegendDot(color: _meColor, text: 'Vous'),
                _LegendDot(color: _shopColor, text: 'Retrait (boutique)'),
                _LegendDot(color: _clientColor, text: 'Livraison (client)'),
              ],
            ),
          ),
          if (widget.points.isEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: Text(
                'Aucune position GPS pour ces missions : utilisez les boutons « Itinéraire » ci-dessous.',
                style: TextStyle(fontSize: 12, color: Colors.black54),
              ),
            )
          else if (widget.me != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final p in widget.points)
                    Text(
                      '${p.number}. ${p.kind == CourierPointKind.shop ? 'Retrait' : 'Livraison'} · '
                      '${distanceLabel(widget.me!, p.point)} à vol d’oiseau',
                      style: const TextStyle(fontSize: 12.5),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _Pin extends StatelessWidget {
  const _Pin({required this.point});

  final CourierMapPoint point;

  @override
  Widget build(BuildContext context) {
    final color = point.kind == CourierPointKind.shop ? _shopColor : _clientColor;
    return Tooltip(
      message: point.label,
      child: Stack(
        alignment: Alignment.topCenter,
        children: [
          Icon(Icons.location_on, color: color, size: 44),
          Positioned(
            top: 8,
            child: Text(
              '${point.number}',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MeDot extends StatelessWidget {
  const _MeDot();

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: _meColor,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 3),
        boxShadow: const [BoxShadow(blurRadius: 6, color: Colors.black38)],
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.tooltip, required this.onPressed, required this.child});

  final String tooltip;
  final VoidCallback? onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      elevation: 3,
      shape: const CircleBorder(),
      child: IconButton(tooltip: tooltip, onPressed: onPressed, icon: child),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.text});

  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(text, style: const TextStyle(fontSize: 12)),
      ],
    );
  }
}
