import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/format/fcfa_text.dart';
import '../../../core/theme/app_colors.dart';
import '../../market_agents/data/market_agent_repository.dart';
import '../../market_agents/market_agent_labels.dart';
import '../../market_agents/presentation/market_dialogs.dart';
import '../../transport_agents/transport_agent_labels.dart' show transportMapLink;
import '../../common/presentation/handover_code.dart';

/// Courses du marché dans l'espace livreur : un agent d'achat appelle le
/// livreur ; il accepte ou refuse, récupère les achats et les livre.
/// Rien ne s'affiche s'il n'y a aucune course.
class CourierMarketSection extends ConsumerStatefulWidget {
  const CourierMarketSection({super.key, this.refreshTick = 0});

  /// Change quand la page livreur s'actualise : la section se recharge.
  final int refreshTick;

  @override
  ConsumerState<CourierMarketSection> createState() => _CourierMarketSectionState();
}

class _CourierMarketSectionState extends ConsumerState<CourierMarketSection> {
  late Future<List<Map<String, dynamic>>> _future = _load();

  @override
  void didUpdateWidget(covariant CourierMarketSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshTick != widget.refreshTick) _future = _load();
  }
  bool _busy = false;

  Future<List<Map<String, dynamic>>> _load() async {
    try {
      return await ref.read(marketAgentRepositoryProvider)?.courierJobs() ?? const [];
    } catch (_) {
      return const [];
    }
  }

  Future<void> _run(Future<void> Function() action, String success) async {
    setState(() => _busy = true);
    try {
      await action();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(success)));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(marketErrorMessage(error))));
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _future = _load();
        });
      }
    }
  }

  /// Achats livrés : le client donne son code à 4 chiffres.
  Future<void> _deliver(String id) async {
    final repo = ref.read(marketAgentRepositoryProvider);
    if (repo == null) return;
    final code = await askHandoverCode(context);
    if (code == null || !mounted) return;
    if (!isHandoverCode(code)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text(handoverCodeFormatError)));
      return;
    }
    await _run(() => repo.courierDeliver(id, code), 'Achats livrés.');
  }

  Widget _job(Map<String, dynamic> e) {
    final repo = ref.read(marketAgentRepositoryProvider);
    final id = '${e['id']}';
    final status = '${e['status']}';
    final courier = e['courier_status']?.toString();
    final agentPhone = e['agent_phone']?.toString();
    final customerPhone = e['customer_phone']?.toString();
    final map = transportMapLink(e['delivery_address']);
    return Card(
      color: courier == 'REQUESTED' ? AppColors.yellowSoft : null,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Course du marché • ${e['market']}', style: const TextStyle(fontWeight: FontWeight.w700)),
            Text('${marketDateText(e['market_date'])} • ${marketStatusLabel(status)}'),
            Text('Vers : ${e['address_label']}'),
            if (e['delivery_fee'] != null) Text('Livraison : ${fcfaText(e['delivery_fee'])}'),
            if (e['total_to_pay'] != null && status != 'DELIVERED')
              Text(
                'À encaisser chez le client : ${fcfaText(e['total_to_pay'])}',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('Voir la liste'),
              children: [MarketItemsList(items: e['items'])],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                if (agentPhone != null && agentPhone.isNotEmpty && status != 'DELIVERED')
                  TextButton.icon(
                    onPressed: () => launchUrl(Uri(scheme: 'tel', path: agentPhone)),
                    icon: const Icon(Icons.phone),
                    label: Text('Appeler ${e['agent_name'] ?? 'l’agent'}'),
                  ),
                if (customerPhone != null && customerPhone.isNotEmpty && status != 'DELIVERED')
                  TextButton.icon(
                    onPressed: () => launchUrl(Uri(scheme: 'tel', path: customerPhone)),
                    icon: const Icon(Icons.person),
                    label: const Text('Appeler le client'),
                  ),
                if (map != null && status != 'DELIVERED')
                  TextButton.icon(
                    onPressed: () => launchUrl(Uri.parse(map), mode: LaunchMode.externalApplication),
                    icon: const Icon(Icons.map_outlined),
                    label: const Text('Adresse'),
                  ),
                if (repo != null && courier == 'REQUESTED') ...[
                  FilledButton(
                    onPressed: _busy ? null : () => _run(() => repo.courierAnswer(id, true), 'Course acceptée.'),
                    child: const Text('Accepter'),
                  ),
                  OutlinedButton(
                    onPressed: _busy ? null : () => _run(() => repo.courierAnswer(id, false), 'Course refusée.'),
                    child: const Text('Refuser'),
                  ),
                ],
                if (repo != null)
                  for (final (next, label) in marketCourierSteps(status, courier))
                    FilledButton(
                      onPressed: _busy
                          ? null
                          : next == 'DELIVERED'
                              ? () => _deliver(id)
                              : () => _run(() => repo.courierUpdate(id, next), '$label.'),
                      child: Text(label),
                    ),
              ],
            ),
            if (courier == 'ACCEPTED' && status == 'PICKED_UP')
              const Text('À la remise, demandez au client son code à 4 chiffres.', style: TextStyle(fontSize: 12)),
            if (courier == 'ACCEPTED' && status == 'ACCEPTED')
              const Text('L’agent fait encore les achats. Il vous appellera.', style: TextStyle(fontSize: 12)),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _future,
      builder: (context, snap) {
        final jobs = snap.data ?? const [];
        if (jobs.isEmpty) return const SizedBox.shrink();
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final j in jobs) _job(j)]);
      },
    );
  }
}
