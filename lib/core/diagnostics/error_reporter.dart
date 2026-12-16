import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'data_scrubber.dart';

const _appVersion = String.fromEnvironment('APP_VERSION', defaultValue: 'dev');

/// Limite l'envoi : jamais la même erreur deux fois en 60 s, 10 par minute.
class ErrorThrottle {
  final Map<String, DateTime> _seen = {};
  final List<DateTime> _sent = [];

  bool allow(String key, DateTime now) {
    final last = _seen[key];
    if (last != null && now.difference(last) < const Duration(seconds: 60)) {
      return false;
    }
    _sent.removeWhere((t) => now.difference(t) > const Duration(minutes: 1));
    if (_sent.length >= 10) return false;
    _seen[key] = now;
    _sent.add(now);
    if (_seen.length > 50) {
      _seen.removeWhere((_, t) => now.difference(t) > const Duration(minutes: 5));
    }
    return true;
  }
}

/// Les coupures de réseau de l'utilisateur ne sont pas des bugs de l'App.
bool isNetworkNoise(Object error) {
  final text = error.toString();
  return text.contains('SocketException') ||
      text.contains('Failed host lookup') ||
      text.contains('ClientException') ||
      text.contains('Connection closed') ||
      text.contains('TimeoutException');
}

/// Texte court et sans données personnelles longues.
String errorSummary(Object error) {
  final text = scrubSensitiveText(
    error.toString().replaceAll(RegExp(r'\s+'), ' ').trim(),
  );
  return text.length > 300 ? text.substring(0, 300) : text;
}

final _throttle = ErrorThrottle();

/// Envoie l'erreur au journal du serveur (jamais d'exception en retour).
Future<void> reportClientError(Object error, StackTrace? stack,
    {String? route}) async {
  try {
    if (isNetworkNoise(error)) return;
    final message = errorSummary(error);
    if (!_throttle.allow(message, DateTime.now())) return;
    await Supabase.instance.client.rpc('log_client_error', params: {
      'p_message': message,
      'p_stack': stack == null ? null : scrubSensitiveText(stack.toString()),
      'p_route': route == null ? null : scrubSensitiveText(route),
      'p_app_version': _appVersion,
      'p_platform': defaultTargetPlatform.name,
    });
  } catch (_) {
    // Le journal ne doit jamais provoquer une nouvelle erreur.
  }
}
