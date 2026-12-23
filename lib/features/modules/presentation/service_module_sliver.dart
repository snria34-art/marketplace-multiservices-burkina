import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../application/module_controller.dart';
import '../domain/marketplace_module.dart';
import '../../../core/theme/app_colors.dart';

class ServiceModuleSliver extends ConsumerWidget {
  const ServiceModuleSliver({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(enabledModulesProvider);

    return state.when(
      loading: () => const SliverToBoxAdapter(child: SizedBox(height: 0)),
      error: (_, _) => const SliverToBoxAdapter(child: SizedBox(height: 0)),
      data: (modules) {
        final visible = modules
            .where((module) => _supportedRoutes.contains(module.route))
            .toList();

        if (visible.isEmpty) {
          return const SliverToBoxAdapter(child: SizedBox(height: 0));
        }

        return SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
                child: Text(
                  'Modules',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              SizedBox(
                height: 94,
                child: ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  scrollDirection: Axis.horizontal,
                  itemCount: visible.length,
                  itemBuilder: (_, index) =>
                      _ModuleShortcut(module: visible[index]),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

const _supportedRoutes = <String>{
  '/restaurants',
  '/transport',
  '/mechanics',
  '/expiry',
  '/group-buy',
  '/promotions',
  '/follows',
  '/services',
  '/rides',
  '/rentals',
  '/real-estate',
  '/accommodations',
  '/events',
  '/jobs',
  '/professionals',
  '/agriculture',
  '/freight',
  '/health',
  '/beauty',
  '/home-services',
  '/digital',
  '/training',
  '/creative',
  '/parcels',
  '/marche',
};

class _ModuleShortcut extends StatelessWidget {
  const _ModuleShortcut({required this.module});

  final MarketplaceModule module;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 150,
      child: Card(
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => GoRouter.of(context).push(module.route),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(_iconFor(module.iconName)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    module.label,
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

IconData _iconFor(String? name) {
  switch (name) {
    case 'storefront':
      return Icons.storefront_outlined;
    case 'restaurant':
      return Icons.restaurant_outlined;
    case 'directions_bus':
      return Icons.directions_bus_outlined;
    case 'build':
      return Icons.build_outlined;
    case 'event_busy':
      return Icons.event_busy_outlined;
    case 'groups':
      return Icons.groups_outlined;
    case 'local_offer':
      return Icons.local_offer_outlined;
    case 'favorite':
      return Icons.favorite_outline;
    case 'handyman':
      return Icons.handyman_outlined;
    case 'directions_car':
      return Icons.directions_car_outlined;
    case 'car_rental':
      return Icons.directions_car_outlined;
    case 'home_work':
      return Icons.home_work_outlined;
    case 'hotel':
      return Icons.hotel_outlined;
    case 'event':
      return Icons.event_outlined;
    case 'work':
      return Icons.work_outline;
    case 'engineering':
      return Icons.engineering_outlined;
    case 'agriculture':
      return Icons.agriculture_outlined;
    case 'local_shipping':
      return Icons.local_shipping_outlined;
    case 'health_and_safety':
      return Icons.health_and_safety_outlined;
    case 'content_cut':
      return Icons.content_cut_outlined;
    case 'home_repair_service':
      return Icons.home_repair_service_outlined;
    case 'devices':
      return Icons.devices_outlined;
    case 'school':
      return Icons.school_outlined;
    case 'camera_alt':
      return Icons.camera_alt_outlined;
    case 'inventory_2':
      return Icons.inventory_2_outlined;
    case 'shopping_basket':
      return Icons.shopping_basket_outlined;
    default:
      return Icons.apps_outlined;
  }
}

/// Page « Tous les modules » (ouverte depuis « Moi ») : grille de 4 colonnes.
/// Les modules ne sont plus affichés sur l'accueil.
class ModulesPage extends ConsumerWidget {
  const ModulesPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(enabledModulesProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Tous les modules')),
      body: state.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => Center(
          child: TextButton.icon(
            onPressed: () => ref.invalidate(enabledModulesProvider),
            icon: const Icon(Icons.refresh),
            label: const Text('Réessayer'),
          ),
        ),
        data: (modules) {
          final visible = modules
              .where((module) => _supportedRoutes.contains(module.route))
              .toList();
          if (visible.isEmpty) {
            return const Center(child: Text('Aucun module disponible.'));
          }
          return GridView.builder(
            padding: const EdgeInsets.all(12),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 4,
              mainAxisExtent: 96,
              crossAxisSpacing: 4,
              mainAxisSpacing: 8,
            ),
            itemCount: visible.length,
            itemBuilder: (context, index) {
              final module = visible[index];
              return InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => GoRouter.of(context).push(module.route),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      _iconFor(module.iconName),
                      size: 28,
                      color: AppColors.red,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      module.label,
                      maxLines: 2,
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}
