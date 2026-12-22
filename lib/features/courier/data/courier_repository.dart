import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class CourierRepository {
  const CourierRepository(this.client);

  final SupabaseClient client;

  Future<List<Map<String, dynamic>>> assignments() async {
    if (client.auth.currentUser == null) return const [];

    final rows = await client.rpc('get_courier_assignments');
    if (rows is! List) return const [];

    return rows
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<void> accept(String assignmentId) async {
    await client.rpc(
      'accept_delivery_assignment',
      params: {'p_assignment_id': assignmentId},
    );
  }

  Future<void> start(String packageId) async {
    await client.rpc(
      'start_package_delivery',
      params: {'p_package_id': packageId},
    );
  }

  Future<void> uploadEvidence({
    required String packageId,
    required XFile file,
    required String evidenceType,
    bool personVisible = false,
    bool personConsent = false,
  }) async {
    final user = client.auth.currentUser;
    if (user == null) throw StateError('Authentification requise.');
    const maxBytes = 5 * 1024 * 1024;
    final fileSize = await file.length();
    if (fileSize <= 0 || fileSize > maxBytes) {
      throw StateError('La preuve doit faire au maximum 5 Mo.');
    }
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty || bytes.length > maxBytes) {
      throw StateError('La preuve doit faire au maximum 5 Mo.');
    }
    final sourceExtension = file.name.contains('.')
        ? file.name.split('.').last.toLowerCase()
        : '';
    const mimeByExtension = {
      'jpg': 'image/jpeg',
      'jpeg': 'image/jpeg',
      'png': 'image/png',
      'webp': 'image/webp',
      'heic': 'image/heic',
    };
    const extensionByMime = {
      'image/jpeg': 'jpg',
      'image/png': 'png',
      'image/webp': 'webp',
      'image/heic': 'heic',
    };
    final mime =
        file.mimeType?.toLowerCase() ?? mimeByExtension[sourceExtension];
    if (mime == null || !extensionByMime.containsKey(mime)) {
      throw StateError('Format de preuve non pris en charge.');
    }
    final extension = extensionByMime[mime]!;
    final path = '${user.id}/delivery/$packageId/${DateTime.now().microsecondsSinceEpoch}.$extension';
    await client.storage.from('order-feedback-media').uploadBinary(
      path,
      bytes,
      fileOptions: FileOptions(contentType: mime, upsert: false),
    );
    try {
      await client.rpc('attach_delivery_evidence', params: {
        'p_package_id': packageId,
        'p_storage_path': path,
        'p_media_type': mime.startsWith('video/') ? 'VIDEO' : 'IMAGE',
        'p_evidence_type': evidenceType,
        'p_duration_seconds': null,
        'p_person_visible': personVisible,
        'p_person_consent': personConsent,
      });
    } catch (_) {
      // Avoid retaining an uploaded delivery file without its database record.
      try {
        await client.storage.from('order-feedback-media').remove([path]);
      } catch (_) {
        // Preserve the original RPC error if cleanup is unavailable.
      }
      rethrow;
    }
  }

  /// true si le code est bon ; false si le code est faux.
  Future<bool> confirmPickup({
    required String packageId,
    required String pickupCode,
  }) async {
    final result = await client.rpc('confirm_package_pickup', params: {
      'p_package_id': packageId,
      'p_pickup_code': pickupCode,
    });
    // Le serveur renvoie NULL quand le code est faux (essai compté, 5 maximum).
    return result != null;
  }

  /// true si le code est bon ; false si le code est faux.
  Future<bool> confirmDelivery({
    required String packageId,
    required String deliveryCode,
  }) async {
    final result = await client.rpc('confirm_package_delivery', params: {
      'p_package_id': packageId,
      'p_delivery_code': deliveryCode,
    });
    return result != null;
  }

  /// Nom et adresse du point relais où déposer ce colis, ou null (remise au client).
  Future<Map<String, dynamic>?> relayFor(String packageId) async {
    try {
      final r = await client.rpc('courier_package_relay', params: {'p_package_id': packageId});
      return r is Map ? Map<String, dynamic>.from(r) : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> dropAtRelay(String packageId) async {
    await client.rpc('courier_drop_at_relay', params: {'p_package_id': packageId});
  }

  /// Rendre une mission acceptée avant d'avoir pris le colis à la boutique.
  Future<void> release(String assignmentId, {String? reason}) async {
    await client.rpc('courier_release_assignment', params: {
      'p_assignment_id': assignmentId,
      'p_reason': reason,
    });
  }

  /// Termine la mission quand l'équipe a demandé le retour du colis à la boutique
  /// (la photo « RETURN » doit être envoyée avant).
  Future<void> returnToShop(String packageId) async {
    await client.rpc('courier_return_to_shop', params: {'p_package_id': packageId});
  }

  /// Gains du livreur : jour, mois, à recevoir, déjà payés, dernières livraisons.
  Future<Map<String, dynamic>> earnings() async {
    final r = await client.rpc('courier_my_earnings');
    return r is Map ? Map<String, dynamic>.from(r) : const {};
  }

  /// Zone, téléphone, véhicule et numéro Mobile Money du livreur.
  Future<Map<String, dynamic>> profile() async {
    final r = await client.rpc('courier_my_profile');
    return r is Map ? Map<String, dynamic>.from(r) : const {};
  }

  Future<void> setPayout({required String provider, required String phone}) async {
    await client.rpc('courier_set_payout', params: {'p_provider': provider, 'p_phone': phone});
  }

  Future<void> updateContact({required String zone, required String phone}) async {
    await client.rpc('courier_update_contact', params: {'p_zone': zone, 'p_phone': phone});
  }

  /// Argent encaissé auprès des clients et pas encore remis à l'équipe.
  Future<Map<String, dynamic>> cashToRemit() async {
    final r = await client.rpc('courier_my_cash');
    return r is Map ? Map<String, dynamic>.from(r) : const {};
  }

  /// Nombre de téléphones où les alertes de ce compte arrivent.
  Future<int> activePushDevices() async {
    final r = await client.rpc('my_push_status');
    if (r is Map) return int.tryParse('${r['active_devices']}') ?? 0;
    return 0;
  }

  Future<void> recordLocation({
    required double latitude,
    required double longitude,
    double? accuracy,
  }) async {
    await client.rpc(
      'record_courier_location',
      params: {
        'p_latitude': latitude,
        'p_longitude': longitude,
        'p_accuracy_m': accuracy,
      },
    );
  }
}
