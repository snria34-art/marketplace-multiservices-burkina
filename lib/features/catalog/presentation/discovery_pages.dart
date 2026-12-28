import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/repository_providers.dart';
import 'widgets/image_search.dart';
import 'widgets/product_grid.dart';
import '../../../core/theme/app_colors.dart';

const _red = AppColors.red;
const _muted = AppColors.textMuted;

/// Suggestions affichées tant qu'il n'y a pas assez de recherches populaires.
const _starterSearches = [
  'Riz 25 kg',
  'Huile',
  'Pagne wax',
  'Téléphone',
  'Chargeur',
  'Ventilateur',
  'Kit solaire',
  'Sucre',
];

// ---------------------------------------------------------------------------
// Page de recherche : recherches récentes, populaires, photo.
// Renvoie le texte choisi à la page qui l'a ouverte (context.pop).
// ---------------------------------------------------------------------------
class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({super.key, this.initial = ''});

  final String initial;

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  late final _controller = TextEditingController(text: widget.initial);
  List<String> _recent = const [];
  List<String> _popular = const [];

  @override
  void initState() {
    super.initState();
    _loadSuggestions();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _loadSuggestions() async {
    final catalog = ref.read(catalogRepositoryProvider);
    if (catalog == null) return;
    final results = await Future.wait([
      catalog.recentSearches().catchError((_) => const <String>[]),
      catalog.popularSearches().catchError((_) => const <String>[]),
    ]);
    if (!mounted) return;
    setState(() {
      _recent = results[0];
      _popular = results[1];
    });
  }

  void _submit(String value) {
    final query = value.trim();
    if (query.isEmpty) return;
    if (context.canPop()) {
      context.pop(query);
    } else {
      // Page ouverte directement : on affiche les résultats sur l'accueil.
      context.go(Uri(path: '/', queryParameters: {'q': query}).toString());
    }
  }

  Future<void> _removeRecent(String query) async {
    setState(() => _recent = _recent.where((q) => q != query).toList());
    try {
      await ref.read(catalogRepositoryProvider)?.clearSearches(query: query);
    } catch (_) {}
  }

  Future<void> _clearRecent() async {
    setState(() => _recent = const []);
    try {
      await ref.read(catalogRepositoryProvider)?.clearSearches();
    } catch (_) {}
  }

  Future<void> _photo() async {
    final query = await searchByImage(context, ref.read(supabaseProvider));
    if (query != null && mounted) _submit(query);
  }

  @override
  Widget build(BuildContext context) {
    final popular = _popular.length >= 4 ? _popular : _starterSearches;
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        titleSpacing: 0,
        title: TextField(
          controller: _controller,
          autofocus: true,
          maxLength: 80,
          textInputAction: TextInputAction.search,
          onSubmitted: _submit,
          decoration: InputDecoration(
            counterText: '',
            isDense: true,
            filled: true,
            fillColor: const Color(0xFFF1F1F1),
            hintText: 'Que cherchez-vous ?',
            prefixIcon: const Icon(Icons.search, color: _muted),
            suffixIcon: ref.watch(imageSearchAvailableProvider).asData?.value == false
                ? null
                : IconButton(
                    tooltip: 'Chercher avec une photo',
                    onPressed: _photo,
                    icon: const Icon(Icons.photo_camera_outlined, color: _muted),
                  ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => _submit(_controller.text),
            child: const Text(
              'Rechercher',
              style: TextStyle(color: _red, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          if (_recent.isNotEmpty) ...[
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Recherches récentes',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                ),
                IconButton(
                  tooltip: 'Tout effacer',
                  onPressed: _clearRecent,
                  icon: const Icon(Icons.delete_outline, color: _muted),
                ),
              ],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final q in _recent)
                  InputChip(
                    label: Text(q),
                    onPressed: () => _submit(q),
                    onDeleted: () => _removeRecent(q),
                    deleteIcon: const Icon(Icons.close, size: 16),
                  ),
              ],
            ),
            const SizedBox(height: 20),
          ],
          Row(
            children: const [
              Icon(Icons.local_fire_department, color: _red, size: 20),
              SizedBox(width: 4),
              Text(
                'Recherches populaires',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final q in popular)
                ActionChip(label: Text(q), onPressed: () => _submit(q)),
            ],
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Vus récemment
// ---------------------------------------------------------------------------
class RecentlyViewedPage extends ConsumerStatefulWidget {
  const RecentlyViewedPage({super.key});

  @override
  ConsumerState<RecentlyViewedPage> createState() => _RecentlyViewedPageState();
}

class _RecentlyViewedPageState extends ConsumerState<RecentlyViewedPage> {
  late Future<List<Map<String, dynamic>>> _future = _load();

  Future<List<Map<String, dynamic>>> _load() async {
    final catalog = ref.read(catalogRepositoryProvider);
    if (catalog == null) return const [];
    return catalog.recentProducts();
  }

  Future<void> _clear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Effacer l’historique ?'),
        content: const Text('Les produits vus récemment seront retirés.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Effacer'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ref.read(catalogRepositoryProvider)?.clearRecentProducts();
    } catch (_) {}
    if (mounted) setState(() => _future = _load());
  }

  @override
  Widget build(BuildContext context) {
    final catalog = ref.read(catalogRepositoryProvider);
    return Scaffold(
      backgroundColor: const Color(0xFFF4F4F4),
      appBar: AppBar(
        title: const Text('Vus récemment'),
        actions: [
          IconButton(
            tooltip: 'Effacer l’historique',
            onPressed: _clear,
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: TextButton(
                onPressed: () => setState(() => _future = _load()),
                child: const Text('Réessayer'),
              ),
            );
          }
          final items = snapshot.data ?? const <Map<String, dynamic>>[];
          if (items.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Les produits que vous consultez apparaîtront ici.',
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }
          return RefreshIndicator(
            onRefresh: () async => setState(() => _future = _load()),
            child: CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.all(6),
                  sliver: SliverLayoutBuilder(
                    builder: (context, constraints) {
                      const gap = 6.0;
                      final columns = constraints.crossAxisExtent >= 700 ? 3 : 2;
                      final width =
                          (constraints.crossAxisExtent - gap * (columns - 1)) /
                              columns;
                      return SliverGrid(
                        gridDelegate:
                            SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: columns,
                          crossAxisSpacing: gap,
                          mainAxisSpacing: gap,
                          mainAxisExtent: width + 112,
                        ),
                        delegate: SliverChildBuilderDelegate(
                          (context, index) {
                            final product = items[index];
                            final path = firstProductImagePath(product);
                            return ProductTile(
                              product: product,
                              imageUrl: path == null || catalog == null
                                  ? Future.value(null)
                                  : catalog.productImageUrl(path),
                              onOpen: () =>
                                  context.push('/product/${product['id']}'),
                              onAdd: () =>
                                  addProductToCart(context, ref, product),
                            );
                          },
                          childCount: items.length,
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Vendeur : questions des clients sur ses produits.
// ---------------------------------------------------------------------------
class SellerQuestionsPage extends ConsumerStatefulWidget {
  const SellerQuestionsPage({super.key});

  @override
  ConsumerState<SellerQuestionsPage> createState() =>
      _SellerQuestionsPageState();
}

class _SellerQuestionsPageState extends ConsumerState<SellerQuestionsPage> {
  bool _onlyPending = true;
  late Future<List<Map<String, dynamic>>> _future = _load();

  Future<List<Map<String, dynamic>>> _load() async {
    final catalog = ref.read(catalogRepositoryProvider);
    if (catalog == null) return const [];
    return catalog.sellerQuestions(onlyPending: _onlyPending);
  }

  void _reload() => setState(() => _future = _load());

  Future<void> _answer(Map<String, dynamic> item) async {
    final controller =
        TextEditingController(text: item['answer']?.toString() ?? '');
    final answer = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          0,
          16,
          16 + MediaQuery.of(sheetContext).viewInsets.bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              item['product_name']?.toString() ?? 'Produit',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            Text('Q : ${item['question'] ?? ''}'),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              autofocus: true,
              maxLength: 1000,
              minLines: 2,
              maxLines: 6,
              decoration: const InputDecoration(
                labelText: 'Votre réponse (visible par tous)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(sheetContext, controller.text.trim()),
              child: const Text('Publier la réponse'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (answer == null || answer.length < 2 || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(catalogRepositoryProvider)!.answerQuestion(
            item['id'].toString(),
            answer,
          );
      messenger.showSnackBar(
        const SnackBar(content: Text('Réponse publiée. Le client est prévenu.')),
      );
      if (mounted) _reload();
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Impossible de publier la réponse.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Questions des clients')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: true, label: Text('À répondre')),
                ButtonSegment(value: false, label: Text('Toutes')),
              ],
              selected: {_onlyPending},
              onSelectionChanged: (value) {
                _onlyPending = value.first;
                _reload();
              },
            ),
          ),
          Expanded(
            child: FutureBuilder<List<Map<String, dynamic>>>(
              future: _future,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return Center(
                    child: TextButton(
                      onPressed: _reload,
                      child: const Text('Réessayer'),
                    ),
                  );
                }
                final items = snapshot.data ?? const <Map<String, dynamic>>[];
                if (items.isEmpty) {
                  return Center(
                    child: Text(
                      _onlyPending
                          ? 'Aucune question en attente.'
                          : 'Aucune question pour le moment.',
                    ),
                  );
                }
                return RefreshIndicator(
                  onRefresh: () async => _reload(),
                  child: ListView.separated(
                    padding: const EdgeInsets.all(12),
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final item = items[index];
                      final answered = item['answer'] != null;
                      return Card(
                        child: ListTile(
                          title: Text(item['question']?.toString() ?? ''),
                          subtitle: Text(
                            '${item['product_name'] ?? ''}'
                            '${answered ? '\nR : ${item['answer']}' : ''}',
                          ),
                          isThreeLine: answered,
                          trailing: answered
                              ? const Icon(Icons.check_circle,
                                  color: AppColors.green)
                              : const Icon(Icons.reply, color: _red),
                          onTap: () => _answer(item),
                        ),
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}


// ---------------------------------------------------------------------------
// Top ventes : classement (ventes récentes, ventes totales, avis, vues).
// ---------------------------------------------------------------------------
/// Garde les produits vendus au moins une fois, dans l'ordre reçu.
List<Map<String, dynamic>> onlySold(List<Map<String, dynamic>> products) =>
    [for (final p in products) if (soldCountOf(p) > 0) p];

class TopSalesPage extends ConsumerStatefulWidget {
  const TopSalesPage({super.key});

  @override
  ConsumerState<TopSalesPage> createState() => _TopSalesPageState();
}

class _TopSalesPageState extends ConsumerState<TopSalesPage> {
  late Future<List<Map<String, dynamic>>> _future = _load();

  Future<List<Map<String, dynamic>>> _load() async {
    final catalog = ref.read(catalogRepositoryProvider);
    if (catalog == null) return const [];
    // Un classement des ventes ne montre que des produits déjà vendus.
    return onlySold(await catalog.bestSellers(limit: 50));
  }

  @override
  Widget build(BuildContext context) {
    final catalog = ref.read(catalogRepositoryProvider);
    return Scaffold(
      backgroundColor: const Color(0xFFF4F4F4),
      appBar: AppBar(title: const Text('Top ventes')),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: TextButton(
                onPressed: () => setState(() => _future = _load()),
                child: const Text('Réessayer'),
              ),
            );
          }
          final items = snapshot.data ?? const <Map<String, dynamic>>[];
          if (items.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Pas encore de ventes : le classement apparaîtra avec les premières commandes.',
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }
          return RefreshIndicator(
            onRefresh: () async => setState(() => _future = _load()),
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(vertical: 6),
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(height: 6),
              itemBuilder: (context, index) {
                final product = items[index];
                final path = firstProductImagePath(product);
                final sold = soldCountOf(product);
                final price = product['price'];
                return Material(
                  color: Colors.white,
                  child: InkWell(
                    onTap: () => context.push('/product/${product['id']}'),
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 34,
                            child: Text(
                              '${index + 1}',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: index < 3 ? 22 : 17,
                                fontWeight: FontWeight.w800,
                                color: index < 3 ? _red : _muted,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: SizedBox(
                              width: 78,
                              height: 78,
                              child: FutureBuilder<String?>(
                                future: path == null || catalog == null
                                    ? Future.value(null)
                                    : catalog.productImageUrl(path),
                                builder: (context, snap) {
                                  final url = snap.data;
                                  if (url == null || url.isEmpty) {
                                    return Container(
                                      color: const Color(0xFFF0F0F0),
                                      child: const Icon(Icons.image_outlined,
                                          color: _muted),
                                    );
                                  }
                                  return Image.network(url, fit: BoxFit.cover, cacheWidth: 480);
                                },
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  product['name']?.toString() ?? 'Produit',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 15),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  '${_xof(price)} FCFA'
                                  '${sold > 0 ? '  ·  ${soldLabel(sold)}' : ''}',
                                  style: const TextStyle(
                                    color: _red,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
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

String _xof(dynamic value) {
  final number = value is num ? value : num.tryParse('$value');
  if (number == null) return '—';
  final digits = number.round().toString();
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(' ');
    buffer.write(digits[i]);
  }
  return buffer.toString();
}
