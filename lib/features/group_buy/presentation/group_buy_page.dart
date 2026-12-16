import 'dart:async';

import 'package:material_ui/material_ui.dart';
import '../../../core/format/fcfa_text.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/repository_providers.dart';
import '../data/group_buy_repository.dart';

final groupBuyRepositoryProvider = Provider<GroupBuyRepository?>((ref) {
  final client = ref.watch(supabaseProvider);
  return client == null ? null : GroupBuyRepository(client);
});

const _red = Color(0xFFE5322D);

/// Achats groupés : ceux en cours sur la plateforme et les miens.
/// Règles : 24 h, seuls les acheteurs payés comptent, remboursement intégral
/// (validé par l'admin) si le groupe n'est pas complet.
class GroupBuyPage extends ConsumerStatefulWidget {
  const GroupBuyPage({super.key, this.initialTab = 0});

  final int initialTab;

  @override
  ConsumerState<GroupBuyPage> createState() => _GroupBuyPageState();
}

class _GroupBuyPageState extends ConsumerState<GroupBuyPage> {
  late Future<List<Map<String, dynamic>>> _open;
  late Future<List<Map<String, dynamic>>> _mine;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _reload();
    // Rafraîchit les comptes à rebours chaque minute.
    _tick = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  void _reload() {
    final repo = ref.read(groupBuyRepositoryProvider);
    _open = repo?.active() ?? Future.value(const []);
    _mine = repo?.mine() ?? Future.value(const []);
  }

  Future<void> _refresh() async {
    setState(_reload);
    await Future.wait([_open, _mine]);
  }

  bool get _signedIn => ref.read(supabaseProvider)?.auth.currentUser != null;

  void _join(Map<String, dynamic> group) {
    if (!_signedIn) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Connectez-vous pour rejoindre un achat groupé.'),
        ),
      );
      return;
    }
    final productId = group['product_id']?.toString();
    final groupId = (group['group_buy_id'] ?? group['id'])?.toString();
    if (productId == null || groupId == null) return;
    context.push(
      '/checkout-groupe/$productId?groupe=${Uri.encodeQueryComponent(groupId)}',
    );
  }

  Future<void> _invite(Map<String, dynamic> group) async {
    final name = group['product_name']?.toString() ?? 'ce produit';
    final price = group['group_price']?.toString() ?? '';
    final productId = group['product_id']?.toString() ?? '';
    final groupId = group['group_buy_id']?.toString() ?? '';
    final link = 'marketplaceburkina://product/$productId?groupe=$groupId';
    final text = 'Rejoins mon achat groupé sur Marketplace Burkina : « $name » '
        'à ${fcfaText(price)} au lieu du prix normal. Le groupe dure 24 h et seuls '
        'ceux qui paient comptent. Ouvre ce lien sur ton téléphone : $link';
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Invitation copiée : collez-la dans WhatsApp, Facebook ou un SMS.',
        ),
      ),
    );
  }

  @override
  void dispose() {
    final client = ref.read(supabaseProvider);
    final channel = _channel;
    _channel = null;
    if (client != null && channel != null) {
      unawaited(_removeChannelSafely(client, channel));
    }
    super.dispose();
  }

  Future<List<Map<String, dynamic>>> _load() {
    return ref.read(groupBuyRepositoryProvider)?.active() ??
        Future.value(const []);
  }

  String _deadlineLabel(Map<String, dynamic> group) {
    final value = DateTime.tryParse(
      group['group_deadline_at']?.toString() ?? '',
    );
    if (value == null) return '48 h à partir du premier achat confirmé';
    final remaining = value.difference(DateTime.now());
    if (remaining.isNegative) return 'Délai arrivé à échéance';
    return 'Fin dans ${remaining.inHours} h ${remaining.inMinutes.remainder(60)} min';
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      initialIndex: widget.initialTab.clamp(0, 1),
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Achats groupés'),
          bottom: const TabBar(
            indicatorColor: _red,
            labelColor: _red,
            tabs: [Tab(text: 'En cours'), Tab(text: 'Mes groupes')],
          ),
        ),
        body: TabBarView(
          children: [
            _GroupList(
              future: _open,
              onRefresh: _refresh,
              empty: 'Aucun achat groupé en cours.\n'
                  'Ouvrez un produit et appuyez sur « Achat groupé » pour en lancer un.',
              itemBuilder: (group) => _OpenGroupCard(
                group: group,
                onOpen: () {
                  final id = group['product_id']?.toString();
                  if (id != null) context.push('/product/$id');
                },
                onJoin: () => _join(group),
              ),
            ),
            _signedIn
                ? _GroupList(
                    future: _mine,
                    onRefresh: _refresh,
                    empty: 'Vous ne participez à aucun achat groupé.',
                    itemBuilder: (group) => _MyGroupCard(
                      group: group,
                      onInvite: () => _invite(group),
                      onOrder: () {
                        final id = group['order_id']?.toString();
                        if (id != null) context.push('/orders/$id');
                      },
                    ),
                  )
                : Center(
                    child: FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: _red),
                      onPressed: () => context.push('/auth'),
                      child: const Text('Se connecter'),
                    ),
                  ),
          ],
        ),
      ),
    );
  }
}

