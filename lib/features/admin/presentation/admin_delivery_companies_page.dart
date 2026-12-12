import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/providers/repository_providers.dart';
import '../../delivery_company/company_labels.dart';

/// Validation des entreprises de livraison (Chefs des livreurs).
class AdminDeliveryCompaniesPage extends ConsumerStatefulWidget {
  const AdminDeliveryCompaniesPage({super.key});

  @override
  ConsumerState<AdminDeliveryCompaniesPage> createState() =>
      _AdminDeliveryCompaniesPageState();
}

class _AdminDeliveryCompaniesPageState
    extends ConsumerState<AdminDeliveryCompaniesPage> {
  late Future<List<Map<String, dynamic>>> _future = _load();

  Future<List<Map<String, dynamic>>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    final rows = await client.rpc('admin_delivery_companies');
    return [
      if (rows is List)
        for (final r in rows)
          if (r is Map) Map<String, dynamic>.from(r),
    ];
  }

  Future<void> _decide(Map<String, dynamic> c, String decision) async {
    String? note;
    if (decision != 'APPROVE') {
      final controller = TextEditingController();
      final ok = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text(decision == 'REJECT' ? 'Refuser' : 'Suspendre'),
          content: TextField(
            controller: controller,
            maxLength: 300,
            decoration: const InputDecoration(labelText: 'Motif'),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
            FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Confirmer')),
          ],
        ),
      );
      note = controller.text;
      controller.dispose();
      if (ok != true) return;
    }
    try {
      await ref.read(supabaseProvider)!.rpc('admin_review_delivery_company',
          params: {'p_company_id': c['id'], 'p_decision': decision, 'p_note': note});
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(companyError(e))));
    }
    if (mounted) setState(() => _future = _load());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Entreprises de livraison')),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(
              child: TextButton(
                onPressed: () => setState(() => _future = _load()),
                child: const Text('Chargement impossible. Réessayer'),
              ),
            );
          }
          final rows = snap.data ?? const [];
          if (rows.isEmpty) return const Center(child: Text('Aucune entreprise.'));
          return ListView.builder(
            padding: const EdgeInsets.all(12),
            itemCount: rows.length,
            itemBuilder: (_, i) {
              final c = rows[i];
              final status = c['status']?.toString();
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${c['name']} · ${c['city']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                      Text(companyStatusLabel(status)),
                      Text('Téléphone : ${c['phone']}'),
                      if ((c['rccm'] ?? '').toString().isNotEmpty) Text('RCCM : ${c['rccm']}'),
                      if ((c['ifu'] ?? '').toString().isNotEmpty) Text('IFU : ${c['ifu']}'),
                      Text('Livreurs actifs : ${c['couriers']}'),
                      Wrap(
                        spacing: 8,
                        children: [
                          if (status != 'APPROVED')
                            FilledButton(onPressed: () => _decide(c, 'APPROVE'), child: const Text('Valider')),
                          if (status == 'PENDING')
                            OutlinedButton(onPressed: () => _decide(c, 'REJECT'), child: const Text('Refuser')),
                          if (status == 'APPROVED')
                            OutlinedButton(onPressed: () => _decide(c, 'SUSPEND'), child: const Text('Suspendre')),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
