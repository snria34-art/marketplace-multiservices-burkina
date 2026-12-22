import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/security/security_messages.dart';
import '../../ai/presentation/ai_pages.dart' show callAssistant, aiErrorMessage;
import '../../../core/theme/app_colors.dart';

/// Dernière question du client dans une discussion (messages qui ne sont pas
/// les nôtres), ou null s'il n'y en a pas.
String? lastCustomerQuestion(List<Map> messages) {
  for (final m in messages.reversed) {
    if (m['mine'] != true) {
      final body = '${m['body'] ?? ''}'.trim();
      if (body.isNotEmpty) return body;
    }
  }
  return null;
}

String _chatError(Object e) {
  final t = e.toString();
  if (t.contains('too_many_messages')) return 'Trop de messages en peu de temps. Réessayez plus tard.';
  if (t.contains('own_shop')) return 'C’est votre propre boutique.';
  if (t.contains('shop_unavailable')) return 'Cette boutique n’est pas disponible.';
  if (t.contains('conversation_not_found')) return 'Conversation introuvable ou accès refusé.';
  if (t.contains('agent_day_not_open')) return 'Ouvrez d’abord votre journée.';
  final security = securityErrorMessage(e);
  if (security != null) return security;
  return 'Erreur : $t';
}

/// Écrire à une boutique depuis une fiche produit ; ouvre la discussion.
Future<void> contactShop(
  BuildContext context,
  WidgetRef ref, {
  required String shopId,
  required String shopName,
  String? productId,
}) async {
  final controller = TextEditingController();
  final body = await showDialog<String>(
    context: context,
    builder: (d) => AlertDialog(
      title: Text('Écrire à $shopName'),
      content: TextField(
        controller: controller,
        autofocus: true,
        minLines: 2,
        maxLines: 5,
        maxLength: 2000,
        decoration: const InputDecoration(hintText: 'Votre question (taille, couleur, délai…)'),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d), child: const Text('Annuler')),
        FilledButton(onPressed: () => Navigator.pop(d, controller.text.trim()), child: const Text('Envoyer')),
      ],
    ),
  );
  controller.dispose();
  if (body == null || body.isEmpty || !context.mounted) return;
  final client = ref.read(supabaseProvider);
  if (client == null) return;
  try {
    final id = await client.rpc('contact_shop',
        params: {'p_shop_id': shopId, 'p_body': body, 'p_product_id': productId});
    if (context.mounted) context.push('/discussions/$id');
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_chatError(e))));
    }
  }
}

/// Liste des discussions client-boutique (côté client ou côté boutique).
class ShopConversationsPage extends ConsumerStatefulWidget {
  const ShopConversationsPage({super.key});

  @override
  ConsumerState<ShopConversationsPage> createState() => _ShopConversationsPageState();
}

class _ShopConversationsPageState extends ConsumerState<ShopConversationsPage> {
  late Future<List<Map<String, dynamic>>> _future = _load();

  Future<List<Map<String, dynamic>>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    final d = await client.rpc('my_shop_conversations');
    return [for (final c in (d is List ? d : const [])) if (c is Map) Map<String, dynamic>.from(c)];
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Discussions boutiques')),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) return Center(child: Text(_chatError(snap.error!)));
          final list = snap.data ?? const [];
          if (list.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('Aucune discussion. Depuis une fiche produit, touchez « Service » pour écrire à la boutique.',
                    textAlign: TextAlign.center),
              ),
            );
          }
          return RefreshIndicator(
            onRefresh: () async => setState(() => _future = _load()),
            child: ListView.separated(
              itemCount: list.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (_, i) {
                final c = list[i];
                final unread = int.tryParse('${c['unread']}') ?? 0;
                return ListTile(
                  leading: CircleAvatar(
                    child: Icon(c['side'] == 'SHOP' ? Icons.person_outline : Icons.storefront_outlined),
                  ),
                  title: Text('${c['title']}', style: TextStyle(
                      fontWeight: unread > 0 ? FontWeight.w800 : FontWeight.normal)),
                  subtitle: Text('${c['last_message'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: unread > 0
                      ? CircleAvatar(radius: 11, backgroundColor: AppColors.danger,
                          child: Text('$unread', style: const TextStyle(color: Colors.white, fontSize: 11)))
                      : null,
                  onTap: () async {
                    await context.push('/discussions/${c['id']}');
                    if (mounted) setState(() => _future = _load());
                  },
                );
              },
            ),
          );
        },
      ),
    );
  }
}

