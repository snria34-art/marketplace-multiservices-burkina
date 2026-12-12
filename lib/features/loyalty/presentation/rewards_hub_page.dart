import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import '../../growth/presentation/growth_pages.dart' show DailyRewardsCard;

/// Entrées du hub « Avantages » (libellé, description, route).
const rewardsHubEntries = <(String, String, String)>[
  ('Mes coupons', 'Réductions disponibles sur vos achats', '/mes-coupons'),
  ('Parrainage', 'Invitez vos proches avec votre code', '/parrainage'),
  ('Portefeuille', 'Votre solde et vos mouvements', '/portefeuille'),
];

class RewardsHubPage extends StatelessWidget {
  const RewardsHubPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Mes avantages')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const DailyRewardsCard(),
          const SizedBox(height: 12),
          for (final e in rewardsHubEntries)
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
