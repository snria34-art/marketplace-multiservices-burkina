import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/repository_providers.dart';

/// Interrupteurs de fonctions fixés par le propriétaire (table feature_flags).
/// Une fonction inconnue reste activée : si la lecture échoue, l'App ne se vide pas.
class FeatureFlags {
  const FeatureFlags([this.flags = const {}]);

  final Map<String, bool> flags;

  static const allOn = FeatureFlags();

  factory FeatureFlags.fromJson(Object? raw) {
    if (raw is! Map) return allOn;
    return FeatureFlags({
      for (final e in raw.entries) e.key.toString(): e.value == true,
    });
  }

  bool isOn(String key) => flags[key] ?? true;
}

/// Relit les interrupteurs toutes les 5 minutes.
final featureFlagsProvider = StreamProvider<FeatureFlags>((ref) async* {
  final client = ref.watch(supabaseProvider);
  if (client == null) {
    yield FeatureFlags.allOn;
    return;
  }
  while (true) {
    try {
      yield FeatureFlags.fromJson(await client.rpc('get_feature_flags'));
    } catch (_) {
      yield FeatureFlags.allOn;
    }
    await Future<void>.delayed(const Duration(minutes: 5));
  }
});
