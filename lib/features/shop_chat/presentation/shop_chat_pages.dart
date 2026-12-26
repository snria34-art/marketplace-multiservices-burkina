import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/security/security_messages.dart';
import '../../ai/presentation/ai_pages.dart' show callAssistant, aiErrorMessage;
import '../../../core/theme/app_colors.dart';
import '../../../core/format/fcfa_text.dart';
import '../../../core/format/error_text.dart';
import '../../catalog/presentation/widgets/product_grid.dart' show ProductThumb;

/// Questions rapides proposées au client (comme les boutons de Pinduoduo) :
/// un appui envoie la question telle quelle à la boutique.
const kQuickShopQuestions = [
  'Cet article est-il disponible ?',
  'Quand sera-t-il expédié ?',
  'D’où part la livraison ?',
  'Puis-je payer à la livraison ?',
];

/// Message d'accueil affiché côté client. Il n'est pas envoyé : l'écran le
/// montre comme « message automatique » tant que la boutique n'a pas répondu.
const kShopWelcomeText =
    'Bonjour, merci pour votre message. La boutique répond en général en moins de 24 h. '
    'Vous pouvez choisir une question ci-dessous.';

/// Texte envoyé quand le client partage l'article dont il parle.
String shopChatProductText(String name, Object? price) =>
    'Je vous écris au sujet de cet article : $name (${fcfaText(price)}).';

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
  return friendlyError(e);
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
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final q in kQuickShopQuestions)
                  ActionChip(
                    label: Text(q, style: const TextStyle(fontSize: 12.5)),
                    onPressed: () => controller.text = q,
                  ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: controller,
              autofocus: true,
              minLines: 2,
              maxLines: 5,
              maxLength: 2000,
              decoration: const InputDecoration(hintText: 'Votre question (taille, couleur, délai…)'),
            ),
          ],
        ),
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
    if (context.mounted) {
      context.push(productId == null ? '/discussions/$id' : '/discussions/$id?produit=$productId');
    }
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
  const ShopChatPage({super.key, required this.conversationId, this.productId});

  final String conversationId;

  /// Article d'où vient le client : proposé en carte « Envoyer cet article ».
  final String? productId;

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
  Map<String, dynamic>? _product;
  bool _productSent = false;

  @override
  void initState() {
    super.initState();
    _load();
    _loadProduct();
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

  Future<void> _loadProduct() async {
    final id = widget.productId;
    final client = ref.read(supabaseProvider);
    if (id == null || client == null) return;
    try {
      final row = await client.from('products').select('id,name,price').eq('id', id).maybeSingle();
      if (mounted && row != null) setState(() => _product = Map<String, dynamic>.from(row));
    } catch (_) {
      // Carte facultative : la discussion reste utilisable sans elle.
    }
  }

  Future<void> _send([String? preset]) async {
    final text = (preset ?? _input.text).trim();
    if (text.isEmpty || _sending) return;
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    setState(() => _sending = true);
    try {
      await client.rpc('send_shop_message',
          params: {'p_conversation_id': widget.conversationId, 'p_body': text});
      if (preset == null) _input.clear();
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
    final customer = d != null && d['side'] != 'SHOP';
    final shopAnswered = messages.any((m) => m['from_shop'] == true);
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
                        itemCount: messages.length + (customer && !shopAnswered ? 1 : 0),
                        itemBuilder: (_, index) {
                          if (customer && !shopAnswered && index == 0) {
                            return const _AutoMessage(text: kShopWelcomeText);
                          }
                          final i = customer && !shopAnswered ? index - 1 : index;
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
                    if (customer && _product != null && !_productSent)
                      _ProductShareCard(
                        product: _product!,
                        busy: _sending,
                        onSend: () async {
                          await _send(shopChatProductText(
                              '${_product!['name'] ?? 'Article'}', _product!['price']));
                          if (mounted) setState(() => _productSent = true);
                        },
                      ),
                    if (customer)
                      SizedBox(
                        height: 44,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          children: [
                            for (final q in kQuickShopQuestions)
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: ActionChip(
                                  label: Text(q, style: const TextStyle(fontSize: 12.5)),
                                  onPressed: _sending ? null : () => _send(q),
                                ),
                              ),
                          ],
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

/// Bulle « message automatique » : jamais enregistrée, seulement affichée.
class _AutoMessage extends StatelessWidget {
  const _AutoMessage({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.all(10),
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.78),
        decoration: BoxDecoration(
          color: const Color(0xFFF1F1F1),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(text),
            const SizedBox(height: 4),
            const Text('Message automatique',
                style: TextStyle(fontSize: 10, color: Colors.black45)),
          ],
        ),
      ),
    );
  }
}

/// Carte « Envoyer cet article » : le client partage l'article dont il parle.
class _ProductShareCard extends StatelessWidget {
  const _ProductShareCard({required this.product, required this.busy, required this.onSend});

  final Map<String, dynamic> product;
  final bool busy;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.fromLTRB(8, 0, 8, 6),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Row(
          children: [
            ProductThumb(productId: '${product['id']}', fallback: Icons.shopping_bag_outlined, size: 48),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${product['name'] ?? 'Article'}',
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  Text(fcfaText(product['price']),
                      style: const TextStyle(color: AppColors.red, fontWeight: FontWeight.w700)),
                ],
              ),
            ),
            FilledButton(
              onPressed: busy ? null : onSend,
              child: const Text('Envoyer cet article'),
            ),
          ],
        ),
      ),
    );
  }
}
