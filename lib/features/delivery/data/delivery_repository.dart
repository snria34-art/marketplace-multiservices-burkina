import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class DeliveryRepository {
  const DeliveryRepository(this.client);

  final SupabaseClient client;

  Future<List<Map<String, dynamic>>> packagesForOrder(
    String orderId,
  ) async {
    final groups = await client
        .from('order_groups')
        .select(
          'id,shop_id,shops(name),order_packages(id,status,created_at,picked_up_at,delivered_at,updated_at)',
        )
        .eq('order_id', orderId)
        .order('created_at');

    final result = <Map<String, dynamic>>[];

    for (final rawGroup in groups as List) {
      final group = Map<String, dynamic>.from(rawGroup as Map);
      final rawPackages = group['order_packages'];
      final packages = rawPackages is List ? rawPackages : const [];

      for (final rawPackage in packages) {
        final package = Map<String, dynamic>.from(rawPackage as Map);
        package['shop_name'] = group['shops'] is Map
            ? (group['shops'] as Map)['name']
            : null;
        result.add(package);
      }
    }

    // Livreur des colis : la table des affectations n'est lisible que par le
    // livreur, le client passe par la fonction du serveur. Facultatif : sans
    // réponse, le colis reste « en attente d'affectation ».
    var tracking = const <Map<String, dynamic>>[];
    try {
      tracking = await trackingForOrder(orderId);
    } catch (_) {
      tracking = const [];
    }
    final courierIds = attachDeliveryTracking(result, tracking);

    // Fetch the latest position once per distinct courier and in parallel.
    // This avoids sequential N+1 requests when an order contains several
    // packages assigned to the same courier or to different couriers.
    final latestLocations = <String, Map<String, dynamic>>{};
    // Facultatif : sans position, le suivi s'affiche quand même.
    await Future.wait(courierIds.map((courierId) async {
      try {
        final rows = await client
            .from('courier_locations')
            .select('id,location,accuracy_m,recorded_at')
            .eq('courier_id', courierId)
            .order('recorded_at', ascending: false)
            .limit(1);

        if (rows.isNotEmpty) {
          latestLocations[courierId] =
              Map<String, dynamic>.from(rows.first as Map);
        }
      } catch (_) {
        // Position momentanément illisible : on garde le reste du suivi.
      }
    }));

    for (final package in result) {
      final assignment = package['assignment'];
      if (assignment is! Map) continue;
      final courierId = assignment['courier_id']?.toString();
      final latest = courierId == null ? null : latestLocations[courierId];
      if (latest != null) {
        package['latest_location'] = latest;
      }
    }

    return result;
  }

  /// Livreur en cours de chaque colis de ma commande (après son acceptation) :
  /// affectation, prénom, téléphone et véhicule.
  Future<List<Map<String, dynamic>>> trackingForOrder(String orderId) async {
    final rows = await client
        .rpc('my_order_delivery_tracking', params: {'p_order_id': orderId});
    return [
      if (rows is List)
        for (final row in rows)
          if (row is Map) Map<String, dynamic>.from(row),
    ];
  }

  /// Boutique(s) et adresse de livraison de la commande, pour tracer le trajet.
  Future<List<Map<String, dynamic>>> routePoints(String orderId) async {
    final rows = await client
        .rpc('order_route_points', params: {'p_order_id': orderId});
    return [
      if (rows is List)
        for (final row in rows)
          if (row is Map) Map<String, dynamic>.from(row),
    ];
  }

  /// Temps réel : nouvelles positions des livreurs et étapes des colis.
  /// [courierIds] : livreurs déjà connus (sinon demandés au serveur).
  Future<RealtimeChannel> watchOrder(
    String orderId,
    VoidCallback onChange, {
    Set<String>? courierIds,
    String channelSuffix = '',
  }) async {
    final groups = await client
        .from('order_groups')
        .select('order_packages(id)')
        .eq('order_id', orderId);

    final packageIds = <String>{};
    for (final rawGroup in groups as List) {
      final group = rawGroup as Map;
      final rawPackages = group['order_packages'];
      if (rawPackages is! List) continue;

      for (final rawPackage in rawPackages) {
        final packageId = (rawPackage as Map)['id']?.toString();
        if (packageId != null && packageId.isNotEmpty) {
          packageIds.add(packageId);
        }
      }
    }

    var couriers = courierIds;
    if (couriers == null) {
      try {
        couriers = attachDeliveryTracking(
          const [],
          await trackingForOrder(orderId),
        );
      } catch (_) {
        couriers = const <String>{};
      }
    }

    var channel = client.channel('delivery-order-$orderId$channelSuffix');

    for (final courierId in couriers) {
      channel = channel.onPostgresChanges(
        event: PostgresChangeEvent.insert,
        schema: 'public',
        table: 'courier_locations',
        filter: PostgresChangeFilter(
          type: PostgresChangeFilterType.eq,
          column: 'courier_id',
          value: courierId,
        ),
        callback: (_) => onChange(),
      );
    }

    for (final packageId in packageIds) {
      channel = channel.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'delivery_events',
        filter: PostgresChangeFilter(
          type: PostgresChangeFilterType.eq,
          column: 'package_id',
          value: packageId,
        ),
        callback: (_) => onChange(),
      );
    }

    return channel.subscribe();
  }
}

/// Range les lignes de `my_order_delivery_tracking` dans les colis :
/// `assignment` (affectation acceptée) et `courier` (prénom, téléphone,
/// véhicule). Renvoie les livreurs concernés.
Set<String> attachDeliveryTracking(
  List<Map<String, dynamic>> packages,
  List<Map<String, dynamic>> rows,
) {
  final byPackage = <String, Map<String, dynamic>>{};
  final courierIds = <String>{};
  for (final row in rows) {
    final packageId = row['package_id']?.toString();
    if (packageId == null || packageId.isEmpty) continue;
    byPackage[packageId] = row;
    final courierId = row['courier_id']?.toString();
    if (courierId != null && courierId.isNotEmpty) courierIds.add(courierId);
  }
  for (final package in packages) {
    final row = byPackage[package['id']?.toString() ?? ''];
    if (row == null) {
      package['assignment'] = null;
      package['courier'] = null;
      continue;
    }
    package['assignment'] = <String, dynamic>{
      'id': row['assignment_id'],
      'courier_id': row['courier_id'],
      'status': row['assignment_status'],
      'assigned_at': row['assigned_at'],
      'accepted_at': row['accepted_at'],
    };
    package['courier'] = <String, dynamic>{
      'name': row['courier_name'],
      'phone': row['courier_phone'],
      'vehicle_type': row['vehicle_type'],
      'plate_number': row['plate_number'],
    };
  }
  return courierIds;
}

/// Livreurs des colis déjà rangés par [attachDeliveryTracking].
Set<String> deliveryCourierIds(List<Map<String, dynamic>> packages) {
  final ids = <String>{};
  for (final package in packages) {
    final assignment = package['assignment'];
    if (assignment is! Map) continue;
    final id = assignment['courier_id']?.toString();
    if (id != null && id.isNotEmpty) ids.add(id);
  }
  return ids;
}