/// Une discussion : messages (actualisés toutes les 8 s) et envoi.
class ShopChatPage extends ConsumerStatefulWidget {
  const ShopChatPage({super.key, required this.conversationId});

  final String conversationId;

  @override
  ConsumerState<ShopChatPage> createState() => _ShopChatPageState();
}

class _ShopChatPageState extends ConsumerState<ShopChatPage> {
  Map<String, dynamic>? _data;
  Object? _error;
  final _input = TextEditingController();
  final _scroll = ScrollController();
  Timer? _timer;
  bool _sending = false;
  bool _suggesting = false;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 8), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    try {
      final d = await client.rpc('shop_conversation', params: {'p_conversation_id': widget.conversationId});
      if (!mounted) return;
      final before = (_data?['messages'] as List?)?.length ?? 0;
      setState(() {
        _data = d is Map ? Map<String, dynamic>.from(d) : null;
        _error = null;
      });
      final after = (_data?['messages'] as List?)?.length ?? 0;
      if (after != before) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _sending) return;
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    setState(() => _sending = true);
    try {
      await client.rpc('send_shop_message',
          params: {'p_conversation_id': widget.conversationId, 'p_body': text});
      _input.clear();
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_chatError(e))));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// L'IA propose une réponse que la boutique relit, corrige et envoie
  /// elle-même : rien n'est envoyé automatiquement.
  Future<void> _suggest(String? shopName) async {
    final messages = (_data?['messages'] as List? ?? const []).whereType<Map>().toList();
    final question = lastCustomerQuestion(messages);
    if (question == null || _suggesting) return;
    setState(() => _suggesting = true);
    try {
      final r = await callAssistant(ref, 'seller_reply',
          payload: {'question': question, 'product_name': shopName ?? ''});
      final reply = '${r['reply'] ?? ''}'.trim();
      if (mounted && reply.isNotEmpty) {
        _input.text = reply;
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Suggestion prête : relisez-la, complétez les [crochets], puis envoyez.')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(aiErrorMessage(e))));
      }
    } finally {
      if (mounted) setState(() => _suggesting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    final messages = (d?['messages'] as List? ?? const []).whereType<Map>().toList();
    final title = d == null
        ? 'Discussion'
        : d['side'] == 'SHOP'
            ? '${d['customer_name'] ?? 'Client'} · ${d['shop_name']}'
            : '${d['shop_name']}';
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: _error != null && d == null
          ? Center(child: Text(_chatError(_error!)))
          : d == null
              ? const Center(child: CircularProgressIndicator())
              : Column(
                  children: [
                    Expanded(
                      child: ListView.builder(
                        controller: _scroll,
                        padding: const EdgeInsets.all(12),
                        itemCount: messages.length,
                        itemBuilder: (_, i) {
                          final m = messages[i];
                          final mine = m['mine'] == true;
                          final time = DateTime.tryParse('${m['created_at']}')?.toLocal();
                          return Align(
                            alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                            child: Container(
                              margin: const EdgeInsets.symmetric(vertical: 4),
                              padding: const EdgeInsets.all(10),
                              constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.78),
                              decoration: BoxDecoration(
                                color: mine ? AppColors.greenSoft : const Color(0xFFF1F1F1),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (!mine)
                                    Text('${m['author']}',
                                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                                  Text('${m['body'] ?? ''}'),
                                  if (time != null)
                                    Text(
                                      '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}',
                                      style: const TextStyle(fontSize: 10, color: Colors.black45),
                                    ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    if (d['side'] == 'SHOP')
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: TextButton.icon(
                            onPressed: _suggesting ? null : () => _suggest(d['shop_name']?.toString()),
                            icon: _suggesting
                                ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                                : const Icon(Icons.auto_awesome, size: 16),
                            label: const Text('Suggérer une réponse (IA)'),
                          ),
                        ),
                      ),
                    SafeArea(
                      top: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                        child: Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _input,
                                minLines: 1,
                                maxLines: 4,
                                maxLength: 2000,
                                decoration: const InputDecoration(
                                  hintText: 'Votre message',
                                  counterText: '',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                            ),
                            IconButton(
                              onPressed: _sending ? null : _send,
                              icon: const Icon(Icons.send),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
    );
  }
}
