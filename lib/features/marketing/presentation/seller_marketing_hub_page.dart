import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/status/feature_flags.dart';

/// Entrées du hub marketing vendeur : (titre, description, route, interrupteur éventuel).
const sellerMarketingEntries = <(String, String, String, String?)>[
  ('Coupons', 'Créez des codes de réduction', '/seller/coupons', null),
  ('Promotions', 'Baissez le prix de vos produits', '/seller/promotions', null),
  ('Ventes flash', 'Offres limitées dans le temps', '/seller/ventes-flash', 'flash_sales'),
  ('Publicité', 'Sponsorisez un produit sur l’accueil', '/seller/publicite', 'sponsored_ads'),
  ('Annonces aux abonnés', 'Informez ceux qui suivent votre boutique', '/seller/annonces', null),
  ('Mes clients', 'Vos acheteurs réguliers', '/seller/clients', null),
  ('Avis', 'Répondez aux avis de vos clients', '/seller/reviews', null),
];

/// Entrées visibles selon les interrupteurs du propriétaire.
List<(String, String, String, String?)> visibleMarketingEntries(FeatureFlags flags) => [
      for (final e in sellerMarketingEntries)
        if (e.$4 == null || flags.isOn(e.$4!)) e,
    ];

class SellerMarketingHubPage extends ConsumerWidget {
  const SellerMarketingHubPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final flags = ref.watch(featureFlagsProvider).asData?.value ?? FeatureFlags.allOn;
    return Scaffold(
      appBar: AppBar(title: const Text('Marketing')),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          for (final e in visibleMarketingEntries(flags))
            Card(
              child: ListTile(
                title: Text(e.$1),
                subtitle: Text(e.$2),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push(e.$3),
              ),
            ),
        ],
      ),
    );
  }
}
