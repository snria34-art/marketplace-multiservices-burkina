import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../catalog/presentation/widgets/product_grid.dart';
import '../../../core/providers/repository_providers.dart';
import '../data/messaging_repository.dart';

final messagingRepositoryProvider = Provider<MessagingRepository?>((ref) {
  final client = ref.watch(supabaseProvider);
  return client == null ? null : MessagingRepository(client);
});

class MessagesPage extends ConsumerStatefulWidget {
  const MessagesPage({super.key});

  @override
  ConsumerState<MessagesPage> createState() => _MessagesPageState();
}

class _MessagesPageState extends ConsumerState<MessagesPage> {
  late Future<List<Map<String, dynamic>>> _future;
  String? _conversationId;
  RealtimeChannel? _channel;
  Timer? _poll;
  int _messageRefreshToken = 0;

  @override
  void initState() {
    super.initState();
    _future = _loadConversations();
  }

  Future<List<Map<String, dynamic>>> _loadConversations() {
    return ref.read(messagingRepositoryProvider)?.conversations() ??
        Future.value(const []);
  }

  Future<void> _openConversation(String id) async {
    final repo = ref.read(messagingRepositoryProvider);
    if (repo == null || !mounted) return;

    final previousChannel = _channel;
    _channel = null;
    _poll?.cancel();

    if (previousChannel != null) {
      await _removeChannelSafely(repo.client, previousChannel);
      if (!mounted) return;
    }

    setState(() => _conversationId = id);

    try {
      _channel = repo.client
          .channel('messages-$id')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'messages',
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'conversation_id',
              value: id,
            ),
            callback: (_) {
              if (!mounted) return;
              setState(() => _messageRefreshToken++);
            },
          )
          .subscribe();
    } catch (error) {
      _channel = null;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Actualisation instantanée indisponible : $error. Les messages seront actualisés périodiquement.',
            ),
          ),
        );
      }
    }

    _poll = Timer.periodic(
      const Duration(seconds: 8),
      (_) {
        if (mounted) setState(() => _messageRefreshToken++);
      },
    );

    try {
      await repo.markRead(id);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Conversation ouverte, mais lecture non confirmée : $error'),
        ),
      );
    }
  }

  Future<void> _closeConversation() async {
    _poll?.cancel();
    _poll = null;

    final client = ref.read(supabaseProvider);
    final channel = _channel;
    _channel = null;
    if (client != null && channel != null) {
      unawaited(_removeChannelSafely(client, channel));
    }

    if (!mounted) return;
    setState(() => _conversationId = null);
  }

  Future<void> _newSupportChat() async {
    final repo = ref.read(messagingRepositoryProvider);
    if (repo == null) return;

    try {
      final id = await repo.createSupportConversation();

      if (!mounted) return;

      setState(() => _future = _loadConversations());
      await _openConversation(id);
    } catch (error) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de contacter l’administration : ' +
                error.toString(),
          ),
        ),
      );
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
    _poll?.cancel();

    final client = ref.read(supabaseProvider);
    final channel = _channel;
    _channel = null;
    if (client != null && channel != null) {
      unawaited(_removeChannelSafely(client, channel));
    }

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final signedIn =
        ref.watch(supabaseProvider)?.auth.currentUser != null;

    if (!signedIn) {
      return Scaffold(
        appBar: AppBar(title: const Text('Messages')),
        body: Center(
          child: FilledButton(
            onPressed: () => context.push('/auth'),
            child: const Text('Se connecter'),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(
          _conversationId == null ? 'Messages' : 'Conversation',
        ),
        actions: [
          IconButton(
            onPressed: _newSupportChat,
            tooltip: 'Contacter l’administration',
            icon: const Icon(Icons.support_agent_outlined),
          ),
        ],
      ),
      body: _conversationId == null
          ? _ConversationList(
              future: _future,
              onOpen: _openConversation,
            )
          : _ConversationView(
              key: ValueKey(_conversationId),
              conversationId: _conversationId!,
              refreshToken: _messageRefreshToken,
              onBack: _closeConversation,
            ),
    );
  }
}

const _conversationLabels = {
  'GENERAL': 'Discussion',
  'ORDER': 'Commande',
  'SUPPORT': 'Service client',
  'ADMINISTRATION': 'Administration',
};

class _ConversationList extends StatelessWidget {
  const _ConversationList({
    required this.future,
    required this.onOpen,
  });

