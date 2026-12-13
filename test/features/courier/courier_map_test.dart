import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:marketplace_multiservices_burkina/features/courier/presentation/courier_map.dart';

void main() {
  test('coordonnées lues avec virgule et limites', () {
    expect(parseCoordinate('12,3714', isLatitude: true), 12.3714);
    expect(parseCoordinate(' -1.5197 ', isLatitude: false), -1.5197);
    expect(parseCoordinate('95', isLatitude: true), isNull);
    expect(parseCoordinate('200', isLatitude: false), isNull);
    expect(parseCoordinate('', isLatitude: true), isNull);
    expect(parseCoordinate(null, isLatitude: true), isNull);
    expect(parseCoordinate('abc', isLatitude: true), isNull);
  });

  test('points de retrait et de livraison par mission', () {
    final points = courierMapPoints([
      {
        'shop_name': 'Épicerie',
        'shop_latitude': '12.37',
        'shop_longitude': '-1.52',
        'delivery_latitude': '12.40',
        'delivery_longitude': '-1.50',
        'delivery_address_line': 'Rue 1',
      },
      {
        // boutique sans position, client à (0, 0) ignoré
        'shop_latitude': null,
        'delivery_latitude': '0',
        'delivery_longitude': '0',
      },
      {
        'delivery_latitude': '12.41',
        'delivery_longitude': '-1.49',
      },
    ]);
    expect(points.length, 3);
    expect(points[0].kind, CourierPointKind.shop);
    expect(points[0].number, 1);
    expect(points[1].kind, CourierPointKind.client);
    expect(points[1].label, 'Rue 1');
    expect(points[2].number, 3);
  });

  test('distance lisible', () {
    expect(
      distanceLabel(const LatLng(12.37, -1.52), const LatLng(12.3745, -1.52)),
      endsWith(' m'),
    );
    final km = distanceLabel(const LatLng(12.37, -1.52), const LatLng(12.40, -1.52));
    expect(km, contains(' km'));
    expect(km, contains(','));
  });
}
