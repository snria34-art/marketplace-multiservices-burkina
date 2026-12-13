import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/security/personal_code.dart';
import '../../account/presentation/kyc_page.dart' show kycIdTypes, kycStatusLabel;
import 'partner_directory.dart';

/// Validation des vendeurs (et de leurs boutiques) et des livreurs.
/// Chaque onglet donne les demandes, les partenaires validés, et ceux qui
/// n'ont pas encore envoyé leurs documents.
class AdminPartnersPage extends ConsumerStatefulWidget {
  const AdminPartnersPage({super.key});

  @override
  ConsumerState<AdminPartnersPage> createState() => _AdminPartnersPageState();
}

class _AdminPartnersPageState extends ConsumerState<AdminPartnersPage> {
  late Future<List<Map<String, dynamic>>> _sellers = _load('admin_pending_sellers');
  late Future<List<Map<String, dynamic>>> _couriers = _load('admin_pending_couriers');
  late Future<List<Map<String, dynamic>>> _directory = _load('admin_partner_directory');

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
        _directory = _load('admin_partner_directory');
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
              : 'Décision impossible : $error')));
    }
  }

  /// Carte d'une demande fournisseur : boutiques, pièces, validation ou refus.
  Widget _sellerRequestCard(Map<String, dynamic> s) {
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
  }

  /// Carte d'une boutique de l'annuaire : statut, boutiques, pièces manquantes.
  Widget _sellerDirectoryCard(Map<String, dynamic> s) {
    final shops = (s['shops'] as List? ?? const []).whereType<Map>().toList();
    final shopsText = shops.isEmpty
        ? 'aucune'
        : shops.map((e) => '${e['name']} (${shopStatusLabel(e['status'])})').join(', ');
    final missing = missingLabels(s);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${s['name']}',
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            Text('Tél. ${s['phone'] ?? '—'} · ${verificationLabel(s['status'])}'),
            Text('Boutiques : $shopsText'),
            if (missing.isNotEmpty)
              Text('Manque : ${missing.join(', ')}',
                  style: const TextStyle(color: Color(0xFFB3261E), fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            OutlinedButton.icon(
              onPressed: () => showPartnerIdentity(context, ref, '${s['user_id']}'),
              icon: const Icon(Icons.badge_outlined),
              label: const Text('Voir la fiche : téléphone, pièce, visage'),
            ),
          ],
        ),
      ),
    );
  }

  /// Carte d'une demande livreur : validation ou refus.
  Widget _courierRequestCard(Map<String, dynamic> c) {
    return Card(
      child: ListTile(
        onTap: () => showPartnerIdentity(context, ref, '${c['user_id']}'),
        title: Text('${c['display_name']}'),
        subtitle: Text('${c['vehicle_type']} • ${c['zone']} • ${c['phone']}'),
        trailing: Wrap(
          spacing: 4,
          children: [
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
              icon: const Icon(Icons.check, color: Color(0xFF1FA83C)),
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
    );
  }

  /// Ligne d'un livreur de l'annuaire : coordonnées, statut, pièces manquantes.
  Widget _courierDirectoryCard(Map<String, dynamic> c) {
    final missing = missingLabels(c);
    return Card(
      child: ListTile(
        onTap: () => showPartnerIdentity(context, ref, '${c['user_id']}'),
        title: Text('${c['name']}'),
        subtitle: Text([
          'Tél. ${c['phone'] ?? '—'} · ${verificationLabel(c['status'])}',
          if (missing.isNotEmpty) 'Manque : ${missing.join(', ')}',
        ].join('\n')),
        trailing: const Icon(Icons.chevron_right),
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
            _Segments(segments: [
              ('Demandes', _List(
                future: _sellers,
                empty: 'Aucune demande fournisseur.',
                builder: _sellerRequestCard,
              )),
              ('Approuvées', _List(
                future: _directory,
                keep: isApprovedSeller,
                empty: 'Aucune boutique approuvée.',
                builder: _sellerDirectoryCard,
              )),
              ('Sans documents', _List(
                future: _directory,
                keep: isSellerMissingDocs,
                empty: 'Aucune boutique en manque de documents.',
                builder: _sellerDirectoryCard,
              )),
              ('Refusées', _List(
                future: _directory,
                keep: isRejectedSeller,
                empty: 'Aucune boutique refusée.',
                builder: _sellerDirectoryCard,
              )),
            ]),
            _Segments(segments: [
              ('Demandes', _List(
                future: _couriers,
                empty: 'Aucune demande livreur.',
                builder: _courierRequestCard,
              )),
              ('Approuvés', _List(
                future: _directory,
                keep: isApprovedCourier,
                empty: 'Aucun livreur approuvé.',
                builder: _courierDirectoryCard,
              )),
              ('Sans documents', _List(
                future: _directory,
                keep: isCourierMissingDocs,
                empty: 'Aucun livreur en manque de documents.',
                builder: _courierDirectoryCard,
              )),
              ('Refusés', _List(
                future: _directory,
                keep: isRejectedCourier,
                empty: 'Aucun livreur refusé.',
                builder: _courierDirectoryCard,
              )),
            ]),
          ],
        ),
      ),
    );
  }
}

/// Une liste à la fois, choisie par boutons (sans changer d'onglet).
class _Segments extends StatefulWidget {
  const _Segments({required this.segments});

  final List<(String, Widget)> segments;

  @override
  State<_Segments> createState() => _SegmentsState();
}

class _SegmentsState extends State<_Segments> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
          child: Wrap(
            spacing: 8,
            children: [
              for (final entry in widget.segments.indexed)
                ChoiceChip(
                  label: Text(entry.$2.$1),
                  selected: _index == entry.$1,
                  onSelected: (_) => setState(() => _index = entry.$1),
                ),
            ],
          ),
        ),
        Expanded(child: widget.segments[_index].$2),
      ],
    );
  }
}

class _List extends StatelessWidget {
  const _List({
    required this.future,
    required this.empty,
    required this.builder,
    this.keep,
  });

  final Future<List<Map<String, dynamic>>> future;
  final String empty;
  final Widget Function(Map<String, dynamic>) builder;
  final bool Function(Map<String, dynamic>)? keep;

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
        final all = snapshot.data ?? const <Map<String, dynamic>>[];
        final rows = keep == null ? all : all.where(keep!).toList();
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
