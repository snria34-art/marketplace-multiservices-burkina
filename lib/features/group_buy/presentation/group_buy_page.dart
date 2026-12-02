import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/repository_providers.dart';
import '../data/group_buy_repository.dart';

final groupBuyRepositoryProvider = Provider<GroupBuyRepository?>((ref) {
  final client = ref.watch(supabaseProvider);
  return client == null ? null : GroupBuyRepository(client);
});

class GroupBuyPage extends ConsumerStatefulWidget {
  const GroupBuyPage({super.key});

  @override
  ConsumerState<GroupBuyPage> createState() => _GroupBuyPageState();
}

class _GroupBuyPageState extends ConsumerState<GroupBuyPage> {
  late Future<List<Map<String, dynamic>>> future;

  @override
  void initState() {
    super.initState();
    future = _load();
  }

  Future<List<Map<String, dynamic>>> _load() async {
    return ref.read(groupBuyRepositoryProvider)?.active() ?? const [];
  }

  /// Rejoindre = commander et payer au prix groupé (seuls les payés comptent).
  void _join(Map<String, dynamic> group) {
    final client = ref.read(supabaseProvider);
    if (client?.auth.currentUser == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Connectez-vous pour rejoindre un achat groupé.'),
        ),
      );
      return;
    }
    final productId = group['product_id']?.toString();
    final groupId = group['id']?.toString();
    if (productId == null || groupId == null) return;
    context.push(
      '/checkout-groupe/' + productId + '?groupe=' + Uri.encodeQueryComponent(groupId),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Achats groupés')),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }

          if (snapshot.hasError) {
            return Center(
              child: Text('Erreur : ' + snapshot.error.toString()),
            );
          }

          final groups =
              snapshot.data ?? const <Map<String, dynamic>>[];

          if (groups.isEmpty) {
            return const Center(child: Text('Aucun achat groupé actif.'));
          }

          return RefreshIndicator(
            onRefresh: () async {
              setState(() => future = _load());
              await future;
            },
            child: ListView.separated(
              padding: const EdgeInsets.all(12),
              itemCount: groups.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (_, index) {
                final group = groups[index];
                return Card(
                  child: ListTile(
                    title: Text(
                      group['title']?.toString() ?? 'Achat groupé',
                    ),
                    subtitle: Text(
                      'Achat groupé en cours • ' +
                          (group['group_price']?.toString() ?? '0') +
                          ' FCFA',
                    ),
                    onTap: () {
                      final id = group['product_id']?.toString();
                      if (id != null) context.push('/product/' + id);
                    },
                    trailing: FilledButton(
                      onPressed: () => _join(group),
                      child: const Text('Rejoindre'),
                    ),
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}
