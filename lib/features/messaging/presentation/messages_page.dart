import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'inbox.dart';
import '../../../core/providers/repository_providers.dart';
import '../../../core/security/security_messages.dart';
import '../data/messaging_repository.dart';
import '../../../core/format/error_text.dart';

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
  // Client gardé dès l'ouverture : `ref` n'est plus utilisable dans dispose().
  SupabaseClient? _client;

  @override
  void initState() {
    super.initState();
    _client = ref.read(supabaseProvider);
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
          content: Text('Conversation ouverte, mais lecture non confirmée. ${friendlyError(error)}'),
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
            'Impossible de contacter l’administration. ${friendlyError(error)}',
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

    final client = _client;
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
          ? InboxView(
              supportFuture: _future,
              onOpenSupport: _openConversation,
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
  // Évite d'envoyer deux fois le même message sur un double appui.
  bool _sending = false;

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
    if (_sending) return;
    final body = _controller.text.trim();
    if (body.isEmpty) return;

    final repo = ref.read(messagingRepositoryProvider);
    if (repo == null) return;

    setState(() => _sending = true);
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
            securityErrorMessage(error) ?? 'Envoi impossible. ${friendlyError(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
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
              // Actualisation toutes les 8 secondes : la liste reste affichée
              // (et garde sa position) pendant le rechargement.
              if (snapshot.connectionState == ConnectionState.waiting &&
                  !snapshot.hasData) {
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
                  onPressed: _sending ? null : _send,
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
