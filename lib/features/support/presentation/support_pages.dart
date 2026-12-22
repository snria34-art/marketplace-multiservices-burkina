import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/theme/app_colors.dart';

const supportCategories = <String, String>{
  'COMMANDE': 'Ma commande',
  'PAIEMENT': 'Paiement',
  'LIVRAISON': 'Livraison',
  'COMPTE': 'Mon compte',
  'VENDEUR': 'Vendre sur la plateforme',
  'AUTRE': 'Autre question',
};

const supportStatusLabels = <String, String>{
  'OPEN': 'En attente de réponse',
  'ANSWERED': 'Réponse reçue',
  'CLOSED': 'Clos',
};

/// Questions fréquentes. Seulement ce que la plateforme applique réellement :
/// aucune promesse de retour ou de remboursement.
const supportFaq = <(String, String)>[
  (
    'Comment suivre ma commande ?',
    'Ouvrez « Mes commandes », choisissez la commande puis « Suivre la livraison ».',
  ),
  (
    'À quoi sert mon code de livraison ?',
    'Vous le donnez au livreur seulement quand vous avez le colis en main. Ne le communiquez jamais avant.',
  ),
  (
    'Puis-je contacter une boutique ?',
    'Oui, avec le bouton « Message » de la boutique. Les numéros de téléphone ne sont jamais échangés.',
  ),
  (
    'Comment fonctionne le paiement à la livraison ?',
    'Il est proposé pour une commande d’une seule boutique, jusqu’à un montant maximum affiché au paiement.',
  ),
  (
    'Comment devenir fournisseur ou livreur ?',
    'Ouvrez « Devenir fournisseur » dans votre compte et envoyez votre pièce d’identité et votre photo.',
  ),
];

/// Message clair pour les erreurs du centre d'aide.
String supportErrorLabel(Object error) {
  final t = error.toString();
  const known = {
    'subject_invalid': 'Le sujet doit avoir entre 3 et 120 caractères.',
    'message_invalid': 'Le message est trop court ou trop long.',
    'category_invalid': 'Choisissez un thème.',
    'too_many_open_tickets': 'Vous avez déjà 5 demandes en cours. Fermez-en une avant d’en créer une autre.',
    'ticket_closed': 'Cette demande est close.',
    'ticket_not_found': 'Demande introuvable.',
    'not_authenticated': 'Connectez-vous pour contacter le support.',
    'admin_required': 'Réservé aux administrateurs.',
  };
  for (final e in known.entries) {
    if (t.contains(e.key)) return e.value;
  }
  return 'Action impossible. Réessayez.';
}

List<Map<String, dynamic>> _rows(Object? raw) => [
      for (final x in (raw is List ? raw : const [])) if (x is Map) Map<String, dynamic>.from(x),
    ];

/// Centre d'aide : questions fréquentes et demandes au support.
class HelpPage extends ConsumerStatefulWidget {
  const HelpPage({super.key});

  @override
  ConsumerState<HelpPage> createState() => _HelpPageState();
}

class _HelpPageState extends ConsumerState<HelpPage> {
  late Future<List<Map<String, dynamic>>> _future = _load();

