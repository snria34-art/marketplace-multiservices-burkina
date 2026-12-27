import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../providers/repository_providers.dart';
import '../theme/app_colors.dart';

/// État de secours de l'App, fixé par le propriétaire.
class AppStatus {
  const AppStatus({
    this.maintenance = false,
    this.checkoutPaused = false,
    this.message = '',
    this.minAndroidBuild = 0,
  });

  final bool maintenance;
  final bool checkoutPaused;
  final String message;

  /// Plus petit numéro de build Android encore accepté (0 = aucun blocage).
  final int minAndroidBuild;

  static const normal = AppStatus();

  factory AppStatus.fromJson(Object? raw) {
    if (raw is! Map) return normal;
    return AppStatus(
      maintenance: raw['maintenance'] == true,
      checkoutPaused: raw['checkout_paused'] == true,
      message: raw['message']?.toString() ?? '',
      minAndroidBuild: _readBuild(raw['min_android_build']),
    );
  }

  static int _readBuild(Object? value) {
    final n = value is num ? value.toInt() : int.tryParse('${value ?? ''}');
    if (n == null || n < 0) return 0;
    return n;
  }

  /// Texte de la bannière, ou null quand tout est normal.
  String? get bannerText {
    if (!maintenance && !checkoutPaused) return null;
    final base = maintenance
        ? 'Maintenance en cours : certaines fonctions peuvent être indisponibles.'
        : 'Les nouvelles commandes sont temporairement suspendues.';
    return message.trim().isEmpty ? base : '$base ${message.trim()}';
  }
}

/// Relit l'état toutes les 60 s ; en cas d'erreur réseau, l'App reste normale.
final appStatusProvider = StreamProvider<AppStatus>((ref) async* {
  final client = ref.watch(supabaseProvider);
  if (client == null) {
    yield AppStatus.normal;
    return;
  }
  while (true) {
    try {
      yield AppStatus.fromJson(await client.rpc('get_app_status'));
    } catch (_) {
      yield AppStatus.normal;
    }
    await Future<void>.delayed(const Duration(seconds: 60));
  }
});

/// Bannière orange en haut de chaque écran quand l'App est en mode de secours.
class AppStatusBanner extends ConsumerWidget {
  const AppStatusBanner({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = ref.watch(appStatusProvider).asData?.value.bannerText;
    if (text == null) return child;
    return Column(
      children: [
        Material(
          color: AppColors.yellowSoft,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                children: [
                  const Icon(Icons.warning_amber_rounded, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(text, style: const TextStyle(fontSize: 12)),
                  ),
                ],
              ),
            ),
          ),
        ),
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeTop: true,
            child: child,
          ),
        ),
      ],
    );
  }
}
