import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/format/error_text.dart';
import '../../../core/format/fcfa_text.dart';
import '../../../core/providers/repository_providers.dart';
import '../../../core/security/personal_code.dart';
import '../../courier/presentation/courier_labels.dart';
import '../../../core/theme/app_colors.dart';

/// Décisions possibles de l'équipe pour une livraison impossible.
const incidentResolutions = {
  'REDELIVER': 'Relivrer',
  'RETURN_TO_SHOP': 'Retour à la boutique',
  'CUSTOMER_CONTACTED': 'Client contacté',
  'CLOSED': 'Clore',
};

/// Livraisons impossibles signalées par les livreurs : à traiter par l'équipe.
class AdminDeliveryIncidentsPage extends ConsumerStatefulWidget {
  const AdminDeliveryIncidentsPage({super.key});

  @override
  ConsumerState<AdminDeliveryIncidentsPage> createState() =>
      _AdminDeliveryIncidentsPageState();
}

class _AdminDeliveryIncidentsPageState
    extends ConsumerState<AdminDeliveryIncidentsPage> {
  bool _onlyOpen = true;
  late Future<List<Map<String, dynamic>>> _future = _load();
  late Future<List<Map<String, dynamic>>> _returns = _loadReturns();
  bool _closing = false;

  /// Colis rapportés à la boutique dont la suite n'est pas encore décidée.
  Future<List<Map<String, dynamic>>> _loadReturns() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    final rows = await client.rpc('admin_returned_packages');
    return [
      if (rows is List)
        for (final r in rows)
          if (r is Map) Map<String, dynamic>.from(r),
    ];
  }

  void _reload() {
    setState(() {
      _future = _load();
      _returns = _loadReturns();
    });
  }

  Future<void> _closeReturn(Map<String, dynamic> row) async {
    if (_closing) return;
    final paid = row['paid_online'] == true;
    final yes = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Clore le retour ?'),
        content: Text(
          'Commande ${row['order_ref'] ?? ''} · ${row['shop_name'] ?? 'Boutique'}.\n'
          'La commande est annulée pour cette boutique et l’article est remis en stock. '
          '${paid ? 'Un remboursement de ${fcfaText(row['amount'])} (plus la livraison si plus rien n’est livré) est demandé pour le client.' : 'Le client n’a pas payé en ligne : rien à rembourser.'}',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Retour')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Clore le retour')),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    final confirmed = await confirmWithPersonalCode(
      context,
      ref,
      reason: 'Confirmez la clôture du retour avec votre code.',
    );
    if (!confirmed || !mounted) return;
    setState(() => _closing = true);
    try {
      await ref.read(supabaseProvider)!.rpc(
        'admin_close_returned_package',
        params: {'p_package_id': row['package_id'], 'p_decision': 'REFUND'},
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Retour clos, la boutique et le client sont prévenus.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Clôture impossible. ${friendlyError(e)}')),
      );
    } finally {
      if (mounted) {
        setState(() => _closing = false);
        _reload();
      }
    }
  }

  Widget _returnsSection() {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _returns,
      builder: (context, snapshot) {
        final rows = snapshot.data ?? const <Map<String, dynamic>>[];
        if (rows.isEmpty) return const SizedBox.shrink();
        return ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 280),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            children: [
              const Text(
                'Colis rapportés à la boutique',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
              for (final r in rows)
                Card(
                  child: ListTile(
                    title: Text('${r['order_ref'] ?? ''} · ${r['shop_name'] ?? 'Boutique'}'),
                    subtitle: Text(
                      'Colis ${shortPackageCode(r['package_id']?.toString())} · '
                      '${r['return_received_at'] != null ? 'reçu par la boutique' : 'pas encore confirmé par la boutique'}',
                    ),
                    trailing: FilledButton(
                      onPressed: _closing ? null : () => _closeReturn(r),
                      child: const Text('Clore le retour'),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Future<List<Map<String, dynamic>>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    final rows = await client
        .rpc('admin_delivery_incidents', params: {'p_only_open': _onlyOpen});
    return [
      if (rows is List)
        for (final r in rows)
          if (r is Map) Map<String, dynamic>.from(r),
    ];
  }

  Future<void> _call(String phone) async {
    final ok = await launchUrl(Uri(scheme: 'tel', path: phone));
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Impossible de lancer l’appel.')),
      );
    }
  }

  Future<void> _resolve(Map<String, dynamic> row) async {
    final note = TextEditingController();
    final choice = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Décision'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final e in incidentResolutions.entries)
              ListTile(
                title: Text(e.value),
                onTap: () => Navigator.pop(dialog, e.key),
              ),
            TextField(
              controller: note,
              maxLength: 500,
              decoration: const InputDecoration(labelText: 'Note (facultatif)'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Annuler'),
          ),
        ],
      ),
    );
    final text = note.text.trim();
    note.dispose();
    if (choice == null || !mounted) return;
    try {
      await ref.read(supabaseProvider)!.rpc(
        'admin_resolve_delivery_incident',
        params: {
          'p_id': row['id'],
          'p_resolution': choice,
          'p_note': text.isEmpty ? null : text,
        },
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Décision enregistrée, le client est prévenu.')),
      );
      setState(() => _future = _load());
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Décision impossible (déjà traitée ?).')),
      );
      setState(() => _future = _load());
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Livraisons impossibles'),
        actions: [
          TextButton(
            onPressed: () => setState(() {
              _onlyOpen = !_onlyOpen;
              _future = _load();
            }),
            child: Text(_onlyOpen ? 'Voir tout' : 'À traiter'),
          ),
        ],
      ),
      body: Column(
        children: [
          _returnsSection(),
          Expanded(child: _incidentsList()),
        ],
      ),
    );
  }

  Widget _incidentsList() {
    return FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: TextButton(
                onPressed: () => setState(() => _future = _load()),
                child: const Text('Chargement impossible. Réessayer'),
              ),
            );
          }
          final rows = snapshot.data ?? const [];
          if (rows.isEmpty) {
            return const Center(child: Text('Rien à traiter.'));
          }
          return RefreshIndicator(
            onRefresh: () async => _reload(),
            child: ListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: rows.length,
              itemBuilder: (_, i) {
                final r = rows[i];
                final open = r['resolution'] == null;
                final courierPhone = r['courier_phone']?.toString() ?? '';
                final clientPhone = r['recipient_phone']?.toString() ?? '';
                return Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          deliveryIssueReasons[r['reason']] ?? '${r['reason']}',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: open ? AppColors.red : null,
                          ),
                        ),
                        Text(
                          '${r['shop_name'] ?? 'Boutique'} · colis ${shortPackageCode(r['package_id']?.toString())} · ${courierDate(r['created_at'])}',
                        ),
                        if ((r['note']?.toString() ?? '').isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text('Livreur : ${r['note']}'),
                          ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          children: [
                            if (courierPhone.isNotEmpty)
                              OutlinedButton.icon(
                                onPressed: () => _call(courierPhone),
                                icon: const Icon(Icons.call, size: 18),
                                label: Text('Livreur ${r['courier_name'] ?? ''}'),
                              ),
                            if (clientPhone.isNotEmpty)
                              OutlinedButton.icon(
                                onPressed: () => _call(clientPhone),
                                icon: const Icon(Icons.call, size: 18),
                                label: Text('Client ${r['recipient_name'] ?? ''}'),
                              ),
                            if (r['order_id'] != null)
                              TextButton(
                                onPressed: () =>
                                    context.push('/admin/livraisons'),
                                child: const Text('Réaffecter un livreur'),
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        if (open)
                          FilledButton(
                            onPressed: () => _resolve(r),
                            child: const Text('Traiter'),
                          )
                        else
                          Text(
                            'Traité : ${incidentResolutions[r['resolution']] ?? r['resolution']} · ${courierDate(r['handled_at'])}'
                            '${(r['handled_note']?.toString() ?? '').isEmpty ? '' : '\n${r['handled_note']}'}',
                            style: const TextStyle(color: AppColors.green),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          );
        },
    );
  }
}
