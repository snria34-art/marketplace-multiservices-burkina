import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/repository_providers.dart';
import '../../catalog/presentation/widgets/product_grid.dart';

/// Fils officiels de la boîte « Messages » (comme Pinduoduo).
class InboxCategory {
  const InboxCategory(this.key, this.title, this.icon, this.color);
  final String key;
  final String title;
  final IconData icon;
  final Color color;
}

const inboxCategories = <InboxCategory>[
  InboxCategory('promo', 'Promotions et bons plans', Icons.local_offer, Color(0xFFF0554E)),
  InboxCategory('orders', 'Commandes et paiements', Icons.receipt_long, Color(0xFFF5A623)),
  InboxCategory('interactions', 'Avis et questions', Icons.chat_bubble, Color(0xFF1E6FD9)),
  InboxCategory('delivery', 'Livraison', Icons.local_shipping, Color(0xFF21B65A)),
  InboxCategory('seller', 'Espace vendeur', Icons.storefront, Color(0xFF7B3FE4)),
  InboxCategory('other', 'Notifications', Icons.notifications, Color(0xFF607D8B)),
];

InboxCategory? inboxCategoryByKey(String? key) {
  for (final c in inboxCategories) {
    if (c.key == key) return c;
  }
  return null;
}

/// Range une notification dans un fil officiel. « chat » = message d'une
/// boutique, déjà visible dans la liste des discussions.
String notificationCategory(String type, Map<String, dynamic> data) {
  final t = type.toLowerCase();
  bool any(List<String> keys) => keys.any(t.contains);
  if (t == 'shop_message') return 'chat';
  if (t == 'announcement' || t == 'shop_post' || t == 'price_drop' ||
      any(['coupon', 'referral', 'group_buy', 'promotion'])) {
    return 'promo';
  }
  if (t == 'product_answer' || t == 'product_question' || t.contains('review')) {
    return 'interactions';
  }
  if (any(['delivery', 'courier', 'parcel', 'shipped', 'transit', 'transport'])) {
    return 'delivery';
  }
  if (t == 'new_order' || data['seller'] == true || t.startsWith('ad_') || any(['low_stock', 'cash_session', 'payout', 'seller', 'stock'])) {
    return 'seller';
  }
  if (any(['order', 'payment', 'refund', 'dispute']) || data['order_id'] != null) {
    return 'orders';
  }
  return 'other';
}

const _weekdays = ['lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche'];

/// « 11:04 » aujourd'hui, « lundi » cette semaine, sinon « 26/11/23 ».
String formatInboxTime(DateTime? date, DateTime now) {
  if (date == null) return '';
  final d = date.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(d.year, d.month, d.day);
  final diff = today.difference(day).inDays;
  if (diff <= 0) return '${two(d.hour)}:${two(d.minute)}';
  if (diff == 1) return 'hier';
  if (diff < 7) return _weekdays[d.weekday - 1];
  return '${two(d.day)}/${two(d.month)}/${two(d.year % 100)}';
}

class _Thread {
  _Thread({
    required this.title,
    required this.subtitle,
    required this.time,
    required this.unread,
    required this.leading,
    required this.onTap,
    this.official = false,
  });
  final String title;
  final String subtitle;
  final DateTime? time;
  final int unread;
  final Widget leading;
  final VoidCallback onTap;
  final bool official;
}

/// Boîte « Messages » : fils officiels en haut, puis discussions avec les
/// boutiques et le service client. Tout reste dans l'application : aucun
/// numéro de téléphone n'est échangé.
class InboxView extends ConsumerStatefulWidget {
  const InboxView({super.key, required this.supportFuture, required this.onOpenSupport});

  final Future<List<Map<String, dynamic>>> supportFuture;
  final ValueChanged<String> onOpenSupport;

  @override
  ConsumerState<InboxView> createState() => _InboxViewState();
}

