import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import '../../features/notifications/presentation/notifications_page.dart' show notificationRouteFor;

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

  // Alertes du livreur (missions, décisions de l'équipe, gains) : espace livreur.
  if (type.startsWith('courier_')) return '/courier';
  // Colis rapporté : la boutique le confirme depuis ses commandes.
  if (type == 'package_returned') return '/seller/orders';
  // Missions en retard ou pas acceptées : l'équipe les suit dans les livraisons.
  if (type.startsWith('admin_mission_')) return '/admin/livraisons';
  // Agents de transport : demandes et décisions dans l'espace transport.
  if (type == 'admin_transport_agent_request') return '/admin/partenaires';
  if (type == 'transport_agent_rejected') return '/partenaire';
  // Courses au marché : l'agent dans son espace, le client dans ses listes.
  // (Les alertes du livreur commencent par « courier_ » : espace livreur.)
  if (type.startsWith('market_agent_')) return '/agent-marche';
  if (type == 'market_list_update') return '/marche';
  if (type.startsWith('transport_agent_')) return '/agent-transport';
  // Clients : suivi de la course, du fret, du colis ou de la location.
  if (const {'ride_update', 'freight_update', 'parcel_update', 'rental_update'}.contains(type)) {
    return '/mes-transports';
  }
  if (type == 'bus_ticket') return '/transport';
  if (type == 'mechanic_quote') return '/mechanics';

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

/// Écran à ouvrir quand on touche une notification du téléphone.
/// Même choix que la liste des notifications (`notificationRouteFor`), pour que
/// la boutique arrive sur ses commandes, le client sur son litige, etc. Les
/// identifiants reçus sont filtrés avant de construire le chemin.
String pushNotificationRoute(Map<String, dynamic> data) {
  final safe = <String, dynamic>{};
  data.forEach((key, value) {
    if (key.endsWith('_id')) {
      final id = _safeNotificationId(value);
      if (id != null) safe[key] = id;
    } else if (key == 'link') {
      safe[key] = value?.toString();
    }
  });
  final type = (data['type'] ?? '').toString();
  return notificationRouteFor({'type': type, 'data': safe}) ?? notificationRoute(data);
}

void openNotificationRoute(Map<String, dynamic> data) {
  final context = appNavigatorKey.currentContext;
  if (context == null) return;
  final route = pushNotificationRoute(data);
  // « push » garde l'écran d'avant : la flèche retour ramène dans l'App.
  final router = GoRouter.of(context);
  if (route == '/' || route == '/moi') {
    router.go(route);
  } else {
    router.push(route);
  }
}
