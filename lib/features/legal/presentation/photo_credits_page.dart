import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/app_colors.dart';

/// Crédits des photos des rayons, des catégories et des articles d'exemple
/// (Wikimedia Commons).
/// Chaque ligne ouvre la page de la photo, qui donne son auteur.
class PhotoCreditsPage extends StatefulWidget {
  const PhotoCreditsPage({super.key});

  @override
  State<PhotoCreditsPage> createState() => _PhotoCreditsPageState();
}

class _PhotoCreditsPageState extends State<PhotoCreditsPage> {
  late final Future<List<Map<String, String>>> _future = _load();

  Future<List<Map<String, String>>> _load() async {
    final byFile = <String, String>{};
    for (final asset in const [
      'assets/catalog/credits.json',
      'assets/catalog/credits_articles.json',
    ]) {
      final raw = await rootBundle.loadString(asset);
      final rows = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
      for (final r in rows) {
        byFile[r['file'] as String] = r['licence'] as String;
      }
    }
    final files = byFile.keys.toList()..sort();
    return [
      for (final f in files) {'file': f, 'licence': byFile[f]!},
    ];
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Crédits photos')),
      body: FutureBuilder<List<Map<String, String>>>(
        future: _future,
        builder: (context, snap) {
          final items = snap.data;
          if (items == null) {
            return const Center(child: CircularProgressIndicator());
          }
          return ListView.builder(
            itemCount: items.length + 1,
            itemBuilder: (context, i) {
              if (i == 0) {
                return const Padding(
                  padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: Text(
                    'Les photos des rayons, des catégories et des articles '
                    "d'exemple viennent de Wikimedia Commons. Elles ont été "
                    'recadrées, et un logo de marque a été effacé sur une photo. '
                    'Touchez une photo pour voir son auteur et sa licence.',
                    style: TextStyle(color: AppColors.textMuted),
                  ),
                );
              }
              final item = items[i - 1];
              final file = item['file']!;
              return ListTile(
                dense: true,
                title: Text(file, maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: Text(item['licence']!),
                trailing: const Icon(Icons.open_in_new, size: 18),
                onTap: () => launchUrl(
                  Uri.https(
                    'commons.wikimedia.org',
                    '/wiki/File:${file.replaceAll(' ', '_')}',
                  ),
                  mode: LaunchMode.externalApplication,
                ),
              );
            },
          );
        },
      ),
    );
  }
}
