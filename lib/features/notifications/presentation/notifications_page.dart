import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/providers/repository_providers.dart';
import '../../messaging/presentation/inbox.dart';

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
  RealtimeChannel? _notificationsChannel;
  // Client mémorisé à l’ouverture : ref ne doit plus être lu après la fermeture de l’écran.
  SupabaseClient? _client;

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

    final all = (rows as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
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
        SnackBar(content: Text('Lecture de la notification impossible : $error')),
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
    final route = notificationRouteFor(item);
    if (route != null) context.push(route);
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(supabaseProvider)?.auth.currentUser == null) {
      return const Scaffold(
        body: Center(
          child: Text('Connectez-vous pour voir vos notifications.'),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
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

/// Écran à ouvrir pour une notification (null = rester ici).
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
  if (type == 'courier_new_mission' || type == 'company_order_assigned' ||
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
  if (type == 'coupon_granted') return '/mes-coupons';
  if (type == 'referral_joined') return '/parrainage';
  if (type == 'low_stock') return '/seller/products';
  if (type == 'cash_session_closed') return '/caisse/rapport';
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
  if (orderId != null && orderId.isNotEmpty) return '/orders/$orderId';
  return null;
}
