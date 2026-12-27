import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:latlong2/latlong.dart';

import '../../../core/location/device_location_service.dart';
import '../../../core/providers/repository_providers.dart';
import 'courier_labels.dart';
import '../../../core/format/error_text.dart';

/// Missions disponibles : colis prêts sans livreur. Le premier qui prend la mission l'obtient.
Future<bool> showAvailableMissions(BuildContext context) async {
  final taken = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (_) => const FractionallySizedBox(
      heightFactor: 0.85,
      child: _AvailableMissions(),
    ),
  );
  return taken == true;
}

class _AvailableMissions extends ConsumerStatefulWidget {
  const _AvailableMissions();

  @override
  ConsumerState<_AvailableMissions> createState() => _AvailableMissionsState();
}

class _AvailableMissionsState extends ConsumerState<_AvailableMissions> {
  late Future<List<Map<String, dynamic>>> _future = _load();
  String? _busyId;
  LatLng? _me;

  Future<List<Map<String, dynamic>>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    final rows = await client.rpc('courier_available_packages');
    if (rows is! List) return const [];
    // Position du livreur : facultative, jamais bloquante.
    if (_me == null) {
      try {
        final p = await DeviceLocationService.current()
            .timeout(const Duration(seconds: 6));
        _me = LatLng(p.latitude, p.longitude);
      } catch (_) {}
    }
    return rows.map((r) => Map<String, dynamic>.from(r as Map)).toList();
  }

  static const _errors = {
    'courier_mission_limit_reached':
        'Vous avez déjà 3 missions en cours : terminez-en une d’abord.',
    'package_already_assigned': 'Un autre livreur vient de prendre cette mission.',
    'package_not_ready_for_assignment': 'Ce colis n’est plus disponible.',
    'courier_role_required': 'Votre compte n’est pas un compte livreur.',
  };

  Future<void> _claim(Map<String, dynamic> row) async {
    final client = ref.read(supabaseProvider);
    final id = row['package_id']?.toString();
    if (client == null || id == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Prendre cette mission ?'),
        content: Text(
          'De : ${pickupPlaceLabel(row)}\nÀ : ${deliveryPlaceLabel(row)}'
          '${wishedDeliveryLabel(row) == null ? '' : '\n${wishedDeliveryLabel(row)}'}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Retour'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Prendre'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busyId = id);
    try {
      await client.rpc('courier_claim_package', params: {'p_package_id': id});
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Mission acceptée. Allez à la boutique : le vendeur vous donnera le code de retrait.',
          ),
        ),
      );
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      final text = error.toString();
      var message = friendlyErrorWith('Impossible de prendre la mission', error);
      for (final e in _errors.entries) {
        if (text.contains(e.key)) {
          message = e.value;
          break;
        }
      }
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
      setState(() {
        _busyId = null;
        _future = _load();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        ListTile(
          title: const Text(
            'Missions disponibles',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18),
          ),
          trailing: IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: () => setState(() => _future = _load()),
          ),
        ),
        Expanded(
          child: FutureBuilder<List<Map<String, dynamic>>>(
            future: _future,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(child: Text(friendlyError(snapshot.error)));
              }
              final rows = snapshot.data ?? const <Map<String, dynamic>>[];
              if (rows.isEmpty) {
                return const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'Aucune mission pour le moment. Si vous êtes hors ligne, passez disponible dans l’espace livreur.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                );
              }
              return ListView.separated(
                padding: const EdgeInsets.all(12),
                itemCount: rows.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (_, i) {
                  final r = rows[i];
                  final busy = _busyId == r['package_id']?.toString();
                  return Card(
                    child: ListTile(
                      leading: const Icon(Icons.storefront_outlined),
                      title: Text(r['shop_name']?.toString() ?? 'Boutique'),
                      subtitle: Text(
                        '${courierGainLabel(r) == null ? '' : '${courierGainLabel(r)}\n'}'
                        '${zoneRankLabel(r['zone_rank']) == null ? '' : '${zoneRankLabel(r['zone_rank'])}\n'}'
                        'Retrait : ${pickupPlaceLabel(r)}\n'
                        'Livraison : ${deliveryPlaceLabel(r)}'
                        '${wishedDeliveryLabel(r) == null ? '' : '\n${wishedDeliveryLabel(r)}'}'
                        '${distanceFromMeLabel(_me, r) == null ? '' : '\n${distanceFromMeLabel(_me, r)}'}'
                        '${missionTripLabel(r) == null ? '' : '\n${missionTripLabel(r)}'}',
                      ),
                      isThreeLine: true,
                      trailing: busy
                          ? const SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : FilledButton(
                              onPressed: _busyId == null ? () => _claim(r) : null,
                              child: const Text('Prendre'),
                            ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}
