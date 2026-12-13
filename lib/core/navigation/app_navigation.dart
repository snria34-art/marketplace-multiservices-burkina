import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

String? _safeNotificationId(dynamic value) {
  if (value == null) return null;
  final id = value.toString().trim();
  if (!RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(id)) return null;
  return id;
}

String notificationRoute(Map<String, dynamic> data) {
  // Notification payloads are untrusted input. Never navigate to a route
  // supplied by the payload: only construct destinations from known routes.
  final orderId = _safeNotificationId(data['order_id']);
  final deliveryOrderId = _safeNotificationId(data['delivery_order_id']);
  final type = (data['type'] ?? '').toString().toLowerCase();

  if (deliveryOrderId != null) {
    return '/delivery/$deliveryOrderId';
  }

  if (orderId != null) {
    return '/orders/$orderId';
  }

  if (type.contains('message') || type.contains('chat')) return '/messages';
  if (type.contains('promotion') || type.contains('coupon')) {
    return '/promotions';
  }
  if (type.contains('transport')) return '/transport';
  if (type.contains('mechanic') || type.contains('service')) {
    return '/services';
  }

  return '/notifications';
}

void openNotificationRoute(Map<String, dynamic> data) {
  final context = appNavigatorKey.currentContext;
  if (context == null) return;
  final route = notificationRoute(data);
  GoRouter.of(context).go(route);
}

/// Retire les messages (« Ajouté à vos favoris… ») quand une autre page s'ouvre :
/// sans cela, ils restent affichés par-dessus le nouvel écran. Feuilles et
/// boîtes de dialogue ne déclenchent rien, pour qu'un message affiché juste
/// après leur fermeture reste visible.
class SnackBarResetObserver extends NavigatorObserver {
  static bool _keepNext = false;

  /// À appeler juste avant une navigation qui doit garder le message déjà
  /// affiché (ex. « Vous êtes déconnecté. » puis retour à l'accueil).
  static void keepSnackBarsOnNextPage() => _keepNext = true;

  void _resetOnNewPage(Route<dynamic> route) {
    if (route is PopupRoute<dynamic>) return;
    if (_keepNext) {
      _keepNext = false;
      return;
    }
    // Après le rendu en cours : le Navigator notifie pendant sa construction.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = navigator?.context;
      if (context == null || !context.mounted) return;
      ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
    });
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _resetOnNewPage(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (newRoute != null) _resetOnNewPage(newRoute);
  }
}