  Future<List<Map<String, dynamic>>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null || client.auth.currentUser == null) return const [];
    return _rows(await client.rpc('my_support_tickets'));
  }

  Future<void> _newTicket() async {
    final client = ref.read(supabaseProvider);
    if (client == null || client.auth.currentUser == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Connectez-vous pour contacter le support.')),
      );
      return;
    }
    final subject = TextEditingController();
    final body = TextEditingController();
    var category = 'COMMANDE';
    final send = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Nouvelle demande'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: category,
                  items: [
                    for (final e in supportCategories.entries)
                      DropdownMenuItem(value: e.key, child: Text(e.value)),
                  ],
                  onChanged: (v) => setLocal(() => category = v ?? category),
                  decoration: const InputDecoration(labelText: 'Thème'),
                ),
                TextField(
                  controller: subject,
                  maxLength: 120,
                  decoration: const InputDecoration(labelText: 'Sujet'),
                ),
                TextField(
                  controller: body,
                  minLines: 3,
                  maxLines: 6,
                  decoration: const InputDecoration(labelText: 'Votre message', border: OutlineInputBorder()),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Envoyer')),
          ],
        ),
      ),
    );
    final s = subject.text;
    final b = body.text;
    subject.dispose();
    body.dispose();
    if (send != true || !mounted) return;
    try {
      await client.rpc('open_support_ticket', params: {'p_subject': s, 'p_category': category, 'p_body': b});
      if (!mounted) return;
      setState(() => _future = _load());
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Demande envoyée.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(supportErrorLabel(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Aide et support')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _newTicket,
        icon: const Icon(Icons.support_agent),
        label: const Text('Contacter le support'),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 90),
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text('Questions fréquentes', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          ),
          for (final q in supportFaq)
            ExpansionTile(
              title: Text(q.$1),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              children: [Text(q.$2)],
            ),
          const Divider(),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Text('Mes demandes', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          ),
          FutureBuilder<List<Map<String, dynamic>>>(
            future: _future,
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()));
              }
              final list = snap.data ?? const [];
              if (list.isEmpty) return const ListTile(title: Text('Aucune demande.'));
              return Column(
                children: [
                  for (final t in list)
                    ListTile(
                      leading: const Icon(Icons.chat_outlined),
                      title: Text('${t['subject']}'),
                      subtitle: Text('${supportCategories[t['category']] ?? t['category']} · '
                          '${supportStatusLabels[t['status']] ?? t['status']}'),
                      onTap: () async {
                        await context.push('/aide/${t['id']}');
                        if (mounted) setState(() => _future = _load());
                      },
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

/// Fil d'une demande d'assistance (client ou administrateur).
class SupportThreadPage extends ConsumerStatefulWidget {
  const SupportThreadPage({super.key, required this.ticketId});

  final String ticketId;

  @override
  ConsumerState<SupportThreadPage> createState() => _SupportThreadPageState();
}

class _SupportThreadPageState extends ConsumerState<SupportThreadPage> {
  late Future<Map<String, dynamic>> _future = _load();
  final _input = TextEditingController();
  bool _sending = false;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<Map<String, dynamic>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) throw StateError('Connexion requise.');
    final r = await client.rpc('support_ticket_thread', params: {'p_ticket_id': widget.ticketId});
    return r is Map ? Map<String, dynamic>.from(r) : const {};
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    final client = ref.read(supabaseProvider);
    if (text.isEmpty || client == null) return;
    setState(() => _sending = true);
    try {
      await client.rpc('support_reply', params: {'p_ticket_id': widget.ticketId, 'p_body': text});
      _input.clear();
      if (mounted) setState(() => _future = _load());
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(supportErrorLabel(e))));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _close() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    try {
      await client.rpc('close_support_ticket', params: {'p_ticket_id': widget.ticketId});
      if (mounted) setState(() => _future = _load());
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(supportErrorLabel(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Demande d’aide')),
      body: FutureBuilder<Map<String, dynamic>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) return Center(child: Text(supportErrorLabel(snap.error!)));
          final data = snap.data ?? const {};
          final ticket = data['ticket'] is Map ? Map<String, dynamic>.from(data['ticket'] as Map) : const <String, dynamic>{};
          final msgs = _rows(data['messages']);
          final closed = ticket['status'] == 'CLOSED';
          return Column(
            children: [
              ListTile(
                title: Text('${ticket['subject'] ?? ''}'),
                subtitle: Text('${supportStatusLabels[ticket['status']] ?? ticket['status']}'),
                trailing: closed ? null : TextButton(onPressed: _close, child: const Text('Clore')),
              ),
              const Divider(height: 1),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(12),
                  children: [
                    for (final m in msgs)
                      Align(
                        alignment: m['author'] == 'Support' ? Alignment.centerLeft : Alignment.centerRight,
                        child: Container(
                          margin: const EdgeInsets.symmetric(vertical: 4),
                          padding: const EdgeInsets.all(10),
                          constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.8),
                          decoration: BoxDecoration(
                            color: m['author'] == 'Support' ? AppColors.yellowSoft : AppColors.greenSoft,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('${m['author']}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                              Text('${m['body'] ?? ''}'),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (!closed)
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
                            decoration: const InputDecoration(
                                hintText: 'Votre message', border: OutlineInputBorder(), isDense: true),
                          ),
                        ),
                        IconButton(onPressed: _sending ? null : _send, icon: const Icon(Icons.send)),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// Administration : toutes les demandes d'assistance.
class AdminSupportPage extends ConsumerStatefulWidget {
  const AdminSupportPage({super.key});

  @override
  ConsumerState<AdminSupportPage> createState() => _AdminSupportPageState();
}

class _AdminSupportPageState extends ConsumerState<AdminSupportPage> {
  String? _status = 'OPEN';
  late Future<List<Map<String, dynamic>>> _future = _load();

  Future<List<Map<String, dynamic>>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    return _rows(await client.rpc('admin_support_tickets', params: {'p_status': _status}));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Demandes d’aide')),
      body: Column(
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(8),
            child: Row(
              children: [
                for (final s in const [('OPEN', 'À traiter'), ('ANSWERED', 'Répondues'), ('CLOSED', 'Closes'), (null, 'Toutes')])
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(s.$2),
                      selected: _status == s.$1,
                      onSelected: (_) => setState(() {
                        _status = s.$1;
                        _future = _load();
                      }),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: FutureBuilder<List<Map<String, dynamic>>>(
              future: _future,
              builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snap.hasError) return Center(child: Text(supportErrorLabel(snap.error!)));
                final list = snap.data ?? const [];
                if (list.isEmpty) return const Center(child: Text('Aucune demande.'));
                return RefreshIndicator(
                  onRefresh: () async => setState(() => _future = _load()),
                  child: ListView(
                    children: [
                      for (final t in list)
                        ListTile(
                          leading: const Icon(Icons.support_agent),
                          title: Text('${t['subject']}'),
                          subtitle: Text('${t['requester'] ?? ''} · ${supportCategories[t['category']] ?? t['category']}'),
                          trailing: Text(supportStatusLabels[t['status']] ?? '${t['status']}',
                              style: const TextStyle(fontSize: 11)),
                          onTap: () async {
                            await context.push('/aide/${t['id']}');
                            if (mounted) setState(() => _future = _load());
                          },
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
