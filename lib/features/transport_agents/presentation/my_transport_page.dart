import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/format/fcfa_text.dart';
import '../data/transport_agent_repository.dart';
import '../transport_agent_labels.dart';
import '../../../core/theme/app_colors.dart';
import '../../common/presentation/handover_code.dart';

/// Côté client : mes courses de taxi, mon fret, mes colis et mes locations,
/// avec l'agent, sa position, les devis, l'annulation et la note.
class MyTransportPage extends ConsumerStatefulWidget {
  const MyTransportPage({super.key});

  @override
  ConsumerState<MyTransportPage> createState() => _MyTransportPageState();
}

class _MyTransportPageState extends ConsumerState<MyTransportPage> {
  late Future<Map<String, dynamic>> _future = _load();
  bool _busy = false;

  Future<Map<String, dynamic>> _load() async =>
      await ref.read(transportAgentRepositoryProvider)?.myActivity() ?? const <String, dynamic>{};

  Future<void> _run(Future<void> Function() action, String success) async {
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(success)));
      setState(() => _future = _load());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(transportErrorMessage(error))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _rate(String kind, String id) async {
    final repo = ref.read(transportAgentRepositoryProvider);
    if (repo == null) return;
    final result = await showDialog<(int, String)>(context: context, builder: (_) => const _RatingDialog());
    if (result == null || !mounted) return;
    await _run(() => repo.rate(kind, id, result.$1, result.$2.isEmpty ? null : result.$2), 'Merci pour votre note.');
  }

  List<Map<String, dynamic>> _list(Map<String, dynamic> data, String key) => data[key] is List
      ? (data[key] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
      : const <Map<String, dynamic>>[];

  Widget _card(String kind, Map<String, dynamic> item) {
    final repo = ref.read(transportAgentRepositoryProvider);
    final status = '${item['status']}';
    final agent = item['agent'] is Map ? Map<String, dynamic>.from(item['agent'] as Map) : null;
    final rating = agent?['rating'] is Map ? agent!['rating'] as Map : null;
    final phone = agent?['phone']?.toString();
    final map = transportMapLink(item['agent_location']);
    final quotes = _list(item, 'quotes');
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(item['from'] != null ? '${item['from']} → ${item['to']}' : '${item['to']}',
                style: const TextStyle(fontWeight: FontWeight.w700)),
            Text([
              transportStatusLabel(status),
              if (item['price'] != null) fcfaText(item['price']),
              if (item['distance_km'] != null) '${item['distance_km']} km',
              if (item['tracking_code'] != null) 'Suivi ${item['tracking_code']}',
            ].join(' • ')),
            if (agent != null)
              Text([
                '${agent['name'] ?? 'Agent'}',
                if (agent['plate_number'] != null) '${agent['plate_number']}',
                if ((int.tryParse('${rating?['count']}') ?? 0) > 0) '${rating!['average']}/5',
              ].join(' • ')),
            if (kind == 'PARCEL' && const {'READY', 'PICKED_UP', 'IN_TRANSIT'}.contains(status))
              HandoverCodeTile(
                key: ValueKey('handover-${item['id']}'),
                type: 'PARCEL',
                id: '${item['id']}',
                hint: 'Donnez ce code au destinataire : le transporteur le lui demandera à la remise du colis.',
              ),
            if (map != null)
              Text('Position vue à ${_timeText(item['agent_location'] is Map ? (item['agent_location'] as Map)['recorded_at'] : null)}',
                  style: const TextStyle(fontSize: 12)),
            for (final q in quotes)
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text('Devis : ${fcfaText(q['amount'])}'),
                subtitle: Text(() {
                  final a = q['agent'] is Map ? q['agent'] as Map : const {};
                  final r = a['rating'] is Map ? a['rating'] as Map : const {};
                  final count = int.tryParse('${r['count']}') ?? 0;
                  return '${a['name'] ?? 'Transporteur'}${count > 0 ? ' • ${r['average']}/5 ($count avis)' : ''}';
                }()),
                trailing: FilledButton(
                  onPressed: _busy || repo == null
                      ? null
                      : () => _run(() => repo.acceptFreightQuote('${q['id']}'), 'Devis accepté : le transporteur est prévenu.'),
                  child: const Text('Choisir'),
                ),
              ),
            Wrap(
              spacing: 8,
              children: [
                if (phone != null && phone.isNotEmpty && !const {'COMPLETED', 'DELIVERED', 'CANCELLED'}.contains(status))
                  OutlinedButton.icon(
                    onPressed: () => launchUrl(Uri(scheme: 'tel', path: phone)),
                    icon: const Icon(Icons.phone),
                    label: const Text('Appeler'),
                  ),
                if (map != null)
                  OutlinedButton.icon(
                    onPressed: () => launchUrl(Uri.parse(map), mode: LaunchMode.externalApplication),
                    icon: const Icon(Icons.map_outlined),
                    label: const Text('Voir où il est'),
                  ),
                if (transportCanCancel(kind, status) && repo != null)
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () async {
                            // Une seule touche ne suffit plus : le chauffeur
                            // est peut-être déjà en route.
                            final yes = await showDialog<bool>(
                              context: context,
                              builder: (d) => AlertDialog(
                                title: const Text('Annuler ?'),
                                content: const Text('Le chauffeur ou le transporteur sera prévenu de l’annulation.'),
                                actions: [
                                  TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Non')),
                                  FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Oui, annuler')),
                                ],
                              ),
                            );
                            if (yes != true || !mounted) return;
                            await _run(() => repo.cancel(kind, '${item['id']}'), 'Annulé.');
                          },
                    child: const Text('Annuler'),
                  ),
                if (transportCanRate(kind, status) && item['rated'] != true)
                  FilledButton.tonal(
                    onPressed: _busy ? null : () => _rate(kind, '${item['id']}'),
                    child: const Text('Noter'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Mes trajets et envois'),
        actions: [
          IconButton(
            onPressed: () => setState(() => _future = _load()),
            icon: const Icon(Icons.refresh),
            tooltip: 'Actualiser',
          ),
        ],
      ),
      body: FutureBuilder<Map<String, dynamic>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting && !snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) return Center(child: Text(transportErrorMessage(snapshot.error!)));
          final data = snapshot.data ?? const <String, dynamic>{};
          final sections = <(String, String, List<Map<String, dynamic>>)>[
            ('TAXI', 'Courses de taxi', _list(data, 'rides')),
            ('FREIGHT', 'Fret', _list(data, 'freight')),
            ('PARCEL', 'Colis', _list(data, 'parcels')),
            ('RENTAL', 'Locations', _list(data, 'rentals')),
          ];
          final empty = sections.every((s) => s.$3.isEmpty);
          return RefreshIndicator(
            onRefresh: () async {
              setState(() => _future = _load());
              await _future;
            },
            child: ListView(
              padding: const EdgeInsets.all(12),
              children: [
                if (empty) const Text('Aucun trajet, fret, colis ni location pour le moment.'),
                for (final (kind, title, items) in sections)
                  if (items.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.only(top: 8, bottom: 4),
                      child: Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                    ),
                    for (final item in items) _card(kind, item),
                  ],
              ],
            ),
          );
        },
      ),
    );
  }
}

String _timeText(Object? raw) {
  final d = DateTime.tryParse('$raw')?.toLocal();
  if (d == null) return '—';
  return '${d.hour.toString().padLeft(2, '0')}h${d.minute.toString().padLeft(2, '0')}';
}

class _RatingDialog extends StatefulWidget {
  const _RatingDialog();

  @override
  State<_RatingDialog> createState() => _RatingDialogState();
}

class _RatingDialogState extends State<_RatingDialog> {
  int _rating = 0;
  final _comment = TextEditingController();

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Votre note'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 1; i <= 5; i++)
                IconButton(
                  onPressed: () => setState(() => _rating = i),
                  icon: Icon(i <= _rating ? Icons.star : Icons.star_border, color: AppColors.star),
                ),
            ],
          ),
          TextField(
            controller: _comment,
            maxLength: 300,
            decoration: const InputDecoration(labelText: 'Commentaire (facultatif)'),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
        FilledButton(
          onPressed: _rating == 0 ? null : () => Navigator.pop(context, (_rating, _comment.text.trim())),
          child: const Text('Envoyer'),
        ),
      ],
    );
  }
}
