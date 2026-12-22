import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/security/personal_code.dart';
import '../../account/presentation/kyc_page.dart' show kycIdTypes, kycStatusLabel;
import '../../../core/theme/app_colors.dart';

/// Validation des vendeurs (et de leurs boutiques) et des livreurs.
class AdminPartnersPage extends ConsumerStatefulWidget {
  const AdminPartnersPage({super.key});

  @override
  ConsumerState<AdminPartnersPage> createState() => _AdminPartnersPageState();
}

class _AdminPartnersPageState extends ConsumerState<AdminPartnersPage> {
  late Future<List<Map<String, dynamic>>> _sellers = _load('admin_pending_sellers');
  late Future<List<Map<String, dynamic>>> _couriers = _load('admin_pending_couriers');

  Future<List<Map<String, dynamic>>> _load(String fn) async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    final rows = await client.rpc(fn);
    if (rows is! List) return const [];
    return rows.map((r) => Map<String, dynamic>.from(r as Map)).toList();
  }

  void _reload() => setState(() {
        _sellers = _load('admin_pending_sellers');
        _couriers = _load('admin_pending_couriers');
      });

  Future<void> _decide({
    required String fn,
    required Map<String, dynamic> params,
    required bool approve,
    required String label,
  }) async {
    String? reason;
    if (!approve) {
      reason = await showDialog<String>(context: context, builder: (_) => const _ReasonDialog());
      if (!mounted || reason == null) return;
    }
    final ok = await confirmWithPersonalCode(context, ref, reason: label);
    if (!mounted || !ok) return;
    try {
      await ref.read(supabaseProvider)!.rpc(fn, params: {
        ...params,
        'p_approve': approve,
        'p_reason': reason,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(approve ? 'Validé.' : 'Refusé : le demandeur est prévenu.')),
      );
      _reload();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('$error'.contains('kyc_missing')
              ? 'Impossible de valider : la pièce d’identité n’a pas encore été envoyée.'
              : '$error'.contains('vehicle_details_missing')
                  ? 'Impossible de valider : la plaque et la photo du véhicule manquent.'
                  : 'Décision impossible : $error')));
    }
  }

  Future<void> _showVehiclePhoto(String path) async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    String url;
    try {
      url = await client.storage.from('kyc').createSignedUrl(path, 600);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Photo indisponible : $e')));
      }
      return;
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Photo du véhicule'),
        content: Image.network(url, fit: BoxFit.contain),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Fermer')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Valider les partenaires'),
          bottom: const TabBar(tabs: [Tab(text: 'Fournisseurs'), Tab(text: 'Livreurs')]),
          actions: [IconButton(onPressed: _reload, icon: const Icon(Icons.refresh))],
        ),
        body: TabBarView(
          children: [
            _List(
              future: _sellers,
              empty: 'Aucune demande fournisseur.',
              builder: (s) {
                final shops = (s['shops'] as List? ?? const []).whereType<Map>().toList();
                final docs = (s['documents'] as List? ?? const []).whereType<Map>().toList();
                return Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${s['business_name']}',
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                        Text('Tél. ${s['business_phone'] ?? '—'}'),
                        Text('Boutiques : ${shops.isEmpty ? 'aucune' : shops.map((e) => e['name']).join(', ')}'),
                        Text('Pièces : ${docs.isEmpty ? 'aucune' : docs.map((e) => e['type']).join(', ')}'),
                        const SizedBox(height: 6),
                        OutlinedButton.icon(
                          onPressed: () => showPartnerIdentity(context, ref, '${s['user_id']}'),
                          icon: const Icon(Icons.badge_outlined),
                          label: const Text('Voir la fiche : téléphone, pièce, visage'),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            OutlinedButton(
                              onPressed: () => _decide(
                                fn: 'admin_review_seller',
                                params: {'p_seller_id': s['seller_id']},
                                approve: false,
                                label: 'Refuser ce fournisseur',
                              ),
                              child: const Text('Refuser'),
                            ),
                            const SizedBox(width: 8),
                            FilledButton(
                              onPressed: () => _decide(
                                fn: 'admin_review_seller',
                                params: {'p_seller_id': s['seller_id']},
                                approve: true,
                                label: 'Valider ce fournisseur',
                              ),
                              child: const Text('Valider'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
            _List(
              future: _couriers,
              empty: 'Aucune demande livreur.',
              builder: (c) => Card(
                child: ListTile(
                  onTap: () => showPartnerIdentity(context, ref, '${c['user_id']}'),
                  title: Text('${c['display_name']}'),
                  subtitle: Text('${c['vehicle_type']} • ${c['zone']} • ${c['phone']}'
                      '${c['vehicle_needed'] == true ? '\nPlaque : ${c['plate_number'] ?? 'manquante'}'
                          '${c['vehicle_photo_path'] == null ? ' • photo manquante' : ''}' : ''}'),
                  isThreeLine: c['vehicle_needed'] == true,
                  trailing: Wrap(
                    spacing: 4,
                    children: [
                      if (c['vehicle_photo_path'] != null)
                        IconButton(
                          tooltip: 'Photo du véhicule',
                          icon: const Icon(Icons.two_wheeler),
                          onPressed: () => _showVehiclePhoto('${c['vehicle_photo_path']}'),
                        ),
                      IconButton(
                        tooltip: 'Refuser',
                        icon: const Icon(Icons.close),
                        onPressed: () => _decide(
                          fn: 'admin_review_courier',
                          params: {'p_user_id': c['user_id']},
                          approve: false,
                          label: 'Refuser ce livreur',
                        ),
                      ),
                      IconButton(
                        tooltip: 'Valider',
                        icon: const Icon(Icons.check, color: AppColors.green),
                        onPressed: () => _decide(
                          fn: 'admin_review_courier',
                          params: {'p_user_id': c['user_id']},
                          approve: true,
                          label: 'Valider ce livreur',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _List extends StatelessWidget {
  const _List({required this.future, required this.empty, required this.builder});

  final Future<List<Map<String, dynamic>>> future;
  final String empty;
  final Widget Function(Map<String, dynamic>) builder;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(child: Text('Chargement impossible : ${snapshot.error}'));
        }
        final rows = snapshot.data ?? const <Map<String, dynamic>>[];
        if (rows.isEmpty) return Center(child: Text(empty));
        return ListView.separated(
          padding: const EdgeInsets.all(12),
          itemCount: rows.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (_, i) => builder(rows[i]),
        );
      },
    );
  }
}

class _ReasonDialog extends StatefulWidget {
  const _ReasonDialog();

  @override
  State<_ReasonDialog> createState() => _ReasonDialogState();
}

class _ReasonDialogState extends State<_ReasonDialog> {
  final _c = TextEditingController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Motif du refus'),
      content: TextField(
        controller: _c,
        maxLength: 200,
        decoration: const InputDecoration(hintText: 'Ex. pièce d’identité illisible'),
        onChanged: (_) => setState(() {}),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
        FilledButton(
          onPressed: _c.text.trim().length < 5 ? null : () => Navigator.pop(context, _c.text.trim()),
          child: const Text('Refuser'),
        ),
      ],
    );
  }
}


/// Fiche d'un partenaire pour l'administration : coordonnées, pièce
/// d'identité (recto, verso) et photo du visage (stockage privé, liens
/// temporaires de 10 minutes).
Future<void> showPartnerIdentity(BuildContext context, WidgetRef ref, String userId) async {
  final client = ref.read(supabaseProvider);
  if (client == null) return;
  final messenger = ScaffoldMessenger.of(context);
  Map<String, dynamic> info;
  final urls = <String, String>{};
  try {
    final r = await client.rpc('admin_partner_identity', params: {'p_user_id': userId});
    info = r is Map ? Map<String, dynamic>.from(r) : <String, dynamic>{};
    final kyc = info['kyc'];
    if (kyc is Map) {
      for (final key in ['front', 'back', 'selfie']) {
        final path = kyc[key]?.toString();
        if (path == null || path.isEmpty) continue;
        try {
          urls[key] = await client.storage.from('kyc').createSignedUrl(path, 600);
        } catch (_) {}
      }
    }
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('Fiche indisponible : $e')));
    return;
  }
  if (!context.mounted) return;
  final kyc = info['kyc'] is Map ? Map<String, dynamic>.from(info['kyc'] as Map) : null;
  final phone = info['phone']?.toString();
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheet) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      builder: (_, controller) => ListView(
        controller: controller,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: [
          Text(kyc?['full_name']?.toString() ?? info['display_name']?.toString() ?? 'Partenaire',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          Text(kycStatusLabel(kyc?['status']?.toString())),
          const Divider(),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.phone),
            title: Text(phone == null || phone.isEmpty ? 'Téléphone non renseigné' : phone),
            subtitle: phone == null || phone.isEmpty ? null : const Text('Toucher pour appeler'),
            onTap: phone == null || phone.isEmpty
                ? null
                : () => launchUrl(Uri(scheme: 'tel', path: phone)),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.email_outlined),
            title: Text(info['email']?.toString() ?? '—'),
          ),
          if (kyc != null) ...[
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.badge_outlined),
              title: Text('${kycIdTypes[kyc['id_type']] ?? kyc['id_type']} n° ${kyc['id_number']}'),
              subtitle: Text([
                if (kyc['city'] != null) '${kyc['city']}',
                'Envoyée le ${'${kyc['submitted_at']}'.split('T').first}',
              ].join(' · ')),
            ),
            if (kyc['reason'] != null) Text('Motif du dernier refus : ${kyc['reason']}'),
            for (final (key, label) in const [
              ('front', 'Recto'),
              ('back', 'Verso'),
              ('selfie', 'Visage'),
            ]) ...[
              const SizedBox(height: 10),
              Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              if (urls[key] != null)
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: InteractiveViewer(
                    child: Image.network(urls[key]!, fit: BoxFit.contain,
                        errorBuilder: (_, _, _) => const Text('Image illisible')),
                  ),
                )
              else
                const Text('Photo indisponible'),
            ],
          ] else
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text('Aucune pièce d’identité envoyée pour le moment. '
                  'La validation sera possible après son envoi.'),
            ),
        ],
      ),
    ),
  );
}
