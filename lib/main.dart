import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'core/auth/auth_recovery_state.dart';
import 'core/config/supabase_config.dart';
import 'core/diagnostics/error_reporter.dart';
import 'core/notifications/push_notification_service.dart';
import 'core/providers/repository_providers.dart';
import 'core/widgets/startup_error_app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  _installErrorHandlers();

  // L'App ne doit jamais se fermer au démarrage : toute erreur d'initialisation
  // affiche un écran explicite avec un bouton Réessayer.
  if (!SupabaseConfig.isConfigured) {
    runApp(const StartupErrorApp(
      message: 'L’application a été compilée sans la configuration du serveur '
          '(SUPABASE_URL et SUPABASE_PUBLISHABLE_KEY). Recompilez-la avec '
          '--dart-define (voir config/prod.example.json).',
      canRetry: false,
    ));
    return;
  }

  try {
    final client = await SupabaseConfig.initialize();
    AuthRecoveryState.attach(client);

    runApp(
      ProviderScope(
        overrides: [supabaseProvider.overrideWithValue(client)],
        child: const MarketplaceApp(),
      ),
    );

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (client != null) {
        unawaited(
          PushNotificationService.instance.initialize(client).catchError(
                (Object error, StackTrace stack) => _report(error, stack),
              ),
        );
      }
    });
  } catch (error, stack) {
    _report(error, stack);
    runApp(StartupErrorApp(
      message: 'Démarrage impossible. Vérifiez votre connexion puis réessayez.',
      details: kDebugMode ? '$error' : null,
      canRetry: true,
      onRetry: main,
    ));
  }
}

/// Toute erreur non prévue est journalisée au lieu de fermer l'App.
void _installErrorHandlers() {
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    _report(details.exception, details.stack);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    _report(error, stack);
    return true; // erreur traitée : l'App continue
  };
  // En production, un widget en erreur affiche un petit message au lieu d'un
  // écran gris ou rouge.
  if (kReleaseMode) {
    ErrorWidget.builder = (details) => const Material(
          color: Colors.transparent,
          child: Center(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Cet élément n’a pas pu s’afficher.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.black54),
              ),
            ),
          ),
        );
  }
}

void _report(Object error, StackTrace? stack) {
  // Point unique pour brancher plus tard un service de rapport de plantage.
  debugPrint('Erreur non gérée : $error');
  unawaited(reportClientError(error, stack));
  if (kDebugMode && stack != null) debugPrintStack(stackTrace: stack);
}
