import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_status.dart';

/// Numéro de build de cette App, fourni à la compilation
/// (`--dart-define=APP_BUILD=…`). 0 quand il est inconnu (jamais bloqué).
const int appBuildNumber = int.fromEnvironment('APP_BUILD', defaultValue: 0);

/// Page de l'App sur le Play Store.
const String playStoreUrl =
    'https://play.google.com/store/apps/details?id=com.marketplaceburkina.marketplace_multiservices_burkina';

/// Vrai quand cette version Android est trop ancienne et doit être mise à jour.
///
/// Jamais vrai hors Android, ni quand le build est inconnu (0), ni quand
/// le propriétaire n'a fixé aucun minimum (0).
bool isUpdateRequired({
  required bool isAndroid,
  required int appBuild,
  required int minAndroidBuild,
}) {
  if (!isAndroid) return false;
  if (appBuild <= 0 || minAndroidBuild <= 0) return false;
  return appBuild < minAndroidBuild;
}

bool get _runsOnAndroid =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// Écran bloquant « Mise à jour nécessaire » pour les anciennes versions Android.
class ForcedUpdateGate extends ConsumerWidget {
  const ForcedUpdateGate({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final minBuild =
        ref.watch(appStatusProvider).asData?.value.minAndroidBuild ?? 0;
    final blocked = isUpdateRequired(
      isAndroid: _runsOnAndroid,
      appBuild: appBuildNumber,
      minAndroidBuild: minBuild,
    );
    if (!blocked) return child;
    return const ForcedUpdatePage();
  }
}

class ForcedUpdatePage extends StatelessWidget {
  const ForcedUpdatePage({super.key});

  Future<void> _openStore(BuildContext context) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    var opened = false;
    try {
      opened = await launchUrl(
        Uri.parse(playStoreUrl),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      opened = false;
    }
    if (!opened) {
      messenger?.showSnackBar(const SnackBar(
        content: Text(
          'Impossible d’ouvrir le Play Store. Cherchez « Marketplace Burkina » '
          'dans le Play Store.',
        ),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.system_update_outlined, size: 64),
                const SizedBox(height: 16),
                const Text(
                  'Mise à jour nécessaire',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Cette version de l’application n’est plus prise en charge. '
                  'Installez la dernière version depuis le Play Store pour '
                  'continuer.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                FilledButton.icon(
                  onPressed: () => _openStore(context),
                  icon: const Icon(Icons.shop_outlined),
                  label: const Text('Mettre à jour'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
