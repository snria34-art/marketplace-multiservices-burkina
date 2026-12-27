import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/security/personal_code.dart';
import '../../../core/widgets/account_session_action_button.dart';
import '../../../core/theme/app_colors.dart';

/// Paramètres du compte. La déconnexion est ici, en bas de page.
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(supabaseProvider)?.auth.currentUser;

    Widget tile(IconData icon, String label, String route) => ListTile(
          leading: Icon(icon),
          title: Text(label),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push(route),
        );

    return Scaffold(
      backgroundColor: const Color(0xFFF4F4F4),
      appBar: AppBar(title: const Text('Paramètres')),
      body: ListView(
        children: [
          const SizedBox(height: 8),
          Material(
            color: Colors.white,
            child: Column(
              children: [
                tile(Icons.person_outline, 'Mon profil et mot de passe', '/profil'),
                if (user != null)
                  tile(Icons.alternate_email, 'E-mail ou téléphone de connexion',
                      '/profil/connexion'),
                tile(Icons.place_outlined, 'Mes adresses', '/mes-adresses'),
                tile(Icons.notifications_outlined, 'Notifications',
                    '/notifications/preferences'),
                tile(Icons.receipt_long_outlined, 'Mes commandes', '/orders'),
                tile(Icons.support_agent, 'Service client', '/aide'),
                // Seulement pour une boutique validée : sinon la page refuse l'accès.
                if (user != null) const _ProSpacesTiles(),
                tile(Icons.handshake_outlined, 'Devenir fournisseur ou livreur', '/partenaire'),
                tile(Icons.apps, 'Tous les services', '/modules'),
                tile(Icons.privacy_tip_outlined, 'Confidentialité et conditions', '/confidentialite'),
              ],
            ),
          ),
          const SizedBox(height: 8),
          if (user != null) const _EndDayTile(),
          const SizedBox(height: 8),
          if (user != null)
            const Material(
              color: Colors.white,
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Center(child: AccountSessionActionButton(showLabel: true)),
              ),
            )
          else
            Material(
              color: Colors.white,
              child: ListTile(
                leading: const Icon(Icons.login),
                title: const Text('Se connecter'),
                onTap: () => context.push('/auth'),
              ),
            ),
        ],
      ),
    );
  }
}

/// « Terminer ma journée » : visible seulement pour les comptes professionnels.
class _EndDayTile extends ConsumerStatefulWidget {
  const _EndDayTile();

  @override
  ConsumerState<_EndDayTile> createState() => _EndDayTileState();
}

class _EndDayTileState extends ConsumerState<_EndDayTile> {
  late final Future<Map<String, dynamic>?> _status = _load();

  Future<Map<String, dynamic>?> _load() async {
    try {
      return await ref.read(personalCodeRepositoryProvider)?.status();
    } catch (_) {
      return null;
    }
  }

  Future<void> _changeCode() async {
    final current = TextEditingController();
    final next = TextEditingController();
    final again = TextEditingController();
    String? error;
    final codes = await showDialog<(String, String)>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setD) {
          InputDecoration deco(String label) => InputDecoration(labelText: label, counterText: '');
          Widget field(TextEditingController c, String label) => TextField(
                controller: c,
                obscureText: true,
                keyboardType: TextInputType.number,
                maxLength: 6,
                decoration: deco(label),
              );
          return AlertDialog(
            title: const Text('Changer mon code personnel'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                field(current, 'Code actuel'),
                field(next, 'Nouveau code (6 chiffres)'),
                field(again, 'Répéter le nouveau code'),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(error!, style: const TextStyle(color: AppColors.red)),
                  ),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(d), child: const Text('Annuler')),
              FilledButton(
                onPressed: () {
                  final problem = newPersonalCodeProblem(current.text, next.text, again.text);
                  if (problem != null) {
                    setD(() => error = problem);
                    return;
                  }
                  Navigator.pop(d, (current.text.trim(), next.text.trim()));
                },
                child: const Text('Changer'),
              ),
            ],
          );
        },
      ),
    );
    current.dispose();
    next.dispose();
    again.dispose();
    if (codes == null || !mounted) return;
    try {
      await ref.read(personalCodeRepositoryProvider)?.setCode(codes.$2, currentCode: codes.$1);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Code personnel changé.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(personalCodeError(error))),
      );
    }
  }

  Future<void> _endDay() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Terminer ma journée ?'),
        content: const Text(
          'Votre heure de départ est enregistrée et l’App se verrouille.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Terminer'),
          ),
        ],
      ),
    );
    if (sure != true) return;
    try {
      await ref.read(personalCodeRepositoryProvider)?.endMyWorkDay();
      personalCodeRelock.value++;
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(personalCodeError(error))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>?>(
      future: _status,
      builder: (context, snapshot) {
        if (snapshot.data?['required'] != true) return const SizedBox.shrink();
        return Material(
          color: Colors.white,
          child: Column(
            children: [
              if (snapshot.data?['has_code'] == true)
                ListTile(
                  leading: const Icon(Icons.password),
                  title: const Text('Changer mon code personnel'),
                  onTap: _changeCode,
                ),
              ListTile(
                leading: const Icon(Icons.logout, color: AppColors.red),
                title: const Text('Terminer ma journée'),
                subtitle: const Text('Enregistre votre heure de départ'),
                onTap: _endDay,
              ),
            ],
          ),
        );
      },
    );
  }
}


