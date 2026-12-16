import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

const _secureScreenChannel = MethodChannel('marketplace/secure_screen');

/// Bloque les captures d’écran et l’enregistrement tant que ce contenu est affiché.
///
/// Android seulement : ailleurs (web, iOS), le contenu s’affiche normalement.
class SecureScreen extends StatefulWidget {
  const SecureScreen({super.key, required this.child});

  final Widget child;

  @override
  State<SecureScreen> createState() => _SecureScreenState();
}

class _SecureScreenState extends State<SecureScreen> {
  @override
  void initState() {
    super.initState();
    unawaited(_setSecure(true));
  }

  @override
  void dispose() {
    unawaited(_setSecure(false));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

Future<void> _setSecure(bool secure) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
  try {
    await _secureScreenChannel.invokeMethod<void>('setSecure', secure);
  } catch (error) {
    debugPrint('Mode sécurisé indisponible : $error');
  }
}
