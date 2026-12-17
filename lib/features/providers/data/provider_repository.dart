import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/providers/repository_providers.dart';

/// Accès serveur de l'espace prestataire. Toutes les écritures passent par
/// des fonctions contrôlées : les tables restent en lecture seule.
class ProviderRepository {
  ProviderRepository(this._client);

  final SupabaseClient _client;

  List<Map<String, dynamic>> _rows(Object? value) {
    if (value is! List) return const [];
    return value
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  /// Dossier du compte : prestataire, état de l'identité, compagnie, garage.
  Future<Map<String, dynamic>> myProvider() async {
    final result = await _client.rpc('get_my_service_provider');
    return result is Map ? Map<String, dynamic>.from(result) : const {};
  }

  Future<String> apply({
    required String type,
    required String name,
    String? description,
  }) async {
    final result = await _client.rpc(
      'submit_service_provider_application',
      params: {
        'p_provider_type': type,
        'p_display_name': name,
        'p_description': description,
      },
    );
    return result.toString();
  }

  Future<List<Map<String, dynamic>>> listings(String module) async {
    final result = await _client.rpc(
      'provider_my_listings',
      params: {'p_module': module},
    );
    return _rows(result);
  }

  Future<String> save(
    String module,
    Map<String, dynamic> data, {
    String? id,
  }) async {
    final result = await _client.rpc(
      'provider_save_listing',
      params: {'p_module': module, 'p_data': data, 'p_listing_id': id},
    );
    return result.toString();
  }

  Future<void> setActive(String module, String id, bool active) async {
    await _client.rpc(
      'provider_set_listing_active',
      params: {'p_module': module, 'p_listing_id': id, 'p_active': active},
    );
  }

  Future<void> cancelTrip(String tripId) async {
    await _client.rpc('transport_cancel_trip', params: {'p_trip_id': tripId});
  }

  // Courses -------------------------------------------------------------

  Future<List<Map<String, dynamic>>> openRides() async =>
      _rows(await _client.rpc('driver_open_ride_requests'));

  Future<List<Map<String, dynamic>>> myRides() async =>
      _rows(await _client.rpc('driver_my_rides'));

  Future<void> acceptRide(String id) async {
    await _client.rpc('driver_accept_ride', params: {'p_ride_request_id': id});
  }

  Future<void> rideStep(String id, String step) async {
    await _client.rpc(
      'driver_update_ride',
      params: {'p_ride_request_id': id, 'p_step': step},
    );
  }

  // Administration ------------------------------------------------------

  Future<List<Map<String, dynamic>>> pendingListings() async =>
      _rows(await _client.rpc('admin_list_pending_listings'));

  Future<void> reviewListing(
    String module,
    String id,
    String decision, {
    String? note,
  }) async {
    await _client.rpc(
      'admin_review_listing',
      params: {
        'p_module': module,
        'p_listing_id': id,
        'p_decision': decision,
        'p_note': note,
      },
    );
  }
}

final providerRepositoryProvider = Provider<ProviderRepository?>((ref) {
  final client = ref.watch(supabaseProvider);
  return client == null ? null : ProviderRepository(client);
});