class _GroupList extends StatelessWidget {
  const _GroupList({
    required this.future,
    required this.onRefresh,
    required this.empty,
    required this.itemBuilder,
  });

  final Future<List<Map<String, dynamic>>> future;
  final Future<void> Function() onRefresh;
  final String empty;
  final Widget Function(Map<String, dynamic>) itemBuilder;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const Center(child: CircularProgressIndicator(color: _red));
        }
        if (snapshot.hasError) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text('Chargement impossible : ${snapshot.error}'),
            ),
          );
        }
        final rows = snapshot.data ?? const <Map<String, dynamic>>[];
        return RefreshIndicator(
          color: _red,
          onRefresh: onRefresh,
          child: rows.isEmpty
              ? ListView(
                  children: [
                    const SizedBox(height: 120),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 32),
                      child: Text(empty, textAlign: TextAlign.center),
                    ),
                  ],
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: rows.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (_, i) => itemBuilder(rows[i]),
                ),
        );
      },
    );
  }
}

String _remaining(Object? endsAt) {
  final end = DateTime.tryParse(endsAt?.toString() ?? '');
  if (end == null) return '';
  final left = end.difference(DateTime.now().toUtc());
  if (left.isNegative) return 'Terminé';
  final h = left.inHours;
  final m = left.inMinutes % 60;
  return h > 0 ? 'Reste $h h ${m.toString().padLeft(2, '0')}' : 'Reste $m min';
}

class _OpenGroupCard extends StatelessWidget {
  const _OpenGroupCard({
    required this.group,
    required this.onOpen,
    required this.onJoin,
  });

  final Map<String, dynamic> group;
  final VoidCallback onOpen;
  final VoidCallback onJoin;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: ListTile(
        onTap: onOpen,
        leading: const CircleAvatar(
          backgroundColor: Color(0xFFFFE9E8),
          child: Icon(Icons.groups_2, color: _red),
        ),
        title: Text(group['title']?.toString() ?? 'Achat groupé'),
        subtitle: Text(
          '${group['group_price'] == null ? '' : fcfaText(group['group_price'])} • Achat groupé en cours\n'
          '${_remaining(group['ends_at'])}',
        ),
        isThreeLine: true,
        trailing: FilledButton(
          style: FilledButton.styleFrom(backgroundColor: _red),
          onPressed: onJoin,
          child: const Text('Rejoindre'),
        ),
      ),
    );
  }
}

class _MyGroupCard extends StatelessWidget {
  const _MyGroupCard({
    required this.group,
    required this.onInvite,
    required this.onOrder,
  });

  final Map<String, dynamic> group;
  final VoidCallback onInvite;
  final VoidCallback onOrder;

  static const _groupLabels = {
    'PENDING': 'En attente de votre paiement',
    'OPEN': 'En cours',
    'SUCCESS': 'Réussi',
    'FAILED': 'Non complété',
    'CANCELLED': 'Annulé',
  };

  static const _myLabels = {
    'PENDING': 'Paiement en attente',
    'PAID': 'Payé',
    'CANCELLED': 'Paiement échoué',
    'REFUND_PENDING': 'Remboursement en cours',
  };

  @override
  Widget build(BuildContext context) {
    final status = group['status']?.toString() ?? '';
    final mine = group['my_status']?.toString() ?? '';
    final open = status == 'OPEN';
    final color = switch (status) {
      'SUCCESS' => const Color(0xFF1FA83C),
      'OPEN' => _red,
      'FAILED' || 'CANCELLED' => const Color(0xFF8C8C8C),
      _ => const Color(0xFFE08A00),
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    group['product_name']?.toString() ?? 'Produit',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                    ),
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    _groupLabels[status] ?? status,
                    style: TextStyle(color: color, fontSize: 12),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '${group['group_price'] == null ? '' : fcfaText(group['group_price'])} • ${_myLabels[mine] ?? mine}'
              '${open ? ' • ${_remaining(group['ends_at'])}' : ''}',
            ),
            if (group['started_by_me'] == true && open)
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: Text(
                  'Vous avez lancé ce groupe : partagez-le pour le compléter.',
                  style: TextStyle(fontSize: 12, color: Color(0xFF8C8C8C)),
                ),
              ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (group['order_id'] != null)
                  TextButton(
                    onPressed: onOrder,
                    child: const Text('Ma commande'),
                  ),
                if (open && mine == 'PAID')
                  FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: _red),
                    onPressed: onInvite,
                    icon: const Icon(Icons.share, size: 18),
                    label: const Text('Inviter'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