  final Future<List<Map<String, dynamic>>> future;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context) {
    Widget channel(IconData icon, Color color, String title, String subtitle,
            String route) =>
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          leading: CircleAvatar(
            radius: 26,
            backgroundColor: color,
            child: Icon(icon, color: Colors.white),
          ),
          title: Row(
            children: [
              Flexible(
                child: Text(title,
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                decoration: BoxDecoration(
                  border: Border.all(color: const Color(0xFFE5322D)),
                  borderRadius: BorderRadius.circular(3),
                ),
                child: const Text('Officiel',
                    style: TextStyle(color: Color(0xFFE5322D), fontSize: 11)),
              ),
            ],
          ),
          subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
          onTap: () => context.push(route),
        );

    return FutureBuilder<List<Map<String, dynamic>>>(
      future: future,
      builder: (context, snapshot) {
        final items = snapshot.data ?? const <Map<String, dynamic>>[];
        final loading = snapshot.connectionState == ConnectionState.waiting;

        return CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Material(
                color: Colors.white,
                child: Column(
                  children: [
                    channel(Icons.local_offer, const Color(0xFFF0554E),
                        'Bons et promotions', 'Vos réductions du moment', '/promotions'),
                    const Divider(height: 1, indent: 82),
                    channel(Icons.receipt_long, const Color(0xFFF5A623),
                        'Suivi de commandes', 'Paiements, préparations, livraisons', '/orders'),
                    const Divider(height: 1, indent: 82),
                    channel(Icons.notifications, const Color(0xFF1E6FD9),
                        'Notifications', 'Toutes vos alertes', '/notifications'),
                  ],
                ),
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 8)),
            if (loading)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                ),
              )
            else if (items.isEmpty)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(20),
                  child: Center(child: Text('Aucune conversation pour le moment.')),
                ),
              )
            else
              SliverList.separated(
                itemCount: items.length,
                separatorBuilder: (_, __) => const Divider(height: 1, indent: 82),
                itemBuilder: (_, index) {
                  final item = items[index];
                  final type = item['type']?.toString() ?? 'GENERAL';
                  return Material(
                    color: Colors.white,
                    child: ListTile(
                      contentPadding:
                          const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                      leading: const CircleAvatar(
                        radius: 26,
                        backgroundColor: Color(0xFFF1F1F1),
                        child: Icon(Icons.chat_outlined, color: Color(0xFF555555)),
                      ),
                      title: Text(_conversationLabels[type] ?? 'Conversation',
                          style: const TextStyle(fontSize: 17)),
                      subtitle: Text(
                        item['order_id'] == null
                            ? 'Conversation générale'
                            : 'Commande ${item['order_id'].toString().substring(0, 8).toUpperCase()}',
                      ),
                      onTap: () => onOpen(item['id'].toString()),
                    ),
                  );
                },
              ),
            const RecommendedProductsSliver(),
          ],
        );
      },
    );
  }
}

class _ConversationView extends ConsumerStatefulWidget {
  const _ConversationView({
    super.key,
    required this.conversationId,
    required this.refreshToken,
    required this.onBack,
  });

  final String conversationId;
  final int refreshToken;
  final VoidCallback onBack;

  @override
  ConsumerState<_ConversationView> createState() =>
      _ConversationViewState();
}

class _ConversationViewState
    extends ConsumerState<_ConversationView> {
  final _controller = TextEditingController();
  late Future<List<Map<String, dynamic>>> _messagesFuture;

  @override
  void initState() {
    super.initState();
    _messagesFuture = _load();
  }

  @override
  void didUpdateWidget(covariant _ConversationView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshToken != widget.refreshToken) {
      _messagesFuture = _load();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<List<Map<String, dynamic>>> _load() {
    return ref
            .read(messagingRepositoryProvider)
            ?.messages(widget.conversationId) ??
        Future.value(const []);
  }

  Future<void> _send() async {
    final body = _controller.text.trim();
    if (body.isEmpty) return;

    final repo = ref.read(messagingRepositoryProvider);
    if (repo == null) return;

    try {
      await repo.send(widget.conversationId, body);
      if (!mounted) return;
      _controller.clear();
      setState(() => _messagesFuture = _load());
    } catch (error) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Envoi impossible : ' + error.toString(),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final userId = ref.read(supabaseProvider)?.auth.currentUser?.id;

    return Column(
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: widget.onBack,
            icon: const Icon(Icons.arrow_back),
            label: const Text('Conversations'),
          ),
        ),
        Expanded(
          child: FutureBuilder<List<Map<String, dynamic>>>(
            future: _messagesFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(
                  child: CircularProgressIndicator(),
                );
              }
              if (snapshot.hasError) {
                return Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('Impossible de charger les messages.'),
                      const SizedBox(height: 8),
                      FilledButton(
                        onPressed: () => setState(() => _messagesFuture = _load()),
                        child: const Text('Réessayer'),
                      ),
                    ],
                  ),
                );
              }

              final messages =
                  snapshot.data ?? const <Map<String, dynamic>>[];

              return ListView.builder(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                itemCount: messages.length,
                itemBuilder: (_, index) {
                  final message = messages[index];
                  final mine = message['sender_id'] == userId;

                  return Align(
                    alignment:
                        mine ? Alignment.centerRight : Alignment.centerLeft,
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 330),
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        color: mine
                            ? Theme.of(context)
                                .colorScheme
                                .primaryContainer
                            : Theme.of(context)
                                .colorScheme
                                .surfaceContainerHighest,
                      ),
                      child: Text(
                        message['body']?.toString() ?? '',
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _controller,
                    maxLines: 3,
                    minLines: 1,
                    maxLength: 5000,
                    decoration: const InputDecoration(
                      hintText: 'Votre message…',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  onPressed: _send,
                  icon: const Icon(Icons.send_outlined),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
