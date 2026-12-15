import 'package:supabase_flutter/supabase_flutter.dart';

/// Libellé du rôle d’administration réservé au propriétaire.
/// Même valeur que `private.is_owner()` côté base de données.
const platformOwnerRoleName = 'Propriétaire';

/// Vrai seulement pour un administrateur actif ayant le rôle « Propriétaire ».
///
/// La finance, les remboursements et l’espace propriétaire sont déjà refusés
/// par le serveur aux autres administrateurs. Ce contrôle évite seulement
/// d’afficher des écrans qui échoueraient. En cas d’erreur, il renvoie faux.
Future<bool> isPlatformOwner(SupabaseClient client) async {
  final user = client.auth.currentUser;
  if (user == null) return false;
  try {
    final row = await client
        .from('admin_users')
        .select('admin_roles(name)')
        .eq('user_id', user.id)
        .eq('active', true)
        .maybeSingle();
    final role = row?['admin_roles'];
    return role is Map && role['name'] == platformOwnerRoleName;
  } catch (_) {
    return false;
  }
}
