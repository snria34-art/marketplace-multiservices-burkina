import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/repository_providers.dart';
import '../data/service_repository.dart';
import '../../../core/format/fcfa_text.dart';
import '../../../core/format/error_text.dart';
import '../../../core/widgets/app_back_button.dart';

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
    String? errorText;

    final description = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setLocal) => AlertDialog(
          title: Text(
            'Demander ${service['name']?.toString() ?? 'ce service'}',
          ),
          content: TextField(
            controller: controller,
            maxLines: 4,
            onChanged: (_) {
              if (errorText != null) setLocal(() => errorText = null);
            },
            decoration: InputDecoration(
              labelText: 'Décrivez votre besoin',
              errorText: errorText,
              border: const OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Annuler'),
            ),
            FilledButton(
              onPressed: () {
                final text = controller.text.trim();
                if (text.isEmpty) {
                  setLocal(() => errorText = 'Décrivez votre besoin en quelques mots.');
                  return;
                }
                Navigator.pop(dialogContext, text);
              },
              child: const Text('Envoyer'),
            ),
          ],
        ),
      ),
    );

    controller.dispose();

    if (!mounted || description == null || description.isEmpty) return;

    try {
      await repository.createRequest(
        serviceId: service['id'].toString(),
        description: description,
      );

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Demande envoyée.')),
      );
    } catch (error) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyError(error))),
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
    // Visiteur : la base ne donne la liste qu'aux comptes connectés.
    if (ref.watch(supabaseProvider)?.auth.currentUser == null) {
      return const SignInRequiredScaffold(
        title: 'Services',
        message: 'Connectez-vous pour voir les services proposés près de chez vous.',
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Services'),
        actions: [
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
                          friendlyError(snapshot.error),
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
                                      : ' • ${fcfaOrDash(price)}'),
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
