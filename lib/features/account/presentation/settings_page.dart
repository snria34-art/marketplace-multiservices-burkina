import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show SupabaseClient;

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
                tile(Icons.place_outlined, 'Mes adresses', '/mes-adresses'),
                tile(Icons.notifications_outlined, 'Notifications',
                    '/notifications/preferences'),
                tile(Icons.receipt_long_outlined, 'Mes commandes', '/orders'),
                tile(Icons.support_agent, 'Service client', '/aide'),
                // Seulement pour une boutique validée : sinon la page refuse l'accès.
                if (user != null) const _SellerSpaceTile(),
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
          child: ListTile(
            leading: const Icon(Icons.logout, color: AppColors.red),
            title: const Text('Terminer ma journée'),
            subtitle: const Text('Enregistre votre heure de départ'),
            onTap: _endDay,
          ),
        );
      },
    );
  }
}

/// Vrai si le compte a une boutique validée (rôle vendeur).
Future<bool> hasSellerSpace(SupabaseClient client, String userId) async {
  final rows = await client.from('user_roles').select('role').eq('user_id', userId);
  return rows.any((row) => row['role'] == 'SELLER');
}

/// « Espace vendeur » : affiché seulement aux vendeurs validés.
class _SellerSpaceTile extends ConsumerStatefulWidget {
  const _SellerSpaceTile();

  @override
  ConsumerState<_SellerSpaceTile> createState() => _SellerSpaceTileState();
}

class _SellerSpaceTileState extends ConsumerState<_SellerSpaceTile> {
  late final Future<bool> _isSeller = _load();

  Future<bool> _load() async {
    final client = ref.read(supabaseProvider);
    final user = client?.auth.currentUser;
    if (client == null || user == null) return false;
    try {
      return await hasSellerSpace(client, user.id);
    } catch (_) {
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<bool>(
      future: _isSeller,
      builder: (context, snapshot) {
        if (snapshot.data != true) return const SizedBox.shrink();
        return ListTile(
          leading: const Icon(Icons.storefront_outlined),
          title: const Text('Espace vendeur'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push('/seller'),
        );
      },
    );
  }
}