class _InboxViewState extends ConsumerState<InboxView> {
  List<Map<String, dynamic>> _notifications = const [];
  List<Map<String, dynamic>> _shopChats = const [];
  List<Map<String, dynamic>> _support = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant InboxView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.supportFuture != widget.supportFuture) _load();
  }

  Future<void> _load() async {
    final client = ref.read(supabaseProvider);
    final user = client?.auth.currentUser;
    if (client == null || user == null) return;
    try {
      final results = await Future.wait<Object?>([
        client
            .from('notifications')
            .select('id,type,title,body,data,read_at,created_at')
            .eq('user_id', user.id)
            .order('created_at', ascending: false)
            .limit(300),
        client.rpc('my_shop_conversations'),
        widget.supportFuture,
      ]);
      List<Map<String, dynamic>> maps(Object? r) =>
          [for (final x in (r is List ? r : const [])) if (x is Map) Map<String, dynamic>.from(x)];
      if (!mounted) return;
      setState(() {
        _notifications = maps(results[0]);
        _shopChats = maps(results[1]);
        _support = maps(results[2]).where((c) => c['type'] != 'SHOP').toList();
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _markAllRead() async {
    final client = ref.read(supabaseProvider);
    final user = client?.auth.currentUser;
    if (client == null || user == null) return;
    try {
      await client
          .from('notifications')
          .update({'read_at': DateTime.now().toUtc().toIso8601String()})
          .eq('user_id', user.id)
          .isFilter('read_at', null);
      await _load();
    } catch (_) {}
  }

  List<_Thread> _officialThreads() {
    final byCat = <String, List<Map<String, dynamic>>>{};
    for (final n in _notifications) {
      final data = n['data'] is Map ? Map<String, dynamic>.from(n['data'] as Map) : <String, dynamic>{};
      final cat = notificationCategory('${n['type'] ?? ''}', data);
      if (cat == 'chat') continue;
      (byCat[cat] ??= []).add(n);
    }
    final threads = <_Thread>[];
    for (final c in inboxCategories) {
      final items = byCat[c.key] ?? const [];
      // Promotions et commandes restent toujours visibles, comme Pinduoduo.
      if (items.isEmpty && c.key != 'promo' && c.key != 'orders') continue;
      final last = items.isEmpty ? null : items.first;
      threads.add(_Thread(
        title: c.title,
        subtitle: last == null
            ? (c.key == 'promo' ? 'Les bons plans arrivent ici' : 'Le suivi de vos achats arrive ici')
            : '${last['title'] ?? ''}${(last['body'] ?? '').toString().isEmpty ? '' : ' · ${last['body']}'}',
        time: DateTime.tryParse('${last?['created_at'] ?? ''}'),
        unread: items.where((n) => n['read_at'] == null).length,
        official: true,
        leading: CircleAvatar(
          radius: 27,
          backgroundColor: c.color,
          child: Icon(c.icon, color: Colors.white, size: 28),
        ),
        onTap: () async {
          await context.push('/notifications?fil=${c.key}');
          _load();
        },
      ));
    }
    return threads;
  }

  List<_Thread> _chatThreads() {
    final threads = <_Thread>[
      for (final c in _shopChats)
        _Thread(
          title: '${c['title'] ?? 'Boutique'}',
          subtitle: '${c['last_message'] ?? ''}',
          time: DateTime.tryParse('${c['last_message_at'] ?? ''}'),
          unread: int.tryParse('${c['unread']}') ?? 0,
          leading: _ShopAvatar(
            logoUrl: c['side'] == 'CUSTOMER' ? c['logo_url']?.toString() : null,
            name: '${c['title'] ?? ''}',
            isCustomer: c['side'] == 'SHOP',
          ),
          onTap: () async {
            await context.push('/discussions/${c['id']}');
            _load();
          },
        ),
      for (final c in _support)
        _Thread(
          title: c['type'] == 'ORDER' ? 'Service client · commande' : 'Service client',
          subtitle: 'Discussion avec l’équipe Marketplace Burkina',
          time: DateTime.tryParse('${c['created_at'] ?? ''}'),
          unread: 0,
          official: true,
          leading: const CircleAvatar(
            radius: 27,
            backgroundColor: Color(0xFFE5322D),
            child: Icon(Icons.support_agent, color: Colors.white, size: 28),
          ),
          onTap: () => widget.onOpenSupport('${c['id']}'),
        ),
    ];
    threads.sort((a, b) => (b.time ?? DateTime(2000)).compareTo(a.time ?? DateTime(2000)));
    return threads;
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    final now = DateTime.now();
    final official = _officialThreads();
    final chats = _chatThreads();
    final unreadNotifications = _notifications.where((n) => n['read_at'] == null).length;
    return RefreshIndicator(
      onRefresh: _load,
      child: CustomScrollView(
        slivers: [
          SliverList.list(children: [
            for (final t in official) _ThreadTile(thread: t, now: now),
          ]),
          if (unreadNotifications > 0)
            SliverToBoxAdapter(
              child: Material(
                color: Colors.white,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
                  child: Row(
                    children: [
                      const Icon(Icons.notifications_none, color: Colors.black45),
                      const SizedBox(width: 8),
                      const Expanded(child: Text('Notifications non lues', style: TextStyle(fontSize: 15))),
                      TextButton(onPressed: _markAllRead, child: const Text('Tout marquer comme lu')),
                      _Badge(unreadNotifications),
                    ],
                  ),
                ),
              ),
            ),
          const SliverToBoxAdapter(child: Divider(height: 8, thickness: 8, color: Color(0xFFF4F4F4))),
          if (chats.isEmpty)
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Aucune discussion. Sur une fiche produit, touchez « Service » pour écrire à la boutique.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.black54),
                ),
              ),
            )
          else
            SliverList.list(children: [
              for (final t in chats) _ThreadTile(thread: t, now: now),
            ]),
          const RecommendedProductsSliver(),
        ],
      ),
    );
  }
}

