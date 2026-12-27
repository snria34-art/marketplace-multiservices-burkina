import 'dart:async';
import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../navigation/app_navigation.dart';

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    await Firebase.initializeApp();
  } catch (_) {}
}

class PushNotificationService {
  PushNotificationService._();

  static final PushNotificationService instance = PushNotificationService._();

  late final FirebaseMessaging _messaging;
  final FlutterLocalNotificationsPlugin _local =
      FlutterLocalNotificationsPlugin();

  SupabaseClient? _client;
  StreamSubscription<RemoteMessage>? _messageSubscription;
  StreamSubscription<RemoteMessage>? _openedSubscription;
  StreamSubscription<String>? _tokenSubscription;
  StreamSubscription<AuthState>? _authSubscription;
  String? _currentToken;
  bool _initialized = false;

  Future<void> initialize(SupabaseClient client) async {
    _client = client;

    if (_initialized) {
      if (client.auth.currentUser != null) {
        await _registerCurrentToken();
      }
      return;
    }

    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      return;
    }

    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp();
      }
    } catch (error, stackTrace) {
      // Firebase configuration is provisioned per real Firebase project.
      // Missing native files must disable push, not interrupt app startup.
      if (kDebugMode) {
        debugPrint('Firebase initialization unavailable; push is disabled: $error');
        debugPrintStack(stackTrace: stackTrace);
      }
      return;
    }

    _messaging = FirebaseMessaging.instance;
    _initialized = true;

    try {
      await _initializeLocalNotifications();
    } catch (error, stackTrace) {
      _logPushFailure('initialisation des notifications locales', error, stackTrace);
    }
    try {
      await _requestPermission();
    } catch (error, stackTrace) {
      _logPushFailure('demande de permission', error, stackTrace);
    }
    try {
      await _configureForegroundPresentation();
    } catch (error, stackTrace) {
      _logPushFailure('configuration de l’affichage', error, stackTrace);
    }

    try {
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
    } catch (error, stackTrace) {
      _logPushFailure('handler en arrière-plan', error, stackTrace);
    }

    _messageSubscription = FirebaseMessaging.onMessage.listen((message) async {
      try {
        await _showForegroundNotification(message);
      } catch (error, stackTrace) {
        _logPushFailure('notification au premier plan', error, stackTrace);
      }
    });
    _openedSubscription = FirebaseMessaging.onMessageOpenedApp.listen((message) {
      try {
        openNotificationRoute(message.data);
      } catch (error, stackTrace) {
        _logPushFailure('ouverture depuis une notification', error, stackTrace);
      }
    });
    _tokenSubscription = _messaging.onTokenRefresh.listen((token) async {
      try {
        await _registerToken(token);
      } catch (error, stackTrace) {
        if (kDebugMode) {
          debugPrint('Push token refresh registration failed: $error');
          debugPrintStack(stackTrace: stackTrace);
        }
      }
    });

    _authSubscription = client.auth.onAuthStateChange.listen((state) async {
      try {
        switch (state.event) {
        case AuthChangeEvent.initialSession:
        case AuthChangeEvent.signedIn:
        case AuthChangeEvent.tokenRefreshed:
        case AuthChangeEvent.userUpdated:
          await _registerCurrentToken();
          break;
        case AuthChangeEvent.passwordRecovery:
          break;
        // Valeur dépréciée mais encore présente dans l'énumération : le
        // switch doit rester exhaustif.
        // ignore: deprecated_member_use
        case AuthChangeEvent.userDeleted:
          // The account no longer exists; avoid an RPC with a deleted session.
          _currentToken = null;
          break;
        case AuthChangeEvent.mfaChallengeVerified:
          // MFA verification does not change push-token ownership.
          break;
        case AuthChangeEvent.signedOut:
          // Supabase emits signedOut after clearing the session. A
          // user-scoped RPC cannot be authorized from this event callback.
          // Deactivation must happen in signOutAndDeactivateCurrentDevice().
          _currentToken = null;
          break;
        }
      } catch (error, stackTrace) {
        if (kDebugMode) {
          debugPrint('Push auth-state synchronization failed: $error');
          debugPrintStack(stackTrace: stackTrace);
        }
      }
    }, onError: (Object error, StackTrace stackTrace) {
      // Supabase emits refresh/network failures on this stream. Handle them
      // explicitly so they cannot become unhandled zone exceptions.
      if (kDebugMode) {
        debugPrint('Push auth-state stream failed: $error');
        debugPrintStack(stackTrace: stackTrace);
      }
    });

    await _registerCurrentToken();

    try {
      final initial = await _messaging.getInitialMessage();
      if (initial != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          try {
            openNotificationRoute(initial.data);
          } catch (error, stackTrace) {
            _logPushFailure('ouverture de la notification initiale', error, stackTrace);
          }
        });
      }
    } catch (error, stackTrace) {
      _logPushFailure('lecture de la notification initiale', error, stackTrace);
    }
  }

  /// Délai maximal pour désactiver le token avant de déconnecter quand même.
  static const logoutCleanupTimeout = Duration(seconds: 6);

  /// Tries to deactivate this device token while the authenticated session
  /// still exists, then always signs the user out on this phone.
  ///
  /// The token cleanup is best effort (with a timeout): without network the
  /// user must still be able to log out. When the server cannot confirm the
  /// deactivation, the local push token is also deleted (best effort) so the
  /// next account gets a fresh one.
  ///
  /// All app-initiated logout actions must use this method instead of
  /// calling [SupabaseClient.auth.signOut] directly.
  Future<void> signOutAndDeactivateCurrentDevice({
    SupabaseClient? client,
  }) async {
    final activeClient = client ?? _client;
    if (activeClient == null) {
      throw StateError('Supabase n’est pas initialisé.');
    }
    _client = activeClient;

    if (activeClient.auth.currentUser != null) {
      var deactivated = false;
      try {
        deactivated = await _deactivateCurrentToken(activeClient)
            .timeout(logoutCleanupTimeout);
      } catch (error, stackTrace) {
        _logPushFailure('désactivation du token à la déconnexion', error, stackTrace);
      }
      if (!deactivated && _initialized) {
        try {
          await _messaging.deleteToken().timeout(logoutCleanupTimeout);
        } catch (error, stackTrace) {
          _logPushFailure('suppression locale du token', error, stackTrace);
        }
      }
    }

    _currentToken = null;
    try {
      await activeClient.auth.signOut();
    } catch (error, stackTrace) {
      // Sans réseau, Supabase efface la session du téléphone avant d'appeler
      // le serveur : l'utilisateur est bien déconnecté ici.
      _logPushFailure('déconnexion côté serveur', error, stackTrace);
    }
  }

  /// Vrai quand le serveur confirme que ce token n'est plus actif
  /// (ou qu'il n'y a aucun token à désactiver).
  Future<bool> _deactivateCurrentToken(SupabaseClient activeClient) async {
    var token = _currentToken;
    if (token == null && _initialized) {
      // Recover the current installation token if the auth session was
      // restored before the token-registration listener completed.
      token = await _messaging.getToken();
    }
    if (token == null || token.isEmpty) return true;
    final deactivated = await activeClient.rpc(
      'deactivate_notification_device',
      params: {'p_push_token': token},
    );
    return deactivated == true;
  }

  void _logPushFailure(
    String operation,
    Object error,
    StackTrace stackTrace,
  ) {
    if (!kDebugMode) return;
    debugPrint('Push $operation indisponible : $error');
    debugPrintStack(stackTrace: stackTrace);
  }

  Future<void> openSystemNotificationSettings() async {
    await _local
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.requestNotificationsPermission();
    await _local.openAppNotificationSettings();
  }

  Future<void> _initializeLocalNotifications() async {
    // Icône monochrome (blanche) : l'icône de l'App s'afficherait en carré blanc.
    const androidSettings =
        AndroidInitializationSettings('@drawable/ic_stat_notification');
    const iosSettings = DarwinInitializationSettings();

    await _local.initialize(
      settings: const InitializationSettings(
        android: androidSettings,
        iOS: iosSettings,
      ),
      onDidReceiveNotificationResponse: (response) {
        final raw = response.payload;
        if (raw == null || raw.isEmpty) return;
        try {
          final data = jsonDecode(raw);
          if (data is Map) {
            openNotificationRoute(
              Map<String, dynamic>.from(data),
            );
          }
        } catch (_) {}
      },
    );

    const channel = AndroidNotificationChannel(
      'marketplace_default',
      'Marketplace',
      description: 'Notifications de la marketplace',
      importance: Importance.max,
    );

    await _local
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(channel);
  }

  Future<void> _requestPermission() async {
    final settings = await _messaging.requestPermission(
      alert: true,
      badge: true,
      sound: true,
      provisional: false,
    );

    if (settings.authorizationStatus == AuthorizationStatus.denied) {
      return;
    }

    if (defaultTargetPlatform == TargetPlatform.iOS) {
      for (var i = 0; i < 5; i++) {
        final apnsToken = await _messaging.getAPNSToken();
        if (apnsToken != null) break;
        await Future<void>.delayed(const Duration(seconds: 1));
      }
    }
  }

  Future<void> _configureForegroundPresentation() {
    return _messaging.setForegroundNotificationPresentationOptions(
      alert: false,
      badge: true,
      sound: false,
    );
  }

  Future<void> _registerCurrentToken() async {
    if (!_initialized || _client?.auth.currentUser == null) return;

    try {
      final token = await _messaging.getToken();
      if (token == null || token.isEmpty) return;
      await _registerToken(token);
    } catch (error, stackTrace) {
      if (kDebugMode) {
        debugPrint('Push token registration unavailable: $error');
        debugPrintStack(stackTrace: stackTrace);
      }
    }
  }

  Future<void> _registerToken(String token) async {
    final client = _client;
    final user = client?.auth.currentUser;
    if (client == null || user == null || token.isEmpty) return;

    final platform = defaultTargetPlatform == TargetPlatform.iOS
        ? 'IOS'
        : 'ANDROID';

    await client.rpc(
      'register_notification_device',
      params: {
        'p_platform': platform,
        'p_push_token': token,
      },
    );

    _currentToken = token;
  }

  Future<void> _showForegroundNotification(RemoteMessage message) async {
    final notification = message.notification;
    if (notification == null) return;

    final data = Map<String, dynamic>.from(message.data);

    await _local.show(
      id: (message.messageId?.hashCode ?? DateTime.now().millisecondsSinceEpoch) & 0x7fffffff,
      title: notification.title ?? 'Marketplace Burkina',
      body: notification.body ?? '',
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          'marketplace_default',
          'Marketplace',
          channelDescription: 'Notifications de la marketplace',
          importance: Importance.max,
          priority: Priority.high,
          icon: '@drawable/ic_stat_notification',
        ),
        iOS: DarwinNotificationDetails(),
      ),
      payload: jsonEncode(data),
    );
  }

  Future<void> dispose() async {
    await _messageSubscription?.cancel();
    await _openedSubscription?.cancel();
    await _tokenSubscription?.cancel();
    await _authSubscription?.cancel();
  }
}