/// Espaces professionnels du compte (vendeur, livreur, agents) et
/// vérification d'identité : affichés seulement à ceux qui y ont droit.
class _ProSpacesTiles extends ConsumerStatefulWidget {
  const _ProSpacesTiles();

  @override
  ConsumerState<_ProSpacesTiles> createState() => _ProSpacesTilesState();
}

class _ProSpacesTilesState extends ConsumerState<_ProSpacesTiles> {
  late final Future<List<(IconData, String, String)>> _tiles = _load();

  Future<List<(IconData, String, String)>> _load() async {
    final client = ref.read(supabaseProvider);
    final user = client?.auth.currentUser;
    if (client == null || user == null) return const [];
    final roles = <String>{};
    var market = false;
    var transport = false;
    var relay = false;
    try {
      final rows = await client.from('user_roles').select('role').eq('user_id', user.id);
      roles.addAll(rows.map((r) => '${r['role']}'));
    } catch (_) {}
    try {
      final m = await client.rpc('my_market_agent');
      market = m is Map && m['status'] == 'APPROVED';
    } catch (_) {}
    try {
      final t = await client.rpc('my_transport_agents');
      transport = t is List &&
          t.any((a) => a is Map && a['status'] == 'APPROVED' && a['kind'] != 'MARKET');
    } catch (_) {}
    try {
      final r = await client.rpc('my_relay_point');
      relay = r is Map && r['id'] != null;
    } catch (_) {}
    return proSpaceTiles(
      roles: roles,
      marketAgent: market,
      transportAgent: transport,
      relayOperator: relay,
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<(IconData, String, String)>>(
      future: _tiles,
      builder: (context, snapshot) {
        final tiles = snapshot.data ?? const [];
        return Column(
          children: [
            for (final t in tiles)
              ListTile(
                leading: Icon(t.$1),
                title: Text(t.$2),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push(t.$3),
              ),
          ],
        );
      },
    );
  }
}

/// Lignes « espace pro » à montrer selon les rôles du compte.
List<(IconData, String, String)> proSpaceTiles({
  required Set<String> roles,
  bool marketAgent = false,
  bool transportAgent = false,
  bool relayOperator = false,
}) {
  final pro = roles.contains('SELLER') || roles.contains('COURIER') ||
      roles.contains('DELIVERY_CHIEF') || marketAgent || transportAgent;
  return [
    if (roles.contains('SELLER')) (Icons.storefront_outlined, 'Espace vendeur', '/seller'),
    if (roles.contains('COURIER')) (Icons.two_wheeler, 'Espace livreur', '/courier'),
    if (roles.contains('DELIVERY_CHIEF'))
      (Icons.local_shipping_outlined, 'Mon entreprise de livraison', '/entreprise-livraison'),
    if (marketAgent) (Icons.shopping_basket_outlined, 'Espace agent marché', '/agent-marche'),
    if (transportAgent) (Icons.directions_car_outlined, 'Espace agent transport', '/agent-transport'),
    if (relayOperator) (Icons.inventory_2_outlined, 'Espace point relais', '/relais'),
    if (pro) (Icons.badge_outlined, 'Vérification d’identité', '/identite'),
  ];
}

/// Contrôle avant d'envoyer un changement de code personnel ; null = valide.
String? newPersonalCodeProblem(String current, String next, String again) {
  final six = RegExp(r'^\d{6}$');
  if (!six.hasMatch(current.trim())) return 'Saisissez votre code actuel (6 chiffres).';
  if (!six.hasMatch(next.trim())) return 'Le nouveau code doit contenir 6 chiffres.';
  if (next.trim() != again.trim()) return 'Les deux nouveaux codes sont différents.';
  if (next.trim() == current.trim()) return 'Choisissez un code différent de l’ancien.';
  return null;
}