class _ThreadTile extends StatelessWidget {
  const _ThreadTile({required this.thread, required this.now});
  final _Thread thread;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      child: InkWell(
        onTap: thread.onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Row(
            children: [
              thread.leading,
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(thread.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                        ),
                        if (thread.official) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            decoration: BoxDecoration(
                              border: Border.all(color: const Color(0xFFE5322D)),
                              borderRadius: BorderRadius.circular(3),
                            ),
                            child: const Text('Officiel', style: TextStyle(color: Color(0xFFE5322D), fontSize: 11)),
                          ),
                        ],
                        const Spacer(),
                        Text(formatInboxTime(thread.time, now),
                            style: const TextStyle(color: Colors.black45, fontSize: 13)),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: Text(thread.subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.black54, fontSize: 15)),
                        ),
                        if (thread.unread > 0) ...[const SizedBox(width: 8), _Badge(thread.unread)],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.count);
  final int count;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 22),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(color: const Color(0xFFE5322D), borderRadius: BorderRadius.circular(11)),
      child: Text(count > 99 ? '99+' : '$count',
          textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 12)),
    );
  }
}

class _ShopAvatar extends StatelessWidget {
  const _ShopAvatar({required this.logoUrl, required this.name, required this.isCustomer});
  final String? logoUrl;
  final String name;
  final bool isCustomer;

  @override
  Widget build(BuildContext context) {
    final initial = name.trim().isEmpty ? '?' : name.trim().characters.first.toUpperCase();
    final fallback = CircleAvatar(
      radius: 27,
      backgroundColor: const Color(0xFFF1F1F1),
      child: isCustomer
          ? const Icon(Icons.person_outline, color: Color(0xFF555555))
          : Text(initial, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: Color(0xFF2F6FDB))),
    );
    final url = logoUrl;
    if (url == null || !url.startsWith('http')) return fallback;
    return ClipOval(
      child: Image.network(url, width: 54, height: 54, fit: BoxFit.cover,
          errorBuilder: (_, _, _) => fallback),
    );
  }
}
