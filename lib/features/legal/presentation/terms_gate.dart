import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../legal_texts.dart';
import 'legal_pages.dart';

/// Avant une commande : si le compte n’a pas accepté la version en cours des
/// conditions générales et du règlement, demande l’acceptation et l’enregistre.
/// Renvoie vrai quand la commande peut continuer.
Future<bool> ensureCurrentTermsAccepted(
  BuildContext context,
  SupabaseClient? client,
) async {
  final user = client?.auth.currentUser;
  if (client == null || user == null) return true;
  if (!needsTermsReacceptance(user.userMetadata)) return true;

  final accepted = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const TermsReacceptanceDialog(),
  );
  if (accepted != true) return false;

  try {
    await client.auth.updateUser(
      UserAttributes(
        data: {
          'terms_version': kTermsVersion,
          'rules_version': kRulesVersion,
          'terms_accepted_at': DateTime.now().toUtc().toIso8601String(),
        },
      ),
    );
    return true;
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Votre acceptation n’a pas pu être enregistrée. Vérifiez la connexion et réessayez.',
          ),
        ),
      );
    }
    return false;
  }
}

/// Fenêtre qui présente la nouvelle version et demande de l’accepter.
class TermsReacceptanceDialog extends StatefulWidget {
  const TermsReacceptanceDialog({super.key});

  @override
  State<TermsReacceptanceDialog> createState() =>
      _TermsReacceptanceDialogState();
}

class _TermsReacceptanceDialogState extends State<TermsReacceptanceDialog> {
  bool _accept = false;

  void _open(String title, String text) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => LegalTextPage(title: title, text: text),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Nouvelles conditions'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Les conditions générales et le règlement de la marketplace ont '
              'changé. Pour passer commande, lisez-les puis acceptez-les.',
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                TextButton(
                  onPressed: () =>
                      _open('Conditions générales', kTermsText),
                  child: const Text('Lire les conditions'),
                ),
                TextButton(
                  onPressed: () =>
                      _open('Règlement de la marketplace', kRulesText),
                  child: const Text('Lire le règlement'),
                ),
              ],
            ),
            CheckboxListTile(
              key: const Key('terms-reaccept-checkbox'),
              value: _accept,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              onChanged: (v) => setState(() => _accept = v ?? false),
              title: const Text(
                'J’accepte les conditions générales et le règlement',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Plus tard'),
        ),
        FilledButton(
          key: const Key('terms-reaccept-button'),
          onPressed: _accept ? () => Navigator.of(context).pop(true) : null,
          child: const Text('Accepter'),
        ),
      ],
    );
  }
}
