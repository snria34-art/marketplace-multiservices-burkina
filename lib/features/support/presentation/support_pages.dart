import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/format/date_text.dart';
import '../../../core/format/fcfa_text.dart';
import '../../../core/providers/repository_providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../checkout/presentation/orders_page.dart';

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

/// Raccourci en haut de l'Aide. `route` nul : ouvre une demande au support
/// (le bouton « Contacter le support » reste en bas de la page).
typedef HelpShortcut = (IconData icon, String label, String? route);

/// Raccourcis du centre d'aide, à la façon du libre-service de Pinduoduo.
/// Ils mènent aux actions qui existent déjà : la page de la commande porte
/// le remboursement, le retour et le litige (commandes livrées seulement) et
/// le suivi (ni à payer, ni annulée, ni remboursée). Chaque raccourci ouvre
/// donc une commande où son action existe : celle de l'encadré si elle
/// convient, sinon la plus récente qui convient, sinon une liste.
List<HelpShortcut> helpShortcuts(
  List<Map<String, dynamic>> orders, {
  Map<String, dynamic>? picked,
}) {
  String? pick(bool Function(String status) ok) {
    for (final o in [?picked, ...orders]) {
      final id = o['order_id']?.toString() ?? '';
      if (id.isNotEmpty && ok(o['status']?.toString().toUpperCase() ?? '')) return id;
    }
    return null;
  }

  final refundable = pick(helpCanRefund);
  final trackable = pick(helpCanTrack);
  return [
    (Icons.currency_exchange, 'Rembourser', refundable != null ? '/orders/$refundable' : '/orders?etape=review'),
    (Icons.local_shipping_outlined, 'Suivre mon colis', trackable != null ? '/delivery/$trackable' : '/orders'),
    (Icons.gavel_outlined, 'Retours et litiges', '/orders?etape=refund'),
    (Icons.receipt_long_outlined, 'Mes commandes', '/orders'),
  ];
}

/// Remboursement, retour et litige : proposés seulement sur une commande livrée.
bool helpCanRefund(String status) => status == 'DELIVERED';

/// Suivi de livraison : pas pour une commande à payer, annulée ou remboursée.
bool helpCanTrack(String status) =>
    status.isNotEmpty && !const {'PENDING_PAYMENT', 'CANCELLED', 'REFUNDED'}.contains(status);

/// Nom court d'une commande : sa référence, sinon le début de son numéro.
String helpOrderTitle(Map<String, dynamic> order) {
  final ref = order['order_ref']?.toString();
  if (ref != null && ref.isNotEmpty) return ref;
  final id = order['order_id']?.toString() ?? '';
  return 'Commande ${id.length > 8 ? id.substring(0, 8).toUpperCase() : id}';
}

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
  late final Future<List<Map<String, dynamic>>> _orders = _loadOrders();

  /// Commande choisie dans l'encadré (la plus récente par défaut).
  Map<String, dynamic>? _picked;

  Future<List<Map<String, dynamic>>> _loadOrders() async {
    final client = ref.read(supabaseProvider);
    final repo = ref.read(checkoutRepositoryProvider);
    if (client == null || client.auth.currentUser == null || repo == null) return const [];
    try {
      return await repo.orders(limit: 10);
    } catch (_) {
      return const [];
    }
  }

  Future<void> _changeOrder(List<Map<String, dynamic>> orders) async {
    final chosen = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text('Choisir une commande', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            ),
            for (final o in orders)
              ListTile(
                leading: const Icon(Icons.receipt_long_outlined),
                title: Text(helpOrderTitle(o)),
                subtitle: Text('${orderStatusLabel(o)} • ${frDateTime(o['created_at'])}'),
                trailing: Text(fcfaText(o['total'])),
                onTap: () => Navigator.pop(ctx, o),
              ),
          ],
        ),
      ),
    );
    if (chosen != null && mounted) setState(() => _picked = chosen);
  }

  void _openShortcut(HelpShortcut s) {
    final route = s.$3;
    if (route == null) {
      _newTicket();
    } else {
      context.push(route);
    }
  }

  Future<List<Map<String, dynamic>>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null || client.auth.currentUser == null) return const [];
    return _rows(await client.rpc('my_support_tickets'));
  }

  Future<void> _newTicket({Map<String, dynamic>? order}) async {
    final client = ref.read(supabaseProvider);
    if (client == null || client.auth.currentUser == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Connectez-vous pour contacter le support.')),
      );
      return;
    }
    final subject = TextEditingController(text: order == null ? '' : 'Question sur ${helpOrderTitle(order)}');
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
          FutureBuilder<List<Map<String, dynamic>>>(
            future: _orders,
            builder: (context, snap) {
              final orders = snap.data ?? const <Map<String, dynamic>>[];
              final order = _picked ?? (orders.isEmpty ? null : orders.first);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _HelpShortcutGrid(
                    shortcuts: helpShortcuts(orders, picked: _picked),
                    onTap: _openShortcut,
                  ),
                  if (order != null)
                    _OrderQuestionCard(
                      order: order,
                      canChange: orders.length > 1,
                      onChange: () => _changeOrder(orders),
                      onOpen: () => context.push('/orders/${order['order_id']}'),
                      onAsk: () => _newTicket(order: order),
                    ),
                ],
              );
            },
          ),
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

/// Rangée d'icônes en haut de l'Aide.
class _HelpShortcutGrid extends StatelessWidget {
  const _HelpShortcutGrid({required this.shortcuts, required this.onTap});

  final List<HelpShortcut> shortcuts;
  final void Function(HelpShortcut) onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 16, 8, 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final s in shortcuts)
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => onTap(s),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                  child: Column(
                    children: [
                      CircleAvatar(
                        radius: 24,
                        backgroundColor: AppColors.redSoft,
                        child: Icon(s.$1, color: AppColors.red),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        s.$2,
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Encadré « Une question sur cette commande ? ».
class _OrderQuestionCard extends StatelessWidget {
  const _OrderQuestionCard({
    required this.order,
    required this.canChange,
    required this.onChange,
    required this.onOpen,
    required this.onAsk,
  });

  final Map<String, dynamic> order;
  final bool canChange;
  final VoidCallback onChange;
  final VoidCallback onOpen;
  final VoidCallback onAsk;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      color: AppColors.yellowSoft,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Une question sur cette commande ?',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                ),
                if (canChange)
                  TextButton(onPressed: onChange, child: const Text('Changer de commande')),
              ],
            ),
            Card(
              margin: const EdgeInsets.only(top: 6, right: 6),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    InkWell(
                      onTap: onOpen,
                      child: Row(
                        children: [
                          const Icon(Icons.receipt_long_outlined, size: 32),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(helpOrderTitle(order), style: const TextStyle(fontWeight: FontWeight.w700)),
                                Text(fcfaText(order['total']), style: const TextStyle(fontWeight: FontWeight.w700)),
                                Text('${orderStatusLabel(order)} • ${frDateTime(order['created_at'])}',
                                    style: const TextStyle(color: AppColors.textMuted)),
                              ],
                            ),
                          ),
                          const Icon(Icons.chevron_right),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: onAsk,
                      icon: const Icon(Icons.support_agent),
                      label: const Text('Demander de l’aide sur cette commande'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.red,
                        side: const BorderSide(color: AppColors.red),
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
