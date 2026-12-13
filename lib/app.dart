import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/routing/app_router.dart';
import 'core/security/personal_code.dart';
import 'core/status/app_status.dart';

class MarketplaceApp extends ConsumerWidget {
  const MarketplaceApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(appRouterProvider);

    return MaterialApp.router(
      title: 'Marketplace Multiservices Burkina',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: Colors.green,
        scaffoldBackgroundColor: const Color(0xFFF7F8FA),
        inputDecorationTheme: const InputDecorationTheme(
          border: OutlineInputBorder(),
        ),
        cardTheme: const CardThemeData(
          margin: EdgeInsets.zero,
        ),
      ),
      routerConfig: router,
      // Comptes professionnels : code personnel à chaque ouverture.
      // Pont Material : les paquets externes qui utilisent encore
      // package:flutter/material.dart reçoivent le même thème. Outil
      // temporaire voulu : à retirer quand go_router, flutter_map… auront
      // migré vers material_ui.
      // ignore: deprecated_member_use
      builder: (context, child) => MaterialUiCompatibilityBridge(
        child: PersonalCodeGate(
          child: AppStatusBanner(child: child ?? const SizedBox.shrink()),
        ),
      ),
    );
  }
}
