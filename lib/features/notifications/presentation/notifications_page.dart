import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/navigation/app_navigation.dart' show notificationRoute;
import '../../../core/providers/repository_providers.dart';
import '../../messaging/presentation/inbox.dart';
import '../../../core/widgets/app_back_button.dart';
import '../../../core/format/error_text.dart';

class NotificationsPage extends ConsumerStatefulWidget {
  const NotificationsPage({super.key, this.category});

  /// Fil officiel de la boîte « Messages » (promo, orders…) ; null = tout.
  final String? category;

  @override
  ConsumerState<NotificationsPage> createState() =>
      _NotificationsPageState();
}

class _NotificationsPageState
    extends ConsumerState<NotificationsPage> {
  late Future<List<Map<String, dynamic>>> _future;
  // Client gardé dès l'ouverture : `ref` n'est plus utilisable pendant la
  // fermeture de l'écran (dispose, ou mise à jour temps réel qui arrive à ce
  // moment-là), ce qui faisait planter l'App.
  SupabaseClient? _client;
  RealtimeChannel? _notificationsChannel;

  @override
  void initState() {
    super.initState();
    _client = ref.read(supabaseProvider);
    _future = _load();
    _startRealtime();
  }

  void _startRealtime() {
    final client = _client;
    final user = client?.auth.currentUser;
    if (client == null || user == null) return;

    try {
      _notificationsChannel = client
          .channel('notifications-${user.id}')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'notifications',
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'user_id',
              value: user.id,
            ),
            callback: (_) {
              if (!mounted) return;
              setState(() => _future = _load());
            },
          )
          .subscribe();
    } catch (_) {
      // The user can still refresh notifications manually if Realtime setup
      // fails; initialization must not break the screen.
      _notificationsChannel = null;
    }
  }

  Future<void> _removeChannelSafely(
    SupabaseClient client,
    RealtimeChannel channel,
  ) async {
    try {
      await client.removeChannel(channel);
    } catch (_) {
      // Channel cleanup is best-effort during navigation/disposal.
    }
  }

  @override
  void dispose() {
    final client = _client;
    final channel = _notificationsChannel;
    _notificationsChannel = null;
    if (client != null && channel != null) {
      unawaited(_removeChannelSafely(client, channel));
    }
    super.dispose();
  }


  Future<List<Map<String, dynamic>>> _load() async {
    final client = _client;
    final user = client?.auth.currentUser;

    if (client == null || user == null) return const [];

    final rows = await client
        .from('notifications')
        .select('id,type,title,body,data,read_at,created_at')
        .eq('user_id', user.id)
        .order('created_at', ascending: false)
        .limit(100);

    final all = orderStepsInOrder((rows as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList());
    final category = widget.category;
    if (inboxCategoryByKey(category) == null) return all;
    return all.where((n) {
      final data = n['data'] is Map
          ? Map<String, dynamic>.from(n['data'] as Map)
          : <String, dynamic>{};
      return notificationCategory('${n['type'] ?? ''}', data) == category;
    }).toList();
  }

  Future<void> _markRead(String id) async {
    final client = ref.read(supabaseProvider);
    final user = client?.auth.currentUser;

    if (client == null || user == null) return;

    try {
      await client
          .from('notifications')
          .update({'read_at': DateTime.now().toUtc().toIso8601String()})
          .eq('id', id)
          .eq('user_id', user.id);

      if (!mounted) return;
      setState(() => _future = _load());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Lecture de la notification impossible. ${friendlyError(error)}')),
      );
    }
  }



  static String _when(Object? value) {
    final date = DateTime.tryParse(value?.toString() ?? '')?.toLocal();
    if (date == null) return '';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(date.day)}/${two(date.month)}/${date.year} à '
        '${two(date.hour)} h ${two(date.minute)}';
  }

  Future<void> _open(Map<String, dynamic> item) async {
    if (item['read_at'] == null) {
      await _markRead(item['id'].toString());
    }
    if (!mounted) return;
    // Même choix que les notifications du téléphone : les types connus
    // seulement de la notification du téléphone s'ouvrent aussi ici.
    final data = item['data'] is Map
        ? Map<String, dynamic>.from(item['data'] as Map)
        : <String, dynamic>{};
    final route = notificationRouteFor(item) ??
        notificationRoute({...data, 'type': item['type']?.toString() ?? ''});
    // « /notifications » : on y est déjà, rien à ouvrir.
    if (route != '/notifications') context.push(route);
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(supabaseProvider)?.auth.currentUser == null) {
      return const SignInRequiredScaffold(
        title: 'Notifications',
        message: 'Connectez-vous pour voir vos notifications.',
      );
    }

    return Scaffold(
      appBar: AppBar(
        leading: const AppBackButton(),
        title: Text(inboxCategoryByKey(widget.category)?.title ?? 'Notifications'),
        actions: [
          IconButton(
            onPressed: () => context.push('/notifications/preferences'),
            icon: const Icon(Icons.tune_outlined),
            tooltip: 'Préférences',
          ),
          IconButton(
            onPressed: () => setState(() => _future = _load()),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }

          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Impossible de charger les notifications.'),
                    const SizedBox(height: 8),
                    FilledButton(
                      onPressed: () => setState(() => _future = _load()),
                      child: const Text('Réessayer'),
                    ),
                  ],
                ),
              ),
            );
          }

          final items =
              snapshot.data ?? const <Map<String, dynamic>>[];

          if (items.isEmpty) {
            return const Center(
              child: Text('Aucune notification.'),
            );
          }

          return ListView.separated(
            padding: const EdgeInsets.all(12),
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (_, index) {
              final item = items[index];
              final unread = item['read_at'] == null;

              return Card(
                child: ListTile(
                  leading: CircleAvatar(
                    child: Icon(
                      unread
                          ? Icons.notifications_active_outlined
                          : Icons.notifications_none_outlined,
                    ),
                  ),
                  title: Text(
                    item['title']?.toString() ?? 'Notification',
                    style: TextStyle(
                      fontWeight:
                          unread ? FontWeight.w700 : FontWeight.w400,
                    ),
                  ),
                  subtitle: Text(
                    '${item['body']?.toString() ?? ''}\n${_when(item['created_at'])}',
                  ),
                  onTap: () => _open(item),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

/// Rang de chaque étape d'une commande, de la création à la livraison.
const _orderStepRank = {
  'order_created': 1,
  'delivery_update': 2,
  'order_paid': 3,
  'order_confirmed': 4,
  'order_preparing': 5,
  'order_ready': 6,
  'order_in_transit': 7,
  'order_delivered': 8,
};

/// Rang d'une notification ; pour le colis, selon son état réel.
num _stepRank(String type, Map<String, dynamic> n) {
  if (type == 'delivery_update') {
    final data = n['data'];
    final status = data is Map ? data['status']?.toString() : null;
    switch (status) {
      case 'READY_FOR_PICKUP':
        return 6;
      case 'ASSIGNED':
      case 'ACCEPTED':
      case 'PICKED_UP':
        return 6.5;
      case 'IN_TRANSIT':
        return 7;
      case 'DELIVERED':
        return 8;
      case 'RETURNED':
      case 'DAMAGED':
      case 'LOST':
      case 'CANCELLED':
        return 99;
    }
  }
  return _orderStepRank[type] ?? 99;
}

/// Remet les notifications d'une même commande dans l'ordre des étapes
/// (créée, colis enregistré, confirmée… livrée), la commande la plus récente
/// en haut. Les autres notifications gardent leur place, de la plus récente à
/// la plus ancienne. [items] arrive de la plus récente à la plus ancienne.
List<Map<String, dynamic>> orderStepsInOrder(List<Map<String, dynamic>> items) {
  DateTime at(Map<String, dynamic> n) =>
      DateTime.tryParse('${n['created_at']}') ?? DateTime(1970);
  String? orderOf(Map<String, dynamic> n) {
    final data = n['data'];
    final id = data is Map ? data['order_id']?.toString() : null;
    return (id == null || id.isEmpty) ? null : id;
  }

  final type = <Map<String, dynamic>, String>{
    for (final n in items) n: n['type']?.toString() ?? '',
  };
  // Le colis est enregistré dans la même opération que la commande : on le
  // rattache à la notification de commande la plus proche dans le temps.
  final keys = <Map<String, dynamic>, String?>{};
  for (final n in items) {
    var key = orderOf(n);
    if (key == null && type[n] == 'delivery_update') {
      Duration? best;
      for (final o in items) {
        final id = orderOf(o);
        if (id == null || !_orderStepRank.containsKey(type[o])) continue;
        final gap = at(o).difference(at(n)).abs();
        if (gap <= const Duration(minutes: 2) && (best == null || gap < best)) {
          best = gap;
          key = id;
        }
      }
    }
    keys[n] = key;
  }

  final groups = <String, List<Map<String, dynamic>>>{};
  final out = <List<Map<String, dynamic>>>[];
  for (final n in items) {
    final key = keys[n];
    if (key == null) {
      out.add([n]);
    } else {
      groups.putIfAbsent(key, () {
        final g = <Map<String, dynamic>>[];
        out.add(g);
        return g;
      }).add(n);
    }
  }
  for (final g in groups.values) {
    g.sort((a, b) {
      final ra = _stepRank(type[a]!, a);
      final rb = _stepRank(type[b]!, b);
      if (ra != rb) return ra.compareTo(rb);
      final t = at(a).compareTo(at(b));
      if (t != 0) return t;
      // Même étape, même instant : la commande avant son colis.
      final ca = type[a] == 'delivery_update' ? 1 : 0;
      final cb = type[b] == 'delivery_update' ? 1 : 0;
      return ca.compareTo(cb);
    });
  }
  return [for (final g in out) ...g];
}

/// Écran à ouvrir pour une notification (null = rester ici).
const sellerOrderNotificationTypes = {
  'order_cancelled_by_customer',
  'order_cancelled_by_admin',
  'order_auto_cancelled',
  'order_confirm_reminder',
  'package_return_closed',
};

String? notificationRouteFor(Map<String, dynamic> item) {
  final type = item['type']?.toString() ?? '';
  final data = item['data'] is Map
      ? Map<String, dynamic>.from(item['data'] as Map)
      : const <String, dynamic>{};
  final orderId = data['order_id']?.toString();
  if (type == 'admin_app_errors') return '/admin/etat-app';
  if (type == 'order_expired' && orderId != null) return '/orders/$orderId';
  if (type == 'ifu_verified' || type == 'ifu_rejected') return '/seller/fiscal';
  if (type == 'admin_fraud_alert') return '/admin/securite';
  if (type == 'package_returned') return '/seller/orders';
  // Demande de retour d'un client, ou décision de l'équipe : pour la boutique.
  if (type == 'seller_return_requested' || type == 'seller_return_decided') {
    return '/seller/retours';
  }
  if (type.startsWith('admin_mission_')) return '/admin/livraisons';
  if (type.startsWith('courier_') || type == 'company_order_assigned' ||
      type == 'company_courier_invitation') {
    return '/courier';
  }
  if (type == 'company_order_update' || type == 'company_review') {
    return '/entreprise-livraison';
  }
  if (type == 'admin_delivery_company_request') {
    return '/admin/entreprises-livraison';
  }
  if (type == 'admin_delivery_issue') return '/admin/livraisons-impossibles';
  if (type == 'admin_seller_request' || type == 'admin_courier_request' ||
      type == 'admin_kyc_submitted') {
    return '/admin/partenaires';
  }
  if (type == 'rfq_new') return '/seller/devis';
  if (type == 'rfq_quote') return '/devis';
  if (type == 'rfq_awarded') return '/discussions';
  if (type == 'group_buy_seller_ready' || type == 'new_order') {
    return '/seller/orders';
  }
  // Messages adressés à la boutique : commande annulée, rappel, retour clos.
  if (sellerOrderNotificationTypes.contains(type)) return '/seller/orders';
  if (type == 'coupon_granted') return '/mes-coupons';
  if (type == 'referral_joined') return '/parrainage';
  if (type == 'low_stock') return '/seller/products';
  if (type == 'cash_session_closed') return '/caisse/rapport';
  if (type == 'support_reply' || type == 'admin_support_ticket') {
    final ticket = data['ticket_id']?.toString();
    if (ticket != null && ticket.isNotEmpty) return '/aide/$ticket';
    return type == 'admin_support_ticket' ? '/admin/support' : '/aide';
  }
  if (type == 'dispute_opened' || type == 'dispute_message') {
    final dispute = data['dispute_id']?.toString();
    if (dispute != null) return '/litiges/$dispute';
  }
  final productId = data['product_id']?.toString();
  if ((type == 'price_drop' || type == 'product_answer') &&
      productId != null &&
      productId.isNotEmpty) {
    return '/product/$productId';
  }
  if (type == 'product_question') return '/seller/questions';
  if (type == 'announcement') {
    // Le lien vient de la base : seules les pages connues sont ouvertes.
    final link = data['link']?.toString();
    const allowed = {
      '/promotions', '/top-ventes', '/group-buy', '/restaurants', '/modules',
      '/parrainage', '/mes-coupons', '/seller',
    };
    return allowed.contains(link) ? link : null;
  }
  if (type == 'shop_post') {
    return productId != null && productId.isNotEmpty
        ? '/product/$productId'
        : null;
  }
  if (type == 'ad_requested') return '/admin/publicites';
  if (type == 'ad_approved' || type == 'ad_rejected') {
    return '/seller/publicite';
  }
  if (type == 'account_deletion_requested') return '/admin/suppressions';
  if (type == 'account_deletion_refused') return '/confidentialite';
  if (type == 'shop_message') {
    final conv = data['conversation_id']?.toString();
    return conv == null ? '/discussions' : '/discussions/$conv';
  }
  if (type.startsWith('group_buy_')) return '/group-buy?onglet=mes';
  if (type.startsWith('market_agent_')) return '/agent-marche';
  if (type == 'market_list_update') return '/marche';
  if (type == 'CATALOG_MODERATION') {
    // Réponse d'un vendeur : pour l'équipe ; sinon, décision pour le vendeur.
    final action = data['action']?.toString();
    if (action == 'SELLER_RESPONSE') return '/admin/catalog-moderation';
    if (action != null && action.isNotEmpty) return '/seller/moderation';
  }
  if (type == 'sample_request') return '/seller/echantillons';
  if (type == 'sample_update') return '/mes-echantillons';
  if (orderId != null && orderId.isNotEmpty) return '/orders/$orderId';
  // Suivi d'un colis sans numéro de commande : la liste des commandes.
  if (type == 'delivery_update') return '/orders';
  return null;
}
