import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/status/feature_flags.dart';

class SellerToolsPage extends ConsumerWidget {
  const SellerToolsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final flags = ref.watch(featureFlagsProvider).asData?.value ?? FeatureFlags.allOn;
    return Scaffold(
      appBar: AppBar(title: const Text('Espace vendeur')),
      body: ListView(
        children: [
          ListTile(
            leading: const Icon(Icons.dashboard_outlined),
            title: const Text('Tableau de bord'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/seller/dashboard'),
          ),
          if (flags.isOn('ai_shopping_assistant'))
            ListTile(
            leading: const Icon(Icons.auto_awesome),
            title: const Text('Assistante IA (descriptions, réponses, conseils)'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/seller/assistante-ia'),
          ),
          if (flags.isOn('shop_ai_agents'))
            ListTile(
            leading: const Icon(Icons.smart_toy_outlined),
            title: const Text('Agents de ma boutique (stock, promotions)'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/seller/agents-ia'),
          ),
          if (flags.isOn('rfq'))
            ListTile(
            leading: const Icon(Icons.request_quote_outlined),
            title: const Text('Demandes de devis (achats en gros)'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/seller/devis'),
          ),
          if (flags.isOn('samples'))
            ListTile(
              leading: const Icon(Icons.inventory_2_outlined),
              title: const Text('Échantillons'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push('/seller/echantillons'),
            ),
          ListTile(
            leading: const Icon(Icons.workspace_premium_outlined),
            title: const Text('Mon forfait (commission ou abonnement)'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/seller/forfait'),
          ),
          ListTile(
            leading: const Icon(Icons.campaign_outlined),
            title: const Text('Marketing (coupons, promotions, publicité)'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/seller/marketing'),
          ),
          ListTile(
            leading: const Icon(Icons.bolt),
            title: const Text('Ventes flash'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/seller/ventes-flash'),
          ),
          ListTile(
            leading: const Icon(Icons.badge_outlined),
            title: const Text('Informations fiscales (IFU, RCCM, régime)'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/seller/fiscal'),
          ),
          ListTile(
            leading: const Icon(Icons.summarize_outlined),
            title: const Text('Rapport du mois (comptable / impôts)'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/seller/rapport-mensuel'),
          ),
          ListTile(
            leading: const Icon(Icons.beach_access_outlined),
            title: const Text('Mode vacances (pause de la boutique)'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/seller/vacances'),
          ),
          ListTile(
            leading: const Icon(Icons.assignment_return_outlined),
            title: const Text('Retours clients'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/seller/retours'),
          ),
          ListTile(
            leading: const Icon(Icons.gavel_outlined),
            title: const Text('Litiges'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/litiges'),
          ),
          ListTile(
            leading: const Icon(Icons.forum_outlined),
            title: const Text('Messages des clients'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/discussions'),
          ),
          ListTile(
            leading: const Icon(Icons.point_of_sale),
            title: const Text('Caisse (vente en boutique)'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/caisse'),
          ),
          ListTile(
            leading: const Icon(Icons.groups_outlined),
            title: const Text('Rapport équipe'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/caisse/rapport'),
          ),
          ListTile(
            leading: const Icon(Icons.receipt_long_outlined),
            title: const Text('Commandes'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/seller/orders'),
          ),
          ListTile(
            leading: const Icon(Icons.inventory_2_outlined),
            title: const Text('Produits et stock'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/seller/products'),
          ),
          ListTile(
            leading: const Icon(Icons.storefront_outlined),
            title: const Text('Ma boutique'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/seller/shop'),
          ),
          ListTile(
            leading: const Icon(Icons.payments_outlined),
            title: const Text('Finance'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/seller/finance'),
          ),
          ListTile(
            leading: const Icon(Icons.account_balance_wallet_outlined),
            title: const Text('Demandes de paiement'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/seller/payouts'),
          ),
          if (flags.isOn('sponsored_ads'))
          ListTile(
            leading: const Icon(Icons.rocket_launch_outlined),
            title: const Text('Publicité (produits sponsorisés)'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/seller/publicite'),
          ),
          ListTile(
            leading: const Icon(Icons.notifications_active_outlined),
            title: const Text('Annonces aux abonnés'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/seller/annonces'),
          ),
          ListTile(
            leading: const Icon(Icons.campaign_outlined),
            title: const Text('Promotions'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/seller/promotions'),
          ),
          ListTile(
            leading: const Icon(Icons.local_offer_outlined),
            title: const Text('Coupons'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/seller/coupons'),
          ),
          ListTile(
            leading: const Icon(Icons.percent_outlined),
            title: const Text('Commissions'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/seller/commissions'),
          ),
          ListTile(
            leading: const Icon(Icons.people_outline),
            title: const Text('Clients'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/seller/clients'),
          ),
          ListTile(
            leading: const Icon(Icons.fact_check_outlined),
            title: const Text('Contrôle et réponses aux annonces'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/seller/moderation'),
          ),
          ListTile(
            leading: const Icon(Icons.restaurant_menu),
            title: const Text('Mon restaurant (plats et ingrédients)'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/seller/restaurant'),
          ),
          ListTile(
            leading: const Icon(Icons.question_answer_outlined),
            title: const Text('Questions des clients'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/seller/questions'),
          ),
          ListTile(
            leading: const Icon(Icons.rate_review_outlined),
            title: const Text('Avis'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/seller/reviews'),
          ),
          ListTile(
            leading: const Icon(Icons.analytics_outlined),
            title: const Text('Statistiques'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/seller/stats'),
          ),
          ListTile(
            leading: const Icon(Icons.chat_outlined),
            title: const Text('Messages administration'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/messages'),
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.settings_outlined),
            title: const Text('Paramètres vendeur'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/seller/settings'),
          ),
        ],
      ),
    );
  }
}
