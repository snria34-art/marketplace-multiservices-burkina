import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/widgets/account_session_action_button.dart';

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
                tile(Icons.notifications_outlined, 'Notifications',
                    '/notifications/preferences'),
                tile(Icons.receipt_long_outlined, 'Mes commandes', '/orders'),
                tile(Icons.support_agent, 'Service client', '/messages'),
                tile(Icons.storefront_outlined, 'Espace vendeur', '/seller'),
              ],
            ),
          ),
          const SizedBox(height: 8),
          if (user != null)
            const Material(
              color: Colors.white,
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Center(child: AccountSessionActionButton()),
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
