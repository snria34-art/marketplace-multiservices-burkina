import 'package:material_ui/material_ui.dart';
import '../../../core/format/fcfa_text.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/repository_providers.dart';
import '../data/service_repository.dart';

final serviceRepositoryProvider = Provider<ServiceRepository?>((ref) {
  final client = ref.watch(supabaseProvider);
  return client == null ? null : ServiceRepository(client);
});

class ServicesPage extends ConsumerStatefulWidget {
  const ServicesPage({super.key});

  @override
  ConsumerState<ServicesPage> createState() => _ServicesPageState();
}

class _ServicesPageState extends ConsumerState<ServicesPage> {
  String? category;
  late Future<List<Map<String, dynamic>>> categoriesFuture;
  late Future<List<Map<String, dynamic>>> servicesFuture;

  @override
  void initState() {
    super.initState();
    final repository = ref.read(serviceRepositoryProvider);

    categoriesFuture =
        repository?.categories() ?? Future.value(const []);
    servicesFuture = _loadServices(repository);
  }

  Future<List<Map<String, dynamic>>> _loadServices(
    ServiceRepository? repository,
  ) {
    if (repository == null) return Future.value(const []);
    return repository.services(category: category);
  }

  void _selectCategory(String? value) {
    final repository = ref.read(serviceRepositoryProvider);

    setState(() {
      category = value;
      servicesFuture = _loadServices(repository);
    });
  }

  Future<void> _requestService(Map<String, dynamic> service) async {
    final repository = ref.read(serviceRepositoryProvider);
    final client = ref.read(supabaseProvider);

    if (repository == null || client?.auth.currentUser == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Connectez-vous pour demander un service.'),
        ),
      );
      return;
    }

    final controller = TextEditingController();

    final description = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          'Demander ${service['name']?.toString() ?? 'ce service'}',
        ),
        content: TextField(
          controller: controller,
          maxLines: 4,
          decoration: const InputDecoration(
            labelText: 'Décrivez votre besoin',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(
              dialogContext,
              controller.text.trim(),
            ),
            child: const Text('Envoyer'),
          ),
        ],
      ),
    );

    controller.dispose();

    if (!mounted || description == null) return;

    try {
      final requestId = await repository.createRequest(
        serviceId: service['id'].toString(),
        description: description,
      );

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Demande créée : $requestId')),
      );
    } catch (error) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erreur : $error')),
      );
    }
  }

  Future<void> _refresh() async {
    final repository = ref.read(serviceRepositoryProvider);

    setState(() {
      categoriesFuture =
          repository?.categories() ?? Future.value(const []);
      servicesFuture = _loadServices(repository);
    });

    await servicesFuture;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Services'),
        actions: [
          IconButton(
            tooltip: 'Devenir prestataire',
            onPressed: () => context.push('/provider/apply'),
            icon: const Icon(Icons.storefront_outlined),
          ),
          IconButton(
            onPressed: _refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: categoriesFuture,
        builder: (context, categorySnapshot) {
          final categories =
              categorySnapshot.data ?? const <Map<String, dynamic>>[];

          return Column(
            children: [
              if (categories.isNotEmpty)
                SizedBox(
                  height: 56,
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    scrollDirection: Axis.horizontal,
                    itemCount: categories.length + 1,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (_, index) {
                      if (index == 0) {
                        return ChoiceChip(
                          label: const Text('Tous'),
                          selected: category == null,
                          onSelected: (_) => _selectCategory(null),
                        );
                      }

                      final item = categories[index - 1];
                      final slug = item['slug']?.toString();

                      return ChoiceChip(
                        label: Text(item['name']?.toString() ?? ''),
                        selected: category == slug,
                        onSelected: (_) => _selectCategory(slug),
                      );
                    },
                  ),
                ),
              Expanded(
                child: FutureBuilder<List<Map<String, dynamic>>>(
                  future: servicesFuture,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState ==
                        ConnectionState.waiting) {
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

                    final items =
                        snapshot.data ?? const <Map<String, dynamic>>[];

                    if (items.isEmpty) {
                      return const Center(
                        child: Text(
                          'Aucun service disponible actuellement.',
                        ),
                      );
                    }

                    return ListView.separated(
                      padding: const EdgeInsets.all(12),
                      itemCount: items.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (_, index) {
                        final service = items[index];
                        final rawProvider = service['service_providers'];
                        final provider = rawProvider is Map
                            ? Map<String, dynamic>.from(rawProvider)
                            : const <String, dynamic>{};

                        final price = service['price']?.toString();

                        return Card(
                          child: ListTile(
                            leading: const CircleAvatar(
                              child: Icon(Icons.handyman_outlined),
                            ),
                            title: Text(
                              service['name']?.toString() ?? 'Service',
                            ),
                            subtitle: Text(
                              (provider['display_name']?.toString() ??
                                      'Prestataire') +
                                  (price == null
                                      ? ''
                                      : ' • ${fcfaText(price)}'),
                            ),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => _requestService(service),
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
