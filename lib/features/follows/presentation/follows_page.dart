import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/repository_providers.dart';
import '../data/follows_repository.dart';

final followsRepositoryProvider = Provider<FollowsRepository?>((ref) {
  final client = ref.watch(supabaseProvider);
  return client == null ? null : FollowsRepository(client);
});

/// Mes suivis : les boutiques suivies. Les favoris produits restent accessibles
/// depuis chaque fiche produit ; cette page ne liste que les boutiques.
class FollowsPage extends ConsumerStatefulWidget {
  const FollowsPage({super.key});

  @override
  ConsumerState<FollowsPage> createState() => _FollowsPageState();
}

class _FollowsPageState extends ConsumerState<FollowsPage> {
  late Future<List<Map<String, dynamic>>> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<List<Map<String, dynamic>>> _load() {
    final repo = ref.read(followsRepositoryProvider);

    if (repo == null) return Future.value(const []);

    return repo.followedShops();
  }

  Future<void> _unfollow(String shopId) async {
    final repo = ref.read(followsRepositoryProvider);
    if (repo == null) return;

    try {
      await repo.toggleShopFollow(shopId);
      if (!mounted) return;
      setState(() => _future = _load());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Opération impossible : $error',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = ref.watch(supabaseProvider)?.auth.currentUser != null;

    if (!signedIn) {
      return const Scaffold(
        body: Center(
          child: Text('Connectez-vous pour voir vos boutiques suivies.'),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Mes suivis'),
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(
              child: CircularProgressIndicator(),
            );
          }

          if (snapshot.hasError) {
            return Center(
              child: Text(
                'Erreur : ${snapshot.error}',
              ),
            );
          }

          final shops = snapshot.data ?? const <Map<String, dynamic>>[];

          if (shops.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Vous ne suivez encore aucune boutique.\n'
                  'Ouvrez une boutique puis appuyez sur « + Suivre » pour la retrouver ici.',
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }

          return RefreshIndicator(
            onRefresh: () async {
              setState(() => _future = _load());
              await _future;
            },
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 20),
              itemCount: shops.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (_, index) {
                final shop = shops[index];
                final shopId = shop['shop_id']?.toString() ?? '';
                final description = shop['description']?.toString() ?? '';

                return Card(
                  child: ListTile(
                    leading: const CircleAvatar(
                      child: Icon(Icons.storefront_outlined),
                    ),
                    title: Text(
                      shop['name']?.toString() ?? 'Boutique',
                    ),
                    subtitle: description.isEmpty
                        ? null
                        : Text(
                            description,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                    onTap: shopId.isEmpty
                        ? null
                        : () => context.push('/boutique/$shopId'),
                    trailing: TextButton(
                      onPressed:
                          shopId.isEmpty ? null : () => _unfollow(shopId),
                      child: const Text('Ne plus suivre'),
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
</content>
