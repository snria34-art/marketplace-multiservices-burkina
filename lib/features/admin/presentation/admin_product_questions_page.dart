import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/providers/repository_providers.dart';

/// Questions des clients sur les produits : masquer une question inappropriée.
/// Lecture et masquage réservés aux administrateurs (contrôle côté base).
class AdminProductQuestionsPage extends ConsumerStatefulWidget {
  const AdminProductQuestionsPage({super.key});

  @override
  ConsumerState<AdminProductQuestionsPage> createState() =>
      _AdminProductQuestionsPageState();
}

class _AdminProductQuestionsPageState
    extends ConsumerState<AdminProductQuestionsPage> {
  late Future<List<Map<String, dynamic>>> _future = _load();
  bool _working = false;

  Future<List<Map<String, dynamic>>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    final rows = await client.rpc(
      'admin_list_product_questions',
      params: {'p_status': 'VISIBLE', 'p_limit': 100},
    );
    if (rows is! List) return const [];
    return [
      for (final r in rows)
        if (r is Map) Map<String, dynamic>.from(r),
    ];
  }

  void _refresh() => setState(() => _future = _load());

  Future<void> _hide(Map<String, dynamic> row) async {
    final questionId = row['question_id']?.toString();
    if (questionId == null || questionId.isEmpty || _working) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Masquer cette question ?'),
        content: Text(
          '« ${row['question'] ?? ''} »\n\nElle ne sera plus visible par les clients.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Masquer'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;

    setState(() => _working = true);
    try {
      await ref.read(supabaseProvider)!.rpc(
        'admin_hide_product_question',
        params: {'p_question_id': questionId},
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Question masquée.')),
      );
      _refresh();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Action refusée : $error')),
      );
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Questions des clients'),
        actions: [
          IconButton(
            onPressed: _refresh,
            icon: const Icon(Icons.refresh),
            tooltip: 'Actualiser',
          ),
        ],
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: TextButton(
                onPressed: _refresh,
                child: const Text('Chargement impossible. Réessayer'),
              ),
            );
          }
          final items = snapshot.data ?? const <Map<String, dynamic>>[];
          if (items.isEmpty) {
            return const Center(child: Text('Aucune question visible.'));
          }
          return ListView.separated(
            padding: const EdgeInsets.all(12),
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (_, index) => _questionCard(items[index]),
          );
        },
      ),
    );
  }

  Widget _questionCard(Map<String, dynamic> row) {
    final answer = row['answer']?.toString() ?? '';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${row['product_name'] ?? 'Produit'} · ${row['shop_name'] ?? 'Boutique'}',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            Text('Question : ${row['question'] ?? ''}'),
            if (answer.isNotEmpty) Text('Réponse : $answer'),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: _working ? null : () => _hide(row),
                icon: const Icon(Icons.visibility_off_outlined),
                label: const Text('Masquer'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
