import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/security/personal_code.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/format/error_text.dart';

class LegalTextPage extends StatelessWidget {
  const LegalTextPage({super.key, required this.title, required this.text});

  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: SelectableText(text.trim(), style: const TextStyle(height: 1.4)),
      ),
    );
  }
}

/// Paramètres de confidentialité : textes légaux et suppression du compte.
class PrivacySettingsPage extends ConsumerStatefulWidget {
  const PrivacySettingsPage({super.key});

  @override
  ConsumerState<PrivacySettingsPage> createState() => _PrivacySettingsPageState();
}

class _PrivacySettingsPageState extends ConsumerState<PrivacySettingsPage> {
  late Future<Map<String, dynamic>?> _future = _load();

  Future<Map<String, dynamic>?> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null || client.auth.currentUser == null) return null;
    final r = await client.rpc('my_account_deletion');
    return r is Map ? Map<String, dynamic>.from(r) : null;
  }

  Future<void> _request() async {
    final reason = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Supprimer mon compte'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Vos données personnelles seront effacées. Les commandes et pièces comptables '
              'sont conservées de façon anonyme, comme la loi l’exige. Les commandes, litiges '
              'ou remboursements en cours doivent d’abord être terminés.',
            ),
            TextField(
              controller: reason,
              decoration: const InputDecoration(labelText: 'Motif (facultatif)'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.pop(d, true),
            child: const Text('Demander la suppression'),
          ),
        ],
      ),
    );
    final text = reason.text.trim();
    reason.dispose();
    if (ok != true || !mounted) return;
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    try {
      await client.rpc('request_account_deletion', params: {'p_reason': text});
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Demande envoyée. Elle est traitée sous 30 jours au plus.')));
      setState(() => _future = _load());
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Demande non envoyée. Vérifiez la connexion et réessayez.')));
      }
    }
  }

  Future<void> _cancel() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    try {
      await client.rpc('cancel_account_deletion');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Demande de suppression annulée. Votre compte est conservé.')));
      setState(() => _future = _load());
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Annulation impossible. Vérifiez la connexion et réessayez.')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Conditions, règlement et confidentialité')),
      body: ListView(
        children: [
          ListTile(
            leading: const Icon(Icons.description_outlined),
            title: const Text('Conditions générales'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/legal/cgu'),
          ),
          ListTile(
            leading: const Icon(Icons.privacy_tip_outlined),
            title: const Text('Politique de confidentialité'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/legal/confidentialite'),
          ),
          ListTile(
            leading: const Icon(Icons.gavel_outlined),
            title: const Text('Règlement de la marketplace'),
            subtitle: const Text('Règles pour clients, boutiques, prestataires et livreurs'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/legal/reglement'),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('Crédits photos'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/legal/credits-photos'),
          ),
          const Divider(),
          FutureBuilder<Map<String, dynamic>?>(
            future: _future,
            builder: (context, snap) {
              final r = snap.data;
              if (r != null && r['status'] == 'PENDING') {
                return ListTile(
                  leading: const Icon(Icons.hourglass_top, color: AppColors.warning),
                  title: const Text('Suppression demandée'),
                  subtitle: const Text('Votre demande est en cours de traitement.'),
                  trailing: TextButton(onPressed: _cancel, child: const Text('Annuler')),
                );
              }
              return ListTile(
                leading: const Icon(Icons.delete_forever_outlined, color: AppColors.danger),
                title: const Text('Supprimer mon compte', style: TextStyle(color: AppColors.danger)),
                subtitle: r != null && r['status'] == 'REFUSED'
                    ? Text('Demande précédente reportée : ${r['admin_note'] ?? ''}')
                    : null,
                onTap: _request,
              );
            },
          ),
        ],
      ),
    );
  }
}

/// Admin : demandes de suppression de compte.
class AdminAccountDeletionsPage extends ConsumerStatefulWidget {
  const AdminAccountDeletionsPage({super.key});

  @override
  ConsumerState<AdminAccountDeletionsPage> createState() => _AdminAccountDeletionsPageState();
}

class _AdminAccountDeletionsPageState extends ConsumerState<AdminAccountDeletionsPage> {
  late Future<List<Map<String, dynamic>>> _future = _load();

  Future<List<Map<String, dynamic>>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    final d = await client.rpc('admin_account_deletions');
    return [for (final x in (d is List ? d : const [])) if (x is Map) Map<String, dynamic>.from(x)];
  }

  Future<void> _process(Map<String, dynamic> r, bool approve) async {
    final note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(approve ? 'Anonymiser ce compte ?' : 'Reporter la suppression'),
        content: TextField(
          controller: note,
          decoration: InputDecoration(labelText: approve ? 'Note (facultatif)' : 'Motif expliqué au client'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Valider')),
        ],
      ),
    );
    final n = note.text.trim();
    note.dispose();
    if (ok != true || !mounted) return;
    final confirmed = await confirmWithPersonalCode(context, ref,
        reason: 'Traitement d’une suppression de compte : confirmez avec votre code.');
    if (!confirmed || !mounted) return;
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    try {
      await client.rpc('admin_process_account_deletion',
          params: {'p_request_id': r['id'], 'p_approve': approve, 'p_note': n});
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(approve ? 'Compte anonymisé.' : 'Demande reportée.')));
      setState(() => _future = _load());
    } catch (e) {
      if (!mounted) return;
      final t = e.toString();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(t.contains('account_deletion_blocked')
            ? 'Impossible pour l’instant : il reste des éléments en cours.'
            : t.contains('note_required')
                ? 'Expliquez le motif au client.'
                : friendlyError(e)),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Suppressions de compte')),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) return Center(child: Text(friendlyError(snap.error)));
          final list = snap.data ?? const [];
          if (list.isEmpty) return const Center(child: Text('Aucune demande en attente.'));
          return ListView(
            children: [
              for (final r in list)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${r['name'] ?? 'Utilisateur'} · ${r['phone'] ?? ''}',
                            style: const TextStyle(fontWeight: FontWeight.w700)),
                        if (r['reason'] != null) Text('Motif : ${r['reason']}'),
                        for (final b in (r['blockers'] as List? ?? const []))
                          Text('• $b', style: const TextStyle(color: AppColors.danger)),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            TextButton(onPressed: () => _process(r, false), child: const Text('Reporter')),
                            FilledButton(
                              onPressed: (r['blockers'] as List? ?? const []).isEmpty
                                  ? () => _process(r, true)
                                  : null,
                              child: const Text('Anonymiser'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
