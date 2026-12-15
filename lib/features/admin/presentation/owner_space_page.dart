import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/status/feature_flags.dart';
import 'admin_app_status_page.dart' show appStatusErrorLabel;

/// Nom lisible et explication de chaque interrupteur de fonction.
const ownerFeatureLabels = <String, (String, String)>{
  'group_buy': ('Achat groupé', 'Raccourci et page des achats à plusieurs.'),
  'flash_sales': ('Ventes flash', 'Raccourci et page des promotions limitées.'),
  'coupons': ('Coupons', 'Codes de réduction des clients.'),
  'referrals': ('Parrainage', 'Récompenses pour les clients invités.'),
  'daily_checkin': ('Pointage quotidien', 'Récompense pour la visite du jour.'),
  'rfq': ('Demandes de devis', 'Achats en gros sur devis.'),
  'restaurants': ('Restaurants', 'Onglet des restaurants sur l’accueil.'),
  'expiry_tab': ('Produits bientôt périmés', 'Onglet des dates courtes sur l’accueil.'),
  'cash_on_delivery': ('Paiement à la livraison', 'Option d’espèces au livreur.'),
  'ai_shopping_assistant': ('Assistante IA', 'Nécessite la clé IA côté serveur.'),
  'shop_ai_agents': ('Agents IA des boutiques', 'Stock, promotions, suggestions de réponse.'),
  'image_search': ('Recherche par photo', 'Trouver un produit avec une image.'),
  'sponsored_ads': ('Publicité vendeur', 'Produits sponsorisés.'),
  'resellers': ('Revendeurs', 'Sélection de produits à revendre avec sa marge.'),
  'price_tiers': ('Prix par paliers', 'Tarifs de gros selon la quantité.'),
  'samples': ('Échantillons', 'Demander un échantillon avant un achat en gros.'),
  'pickup_points': ('Points relais', 'Retrait des colis chez un commerçant.'),
  'voice_messages': ('Messages vocaux', 'Chat vocal client et boutique.'),
  'video_products': ('Vidéos produits', 'Vidéos courtes sur les fiches.'),
  'live_shopping': ('Vente en direct', 'Présentations en direct.'),
  'orchard_game': ('Verger à gains', 'Jeu de récompenses.'),
  'subscription_plan': ('Abonnement fidélité', 'Avantages mensuels payants.'),
  'delivery_guarantee': ('Garantie de livraison', 'Compensation fixe en cas de retard.'),
};

/// Vérifications et décisions en attente : (texte, nombre, écran).
/// Seuls les nombres positifs sont listés.
List<(String, int, String)> ownerTodoItems(Map<String, dynamic> overview) {
  const defs = <(String, String, String)>[
    ('sellers_pending', 'Vendeurs et fournisseurs à vérifier', '/admin/partenaires'),
    ('couriers_pending', 'Livreurs à vérifier', '/admin/partenaires'),
    ('kyc_pending', 'Pièces d’identité à examiner', '/admin/partenaires'),
    ('ifu_pending', 'Numéros fiscaux (IFU) à valider', '/admin/partenaires'),
    ('disputes_open', 'Litiges ouverts', '/admin/litiges'),
    ('refunds_pending', 'Remboursements en attente', '/admin/refunds'),
  ];
  return [
    for (final d in defs)
      if ((int.tryParse('${overview[d.$1]}') ?? 0) > 0)
        (d.$2, int.parse('${overview[d.$1]}'), d.$3),
  ];
}

/// Espace du propriétaire : vérifications à faire et fonctions à activer ou couper.
class OwnerSpacePage extends ConsumerStatefulWidget {
  const OwnerSpacePage({super.key});

  @override
  ConsumerState<OwnerSpacePage> createState() => _OwnerSpacePageState();
}

class _OwnerSpacePageState extends ConsumerState<OwnerSpacePage> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic> _overview = const {};
  Map<String, bool> _flags = const {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    setState(() => _loading = true);
    try {
      final o = await client.rpc('owner_overview');
      Object? f;
      try {
        f = await client.rpc('get_feature_flags');
      } catch (_) {
        f = null;
      }
      if (!mounted) return;
      setState(() {
        _overview = o is Map ? Map<String, dynamic>.from(o) : const {};
        _flags = {
          for (final e in ownerFeatureLabels.keys)
            e: FeatureFlags.fromJson(f).isOn(e),
        };
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = appStatusErrorLabel(e);
        _loading = false;
      });
    }
  }

  Future<void> _toggle(String key, bool value) async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    final before = _flags[key] ?? true;
    setState(() => _flags = {..._flags, key: value});
    try {
      await client.rpc('owner_set_feature_flag', params: {'p_key': key, 'p_enabled': value});
      ref.invalidate(featureFlagsProvider);
    } catch (e) {
      if (!mounted) return;
      setState(() => _flags = {..._flags, key: before});
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(appStatusErrorLabel(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final todo = ownerTodoItems(_overview);
    return Scaffold(
      appBar: AppBar(title: const Text('Espace propriétaire')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!)))
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    children: [
                      const Padding(
                        padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
                        child: Text('À vérifier', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                      ),
                      if (todo.isEmpty)
                        const ListTile(
                          leading: Icon(Icons.check_circle_outline),
                          title: Text('Rien en attente.'),
                        ),
                      for (final t in todo)
                        ListTile(
                          leading: CircleAvatar(child: Text('${t.$2}')),
                          title: Text(t.$1),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => context.push(t.$3),
                        ),
                      const Divider(),
                      const Padding(
                        padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
                        child: Text('Fonctions de l’App', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                      ),
                      for (final e in ownerFeatureLabels.entries)
                        SwitchListTile(
                          title: Text(e.value.$1),
                          subtitle: Text(e.value.$2),
                          value: _flags[e.key] ?? true,
                          onChanged: (v) => _toggle(e.key, v),
                        ),
                      const Divider(),
                      ListTile(
                        leading: const Icon(Icons.storefront_outlined),
                        title: const Text('Points relais'),
                        subtitle: const Text('Ajouter un commerce et son responsable.'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => context.push('/admin/points-relais'),
                      ),
                      ListTile(
                        leading: const Icon(Icons.block_outlined),
                        title: const Text('Termes interdits'),
                        subtitle: const Text('Armes, drogues, faux documents : examen automatique.'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => context.push('/admin/termes-interdits'),
                      ),
                      ListTile(
                        leading: const Icon(Icons.workspace_premium_outlined),
                        title: const Text('Forfaits des vendeurs'),
                        subtitle: const Text('Abonnement mensuel ou pourcentage, paiements reçus.'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => context.push('/admin/forfaits'),
                      ),
                      ListTile(
                        leading: const Icon(Icons.local_shipping_outlined),
                        title: const Text('Prix de livraison'),
                        subtitle: const Text('Fixer, modifier, activer ou désactiver les tarifs.'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => context.push('/admin/prix-livraison'),
                      ),
                      ListTile(
                        leading: const Icon(Icons.gavel_outlined),
                        title: const Text('Sanctions vendeurs'),
                        subtitle: const Text('Avertissement, suspension ou fermeture d’une boutique.'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => context.push('/admin/sanctions'),
                      ),
                      ListTile(
                        leading: const Icon(Icons.timer_outlined),
                        title: const Text('Délais des litiges'),
                        subtitle: const Text('Litiges en retard : vendeur sans réponse ou arbitrage.'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => context.push('/admin/retards-litiges'),
                      ),
                      const SizedBox(height: 24),
                    ],
                  ),
                ),
    );
  }
}
