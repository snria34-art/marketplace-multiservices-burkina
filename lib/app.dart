import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/routing/app_router.dart';
import 'core/security/personal_code.dart';
import 'core/status/app_status.dart';
import 'core/status/forced_update.dart';
import 'core/theme/app_theme.dart';

class MarketplaceApp extends ConsumerWidget {
  const MarketplaceApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(appRouterProvider);

    return MaterialApp.router(
      title: 'Marketplace Multiservices Burkina',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      routerConfig: router,
      // Comptes professionnels : code personnel à chaque ouverture.
      // Pont Material : les paquets externes qui utilisent encore
      // package:flutter/material.dart reçoivent le même thème. Outil
      // temporaire voulu : à retirer quand go_router, flutter_map… auront
      // migré vers material_ui.
      // ignore: deprecated_member_use
      builder: (context, child) => MaterialUiCompatibilityBridge(
        // Anciennes versions Android : écran « Mise à jour nécessaire ».
        child: ForcedUpdateGate(
          child: PersonalCodeGate(
            child: AppStatusBanner(child: child ?? const SizedBox.shrink()),
          ),
        ),
      ),
    );
  }
}
