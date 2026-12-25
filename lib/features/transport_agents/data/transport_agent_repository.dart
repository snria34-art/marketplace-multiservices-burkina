import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/providers/repository_providers.dart';

final transportAgentRepositoryProvider = Provider<TransportAgentRepository?>((ref) {
  final client = ref.watch(supabaseProvider);
  return client == null ? null : TransportAgentRepository(client);
});

/// Appels à la base pour les agents de transport et leurs clients.
/// Toutes les règles (droits, étapes, montants) sont vérifiées côté serveur.
class TransportAgentRepository {
  const TransportAgentRepository(this.client);

  final SupabaseClient client;

  static List<Map<String, dynamic>> _list(Object? raw) => raw is List
      ? raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
      : const [];

  static Map<String, dynamic> _map(Object? raw) =>
      raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};

  // Inscription ---------------------------------------------------------------
  Future<List<Map<String, dynamic>>> myAgents() async => _list(await client.rpc('my_transport_agents'));

  Future<void> requestAgent({
    required String kind,
    required String displayName,
    required String zone,
    required String phone,
    String? vehicleType,
    int? seatCount,
  }) =>
      client.rpc('request_transport_agent', params: {
        'p_kind': kind,
        'p_display_name': displayName,
        'p_zone': zone,
        'p_phone': phone,
        'p_vehicle_type': vehicleType,
        'p_seat_count': seatCount,
      });

  Future<void> setVehicle(String kind, String plate, String photoPath) =>
      client.rpc('transport_agent_set_vehicle', params: {
        'p_kind': kind,
        'p_plate_number': plate,
        'p_vehicle_photo_path': photoPath,
      });

  Future<void> updateProfile(String kind, String zone, String phone) =>
      client.rpc('transport_agent_update_profile', params: {'p_kind': kind, 'p_zone': zone, 'p_phone': phone});

  Future<void> setAvailable(String kind, bool available) =>
      client.rpc('transport_agent_set_available', params: {'p_kind': kind, 'p_available': available});

  Future<void> shareLocation(double latitude, double longitude, double? accuracy) =>
      client.rpc('agent_share_location', params: {
        'p_latitude': latitude,
        'p_longitude': longitude,
        'p_accuracy_m': accuracy,
      });

  // Espace agent ----------------------------------------------------------------
  Future<List<Map<String, dynamic>>> openRequests(String kind) async =>
      _list(await client.rpc('agent_open_requests', params: {'p_kind': kind}));

  /// Liste des courses ; pour la location, un objet avec « jobs » et « vehicles ».
  Future<Object?> myJobs(String kind) => client.rpc('agent_my_jobs', params: {'p_kind': kind});

  Future<Map<String, dynamic>> earnings() async => _map(await client.rpc('agent_earnings_summary'));

  Future<void> acceptRide(String id) => client.rpc('agent_accept_ride', params: {'p_ride_id': id});

  Future<void> quoteFreight(String id, num amount) =>
      client.rpc('agent_quote_freight', params: {'p_request_id': id, 'p_amount': amount});

  Future<void> takeParcel(String id) => client.rpc('agent_take_parcel', params: {'p_parcel_id': id});

  Future<void> quoteMechanic(String id, num amount, String? diagnosis) =>
      client.rpc('agent_quote_mechanic', params: {'p_request_id': id, 'p_amount': amount, 'p_diagnosis': diagnosis});

  /// Colis remis contre le code à 4 chiffres du destinataire.
  /// Lève « handover_code_wrong » si le code est faux (essai compté).
  Future<void> deliverParcel(String id, String code) async {
    final ok = await client.rpc('agent_update_parcel', params: {
      'p_parcel_id': id,
      'p_status': 'DELIVERED',
      'p_code': code,
    });
    if (ok != true) throw StateError('handover_code_wrong');
  }

  /// Étape suivante d'une course, d'un fret, d'un colis, d'une location ou d'un dépannage.
  Future<void> updateJob(String kind, String id, String status) {
    switch (kind) {
      case 'TAXI':
        return client.rpc('agent_update_ride', params: {'p_ride_id': id, 'p_status': status});
      case 'FREIGHT':
        return client.rpc('agent_update_freight', params: {'p_request_id': id, 'p_status': status});
      case 'PARCEL':
        return client.rpc('agent_update_parcel', params: {'p_parcel_id': id, 'p_status': status});
      case 'RENTAL':
        return client.rpc('agent_update_rental', params: {'p_booking_id': id, 'p_status': status});
      case 'MECHANIC':
        return client.rpc('agent_update_mechanic', params: {'p_request_id': id, 'p_status': status});
    }
    throw ArgumentError('kind_invalid');
  }

  Future<void> addRentalVehicle({
    required String vehicleType,
    String? brand,
    String? model,
    String? registration,
    required num dailyPrice,
    num deposit = 0,
  }) =>
      client.rpc('agent_add_rental_vehicle', params: {
        'p_vehicle_type': vehicleType,
        'p_brand': brand,
        'p_model': model,
        'p_registration': registration,
        'p_daily_price': dailyPrice,
        'p_deposit_amount': deposit,
      });

  Future<void> setRentalVehicleActive(String id, bool active) =>
      client.rpc('agent_set_rental_vehicle_active', params: {'p_rental_id': id, 'p_active': active});

  // Compagnie de bus -------------------------------------------------------------
  Future<Map<String, dynamic>> companyOverview() async => _map(await client.rpc('company_overview'));

  Future<void> addRoute(String from, String to, num price, int? durationMinutes) =>
      client.rpc('company_add_route', params: {
        'p_from': from,
        'p_to': to,
        'p_price': price,
        'p_duration_minutes': durationMinutes,
      });

  Future<void> addBus(String registration, int seats) =>
      client.rpc('company_add_vehicle', params: {'p_registration': registration, 'p_seat_count': seats});

  Future<void> addTrip(String routeId, String vehicleId, DateTime departure, num? price) =>
      client.rpc('company_add_trip', params: {
        'p_route_id': routeId,
        'p_vehicle_id': vehicleId,
        'p_departure_at': departure.toUtc().toIso8601String(),
        'p_price': price,
      });

  Future<List<Map<String, dynamic>>> tripBookings(String tripId) async =>
      _list(await client.rpc('company_trip_bookings', params: {'p_trip_id': tripId}));

  Future<void> markBookingPaid(String bookingId) =>
      client.rpc('company_mark_booking_paid', params: {'p_booking_id': bookingId});

  Future<void> updateTrip(String tripId, String status) =>
      client.rpc('company_update_trip', params: {'p_trip_id': tripId, 'p_status': status});

  Future<bool> validateTicket(String ticketId) async =>
      (await client.rpc('validate_transport_ticket', params: {'p_ticket_id': ticketId})) == true;

  // Côté client --------------------------------------------------------------------
  Future<Map<String, dynamic>> myActivity() async => _map(await client.rpc('my_transport_activity'));

  Future<Map<String, dynamic>> estimateRide(Map<String, dynamic> pickup, Map<String, dynamic> destination) async =>
      _map(await client.rpc('estimate_ride_fare', params: {'p_pickup': pickup, 'p_destination': destination}));

  Future<void> cancel(String kind, String id) {
    switch (kind) {
      case 'TAXI':
        return client.rpc('cancel_ride_request', params: {'p_ride_id': id});
      case 'FREIGHT':
        return client.rpc('cancel_freight_request', params: {'p_request_id': id});
      case 'PARCEL':
        return client.rpc('cancel_parcel', params: {'p_parcel_id': id});
    }
    throw ArgumentError('kind_invalid');
  }

  Future<void> acceptFreightQuote(String quoteId) =>
      client.rpc('accept_freight_quote', params: {'p_quote_id': quoteId});

  Future<void> rate(String kind, String sourceId, int rating, String? comment) =>
      client.rpc('rate_transport_agent', params: {
        'p_kind': kind,
        'p_source_id': sourceId,
        'p_rating': rating,
        'p_comment': comment,
      });

  Future<void> cancelBusBooking(String bookingId) =>
      client.rpc('cancel_transport_booking', params: {'p_booking_id': bookingId});

  // Équipe -------------------------------------------------------------------------
  Future<List<Map<String, dynamic>>> pendingAgents() async => _list(await client.rpc('admin_pending_transport_agents'));

  Future<void> reviewAgent(String applicationId, bool approve, String? reason) =>
      client.rpc('admin_review_transport_agent', params: {
        'p_application_id': applicationId,
        'p_approve': approve,
        'p_reason': reason,
      });

  Future<List<Map<String, dynamic>>> fares() async =>
      _list(await client.from('transport_fare_settings').select().order('kind'));

  Future<void> setFares(String kind, num base, num perKm, num perKg, num minimum) =>
      client.rpc('owner_set_transport_fares', params: {
        'p_kind': kind,
        'p_base_fee': base,
        'p_per_km_fee': perKm,
        'p_per_kg_fee': perKg,
        'p_min_fee': minimum,
      });
}
