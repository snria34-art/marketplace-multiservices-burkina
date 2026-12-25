import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/format/error_text.dart';

const disputeStatusLabels = {
  'OPEN': 'Ouvert',
  'UNDER_REVIEW': 'En examen',
  'RESOLVED': 'Résolu',
  'REJECTED': 'Rejeté',
  'CLOSED': 'Clos',
};

/// Délai laissé à la boutique pour répondre à un litige.
const disputeResponseHours = 72;

/// Texte du délai de réponse, ou null quand le litige est clos ou la date inconnue.
String? disputeDeadlineLabel(Object? status, Object? createdAt, DateTime now) {
  if (status != 'OPEN' && status != 'UNDER_REVIEW') return null;
  final created = DateTime.tryParse('$createdAt');
  if (created == null) return null;
  final due = created.add(const Duration(hours: disputeResponseHours));
  final left = due.difference(now);
  if (left.isNegative) return 'Délai de réponse dépassé';
  if (left.inHours >= 24) return 'Répondre sous ${left.inDays} j ${left.inHours % 24} h';
  if (left.inHours >= 1) return 'Répondre sous ${left.inHours} h';
  return 'Répondre sous ${left.inMinutes} min';
}

/// Fil d'un litige (client ou boutique) : messages de chacun et de l'administration.
class DisputeThreadPage extends ConsumerStatefulWidget {
  const DisputeThreadPage({super.key, required this.disputeId});

  final String disputeId;

  @override
  ConsumerState<DisputeThreadPage> createState() => _DisputeThreadPageState();
}

class _DisputeThreadPageState extends ConsumerState<DisputeThreadPage> {
  late Future<(Map<String, dynamic>, List<Map<String, dynamic>>)> _future = _load();
  final _input = TextEditingController();
  bool _sending = false;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<(Map<String, dynamic>, List<Map<String, dynamic>>)> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) throw StateError('Connexion requise.');
    final d = await client
        .from('disputes')
        .select('id,order_id,opened_by,against_user_id,reason,status,resolution,created_at,resolved_at')
        .eq('id', widget.disputeId)
        .single();
    final msgs = await client
        .from('dispute_messages')
        .select('id,sender_id,body,created_at')
        .eq('dispute_id', widget.disputeId)
        .order('created_at', ascending: true);
    return (
      Map<String, dynamic>.from(d),
      [for (final m in msgs as List) Map<String, dynamic>.from(m as Map)],
    );
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    final client = ref.read(supabaseProvider);
    final user = client?.auth.currentUser;
    if (text.isEmpty || client == null || user == null) return;
    setState(() => _sending = true);
    try {
      await client.from('dispute_messages').insert({
        'dispute_id': widget.disputeId,
        'sender_id': user.id,
        'body': text,
      });
      if (!mounted) return;
      _input.clear();
      setState(() => _future = _load());
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Envoi impossible. ${friendlyError(e)}')));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = ref.read(supabaseProvider)?.auth.currentUser?.id;
    return Scaffold(
      appBar: AppBar(title: const Text('Litige')),
      body: FutureBuilder<(Map<String, dynamic>, List<Map<String, dynamic>>)>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(child: Text('Litige introuvable ou accès refusé.',
                textAlign: TextAlign.center));
          }
          final (d, msgs) = snap.data!;
          final open = d['status'] == 'OPEN' || d['status'] == 'UNDER_REVIEW';
          String author(Map<String, dynamic> m) {
            if (m['sender_id'] == me) return 'Vous';
            if (m['sender_id'] == d['opened_by']) return 'Client';
            if (m['sender_id'] == d['against_user_id']) return 'Boutique';
            return 'Administration';
          }

          return Column(
            children: [
              Card(
                margin: const EdgeInsets.all(12),
                child: ListTile(
                  leading: const Icon(Icons.gavel_outlined),
                  title: Text('${d['reason']}'),
                  subtitle: Text('${disputeStatusLabels[d['status']] ?? d['status']}'
                      '${disputeDeadlineLabel(d['status'], d['created_at'], DateTime.now()) == null ? '' : '\n${disputeDeadlineLabel(d['status'], d['created_at'], DateTime.now())}'}'
                      '${d['resolution'] == null ? '' : '\nDécision : ${d['resolution']}'}'),
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  children: [
                    if (msgs.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('Aucun message. Expliquez la situation pour aider l’administration.'),
                      ),
                    for (final m in msgs)
                      Align(
                        alignment: m['sender_id'] == me ? Alignment.centerRight : Alignment.centerLeft,
                        child: Container(
                          margin: const EdgeInsets.symmetric(vertical: 4),
                          padding: const EdgeInsets.all(10),
                          constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.8),
                          decoration: BoxDecoration(
                            color: author(m) == 'Administration'
                                ? AppColors.yellowSoft
                                : m['sender_id'] == me
                                    ? AppColors.greenSoft
                                    : const Color(0xFFF1F1F1),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(author(m), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                              Text('${m['body'] ?? ''}'),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (open)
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

/// Litiges visant ma boutique (après mise en examen par l'administration).
class SellerDisputesPage extends ConsumerWidget {
  const SellerDisputesPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final client = ref.read(supabaseProvider);
    final user = client?.auth.currentUser;
    return Scaffold(
      appBar: AppBar(title: const Text('Litiges')),
      body: client == null || user == null
          ? const Center(child: Text('Connexion requise.'))
          : FutureBuilder<List<dynamic>>(
              future: client
                  .from('disputes')
                  .select('id,reason,status,created_at')
                  .eq('against_user_id', user.id)
                  .order('created_at', ascending: false),
              builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                final list = snap.data ?? const [];
                if (list.isEmpty) return const Center(child: Text('Aucun litige.'));
                return ListView(
                  children: [
                    for (final d in list.whereType<Map>())
                      ListTile(
                        leading: const Icon(Icons.gavel_outlined),
                        title: Text('${d['reason']}'),
                        subtitle: Text(disputeStatusLabels[d['status']] ?? '${d['status']}'
                            '${disputeDeadlineLabel(d['status'], d['created_at'], DateTime.now()) == null ? '' : ' · ${disputeDeadlineLabel(d['status'], d['created_at'], DateTime.now())}'}'),
                        onTap: () => context.push('/litiges/${d['id']}'),
                      ),
                  ],
                );
              },
            ),
    );
  }
}
