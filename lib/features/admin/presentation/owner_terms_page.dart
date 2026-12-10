import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/providers/repository_providers.dart';
import 'admin_app_status_page.dart' show appStatusErrorLabel;

/// Retire les accents et met en minuscules, comme le serveur, pour comparer des termes.
String normalizeProhibitedTerm(String raw) {
  const from = 'àâäéèêëîïôöùûüç';
  const to = 'aaaeeeeiioouuuc';
  var s = raw.trim().toLowerCase();
  for (var i = 0; i < from.length; i++) {
    s = s.replaceAll(from[i], to[i]);
  }
  return s;
}

/// Le propriétaire gère les termes interdits dans les produits.
class OwnerTermsPage extends ConsumerStatefulWidget {
  const OwnerTermsPage({super.key});

  @override
  ConsumerState<OwnerTermsPage> createState() => _OwnerTermsPageState();
}

class _OwnerTermsPageState extends ConsumerState<OwnerTermsPage> {
  final _term = TextEditingController();
  late Future<List<Map<String, dynamic>>> _future = _load();

  @override
  void dispose() {
    _term.dispose();
    super.dispose();
  }

  Future<List<Map<String, dynamic>>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    final r = await client.rpc('owner_prohibited_terms');
    return [for (final x in (r is List ? r : const [])) if (x is Map) Map<String, dynamic>.from(x)];
  }

  Future<void> _set(String term, bool active, {String reason = 'Produit interdit'}) async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    try {
      await client.rpc('owner_set_prohibited_term',
          params: {'p_term': term, 'p_reason': reason, 'p_active': active});
      if (mounted) setState(() => _future = _load());
    } catch (e) {
      final msg = e.toString().contains('term_invalid')
          ? 'Terme invalide : 3 à 60 lettres ou chiffres.'
          : appStatusErrorLabel(e);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Termes interdits')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Un produit actif dont le nom ou la description contient un de ces termes '
            'repasse en examen et un dossier de modération est ouvert.',
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _term,
                  decoration: const InputDecoration(
                      labelText: 'Nouveau terme', border: OutlineInputBorder(), isDense: true),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: () {
                  final t = _term.text;
                  _term.clear();
                  _set(t, true);
                },
                child: const Text('Ajouter'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          FutureBuilder<List<Map<String, dynamic>>>(
            future: _future,
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snap.hasError) return Text(appStatusErrorLabel(snap.error!));
              final list = snap.data ?? const [];
              return Column(
                children: [
                  for (final t in list)
                    SwitchListTile(
                      title: Text('${t['term']}'),
                      subtitle: Text('${t['reason']}'),
                      value: t['active'] == true,
                      onChanged: (v) => _set('${t['term']}', v, reason: '${t['reason']}'),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
