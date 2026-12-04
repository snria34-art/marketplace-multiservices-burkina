import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/repository_providers.dart';

/// Messages clairs pour les erreurs des assistants IA.
String aiErrorMessage(Object error) {
  final t = error.toString();
  if (t.contains('ai_quota_exceeded')) return 'Limite d’utilisation du jour atteinte : réessayez demain.';
  if (t.contains('ai_not_configured')) return 'Assistant indisponible : la clé OpenAI n’est pas réglée.';
  if (t.contains('seller_required')) return 'Réservé aux vendeurs.';
  if (t.contains('admin_required')) return 'Réservé à l’administration.';
  if (t.contains('invalid_session') || t.contains('authentication_required')) return 'Connectez-vous pour utiliser l’assistant.';
  return 'L’assistant n’a pas pu répondre. Réessayez.';
}

/// Appelle la fonction serveur « ai-assistant ».
Future<Map<String, dynamic>> callAssistant(
  WidgetRef ref,
  String mode, {
  List<Map<String, String>>? messages,
  Map<String, dynamic>? payload,
}) async {
  final client = ref.read(supabaseProvider);
  if (client == null) throw StateError('invalid_session');
  final response = await client.functions.invoke('ai-assistant', body: {
    'mode': mode,
    if (messages != null) 'messages': messages,
    if (payload != null) 'payload': payload,
  });
  final data = response.data;
  if (data is Map && data['error'] != null) throw StateError('${data['error']}');
  return data is Map ? Map<String, dynamic>.from(data) : <String, dynamic>{};
}

String _fcfa(Object? v) {
  final s = (num.tryParse('$v') ?? 0).round().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(' ');
    b.write(s[i]);
  }
  return '$b FCFA';
}

// ===========================================================================
// Awa, l'assistante d'achat (clients)
// ===========================================================================
class ShoppingAssistantPage extends ConsumerStatefulWidget {
  const ShoppingAssistantPage({super.key});

  @override
  ConsumerState<ShoppingAssistantPage> createState() => _ShoppingAssistantPageState();
}

class _ChatItem {
  _ChatItem(this.role, this.text, {this.products = const [], this.suggestions = const []});
  final String role;
  final String text;
  final List<Map<String, dynamic>> products;
  final List<String> suggestions;
}

