import 'package:material_ui/material_ui.dart';

/// Écran affiché si l'App ne peut pas démarrer (configuration absente,
/// initialisation impossible). Remplace une fermeture brutale.
class StartupErrorApp extends StatelessWidget {
  const StartupErrorApp({
    super.key,
    required this.message,
    this.details,
    this.canRetry = true,
    this.onRetry,
  });

  final String message;
  final String? details;
  final bool canRetry;
  final Future<void> Function()? onRetry;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(useMaterial3: true, colorSchemeSeed: Colors.green),
      home: Scaffold(
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.cloud_off_outlined, size: 64, color: Colors.black45),
                  const SizedBox(height: 16),
                  Text(message, textAlign: TextAlign.center, style: const TextStyle(fontSize: 16)),
                  if (details != null) ...[
                    const SizedBox(height: 8),
                    Text(details!, textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.black45, fontSize: 12)),
                  ],
                  if (canRetry && onRetry != null) ...[
                    const SizedBox(height: 20),
                    FilledButton.icon(
                      onPressed: () => onRetry!(),
                      icon: const Icon(Icons.refresh),
                      label: const Text('Réessayer'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