class _ShoppingAssistantPageState extends ConsumerState<ShoppingAssistantPage> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final List<_ChatItem> _items = [
    _ChatItem('assistant',
        'Bonjour, je suis Awa 👋 Dites-moi ce que vous cherchez (« riz 25 kg pas cher », « cadeau pour maman »…) '
        'ou posez une question sur la livraison, le paiement ou un retour.',
        suggestions: const ['Je cherche du riz', 'Comment payer à la livraison ?', 'Comment retourner un produit ?']),
  ];
  bool _busy = false;

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _send([String? preset]) async {
    final text = (preset ?? _input.text).trim();
    if (text.isEmpty || _busy) return;
    _input.clear();
    setState(() {
      _items.add(_ChatItem('user', text));
      _busy = true;
    });
    _scrollDown();
    try {
      final history = [
        for (final i in _items.skip(1).toList().reversed.take(8).toList().reversed) {'role': i.role, 'content': i.text},
      ];
      final r = await callAssistant(ref, 'shopping', messages: history);
      if (!mounted) return;
      setState(() => _items.add(_ChatItem(
            'assistant',
            '${r['reply'] ?? ''}',
            products: [for (final p in (r['products'] as List? ?? const [])) if (p is Map) Map<String, dynamic>.from(p)],
            suggestions: [for (final s in (r['suggestions'] as List? ?? const [])) '$s'],
          )));
    } catch (e) {
      if (mounted) setState(() => _items.add(_ChatItem('assistant', aiErrorMessage(e))));
    } finally {
      if (mounted) setState(() => _busy = false);
      _scrollDown();
    }
  }

  void _scrollDown() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Row(children: [
          CircleAvatar(radius: 16, backgroundColor: Color(0xFFE5322D), child: Text('A', style: TextStyle(color: Colors.white))),
          SizedBox(width: 8),
          Text('Awa · assistante'),
        ]),
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              controller: _scroll,
              padding: const EdgeInsets.all(12),
              children: [
                for (final item in _items) ...[
                  Align(
                    alignment: item.role == 'user' ? Alignment.centerRight : Alignment.centerLeft,
                    child: Container(
                      constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.8),
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: item.role == 'user' ? const Color(0xFFE5322D) : Colors.white,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(item.text,
                          style: TextStyle(color: item.role == 'user' ? Colors.white : Colors.black87, fontSize: 15)),
                    ),
                  ),
                  for (final p in item.products)
                    Card(
                      margin: const EdgeInsets.only(left: 8, right: 40, bottom: 4),
                      child: ListTile(
                        dense: true,
                        leading: const Icon(Icons.shopping_bag_outlined),
                        title: Text('${p['name']}', maxLines: 2, overflow: TextOverflow.ellipsis),
                        subtitle: Text(_fcfa(p['price']),
                            style: const TextStyle(color: Color(0xFFE5322D), fontWeight: FontWeight.w700)),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => context.push('/product/${p['id']}'),
                      ),
                    ),
                  if (item.role == 'assistant' && item.suggestions.isNotEmpty && item == _items.last)
                    Wrap(
                      spacing: 6,
                      children: [
                        for (final s in item.suggestions) ActionChip(label: Text(s), onPressed: () => _send(s)),
                      ],
                    ),
                ],
                if (_busy)
                  const Padding(
                    padding: EdgeInsets.all(8),
                    child: Row(children: [
                      SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                      SizedBox(width: 8),
                      Text('Awa réfléchit…'),
                    ]),
                  ),
              ],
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
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _send(),
                      maxLength: 500,
                      decoration: const InputDecoration(
                        hintText: 'Écrivez à Awa…',
                        counterText: '',
                        isDense: true,
                      ),
                    ),
                  ),
                  IconButton.filled(onPressed: _busy ? null : _send, icon: const Icon(Icons.send)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ===========================================================================
// Assistante des vendeurs : description, réponse aux clients, conseils
// ===========================================================================
class SellerAiPage extends ConsumerStatefulWidget {
  const SellerAiPage({super.key});

  @override
  ConsumerState<SellerAiPage> createState() => _SellerAiPageState();
}

class _SellerAiPageState extends ConsumerState<SellerAiPage> {
  final _name = TextEditingController();
  final _details = TextEditingController();
  final _price = TextEditingController();
  final _question = TextEditingController();
  final _product = TextEditingController();
  String? _result;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_name, _details, _price, _question, _product]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _run(String mode, Map<String, dynamic> payload) async {
    setState(() {
      _busy = true;
      _result = null;
    });
    try {
      final r = await callAssistant(ref, mode, payload: payload);
      if (!mounted) return;
      setState(() {
        if (mode == 'seller_description') {
          final highlights = [for (final h in (r['highlights'] as List? ?? const [])) '• $h'].join('\n');
          final keywords = [for (final k in (r['keywords'] as List? ?? const [])) '$k'].join(', ');
          _result = '${r['title']}\n\n${r['description']}\n\n$highlights\n\nMots-clés : $keywords';
        } else {
          _result = '${r['reply'] ?? ''}';
        }
      });
    } catch (e) {
      if (mounted) setState(() => _result = aiErrorMessage(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Assistante IA vendeur'),
          bottom: const TabBar(tabs: [Tab(text: 'Description'), Tab(text: 'Répondre'), Tab(text: 'Conseils')]),
        ),
        body: Column(
          children: [
            Expanded(
              child: TabBarView(
                children: [
                  ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      const Text('Donnez le nom et quelques détails : l’assistante rédige un titre et une description '
                          'qui donnent envie d’acheter.', style: TextStyle(color: Colors.black54)),
                      TextField(controller: _name, decoration: const InputDecoration(labelText: 'Nom du produit')),
                      TextField(
                          controller: _price,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Prix (FCFA, facultatif)')),
                      TextField(
                          controller: _details,
                          maxLines: 3,
                          decoration: const InputDecoration(labelText: 'Détails', hintText: 'Taille, matière, origine, usage…')),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: _busy
                            ? null
                            : () => _run('seller_description',
                                {'name': _name.text, 'details': _details.text, 'price': _price.text}),
                        icon: const Icon(Icons.auto_awesome),
                        label: const Text('Rédiger'),
                      ),
                    ],
                  ),
                  ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      const Text('Collez la question d’un client : l’assistante propose une réponse polie à vérifier.',
                          style: TextStyle(color: Colors.black54)),
                      TextField(controller: _product, decoration: const InputDecoration(labelText: 'Produit concerné')),
                      TextField(
                          controller: _question,
                          maxLines: 3,
                          decoration: const InputDecoration(labelText: 'Question du client')),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: _busy
                            ? null
                            : () => _run('seller_reply', {'question': _question.text, 'product_name': _product.text}),
                        icon: const Icon(Icons.auto_awesome),
                        label: const Text('Proposer une réponse'),
                      ),
                    ],
                  ),
                  ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      const Text('L’assistante lit votre tableau de bord et vous donne des conseils pour vendre plus.',
                          style: TextStyle(color: Colors.black54)),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: _busy ? null : () => _run('seller_coach', const {}),
                        icon: const Icon(Icons.tips_and_updates_outlined),
                        label: const Text('Mes conseils'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (_busy) const LinearProgressIndicator(),
            if (_result != null)
              Container(
                constraints: const BoxConstraints(maxHeight: 300),
                width: double.infinity,
                color: const Color(0xFFFFF8E1),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SelectableText(_result!),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: _result!));
                            ScaffoldMessenger.of(context)
                                .showSnackBar(const SnackBar(content: Text('Texte copié : collez-le où vous voulez.')));
                          },
                          icon: const Icon(Icons.copy),
                          label: const Text('Copier'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Admin : point de la journée par l'assistante.
Future<void> showAdminDailySummary(BuildContext context, WidgetRef ref) async {
  showDialog<void>(
    context: context,
    builder: (d) => FutureBuilder<Map<String, dynamic>>(
      future: callAssistant(ref, 'admin_summary'),
      builder: (context, snap) => AlertDialog(
        title: const Text('Point du jour (IA)'),
        content: snap.connectionState == ConnectionState.waiting
            ? const SizedBox(height: 80, child: Center(child: CircularProgressIndicator()))
            : SingleChildScrollView(
                child: SelectableText(snap.hasError ? aiErrorMessage(snap.error!) : '${snap.data?['reply'] ?? ''}'),
              ),
        actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('Fermer'))],
      ),
    ),
  );
}
