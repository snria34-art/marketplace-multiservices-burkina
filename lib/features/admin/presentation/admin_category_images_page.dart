import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/providers/repository_providers.dart';
import '../../catalog/presentation/widgets/category_visuals.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/format/error_text.dart';
import '../../../core/media/safe_media_picker.dart';

/// Administration → Photos des catégories : une photo par rayon (onglet
/// « Recommandés ») et par catégorie (grille de chaque rayon), comme sur
/// Pinduoduo. Photo carrée conseillée, fond blanc, objet centré.
class AdminCategoryImagesPage extends ConsumerStatefulWidget {
  const AdminCategoryImagesPage({super.key});

  @override
  ConsumerState<AdminCategoryImagesPage> createState() =>
      _AdminCategoryImagesPageState();
}

class _AdminCategoryImagesPageState
    extends ConsumerState<AdminCategoryImagesPage> {
  late Future<(List<Map<String, dynamic>>, List<Map<String, dynamic>>)>
      _future = _load();
  String? _busyId;

  Future<(List<Map<String, dynamic>>, List<Map<String, dynamic>>)>
      _load() async {
    final catalog = ref.read(catalogRepositoryProvider);
    if (catalog == null) return (const <Map<String, dynamic>>[], const <Map<String, dynamic>>[]);
    final results = await Future.wait([
      catalog.categoryTypes(),
      catalog.categories(),
    ]);
    return (results[0], results[1]);
  }

  Future<void> _change({
    required String kind,
    required String id,
    required String label,
    required bool hasImage,
  }) async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                label,
                style:
                    const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choisir une photo dans la galerie'),
              onTap: () => Navigator.pop(sheetContext, 'gallery'),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Prendre une photo'),
              onTap: () => Navigator.pop(sheetContext, 'camera'),
            ),
            if (hasImage)
              ListTile(
                leading: const Icon(Icons.delete_outline, color: AppColors.danger),
                title: const Text('Retirer la photo'),
                onTap: () => Navigator.pop(sheetContext, 'remove'),
              ),
          ],
        ),
      ),
    );
    if (action == null || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busyId = id);
    try {
      String? url;
      if (action != 'remove') {
        final photo = await pickImageSafely(
          source:
              action == 'camera' ? ImageSource.camera : ImageSource.gallery,
          maxWidth: 400,
          maxHeight: 400,
          imageQuality: 85,
        );
        if (photo == null) return;
        final bytes = await photo.readAsBytes();
        final path =
            '$kind/$id-${DateTime.now().millisecondsSinceEpoch}.jpg';
        await client.storage.from('category-media').uploadBinary(
              path,
              bytes,
              fileOptions: const FileOptions(
                contentType: 'image/jpeg',
                upsert: true,
              ),
            );
        url = client.storage.from('category-media').getPublicUrl(path);
      }
      await client.rpc('admin_set_category_image', params: {
        'p_kind': kind,
        'p_id': id,
        'p_url': url,
      });
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            url == null ? 'Photo retirée.' : 'Photo enregistrée.',
          ),
        ),
      );
      if (mounted) setState(() => _future = _load());
    } catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text('Échec de l’envoi de la photo. ${friendlyError(error)}')),
      );
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Widget _tile({
    required String kind,
    required Map<String, dynamic> item,
    required String label,
    required String fallbackEmoji,
  }) {
    final id = item['id']?.toString() ?? '';
    final image = item['image_url']?.toString();
    final hasImage = image != null && image.startsWith('http');
    return InkWell(
      onTap: _busyId != null
          ? null
          : () => _change(
                kind: kind,
                id: id,
                label: label,
                hasImage: hasImage,
              ),
      child: Column(
        children: [
          Stack(
            alignment: Alignment.center,
            children: [
              Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: hasImage
                        ? AppColors.green
                        : const Color(0xFFDDDDDD),
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                alignment: Alignment.center,
                child: hasImage
                    ? Image.network(image, fit: BoxFit.contain)
                    : Text(fallbackEmoji, style: const TextStyle(fontSize: 28)),
              ),
              if (_busyId == id) const CircularProgressIndicator(),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            label,
            maxLines: 2,
            textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Photos des catégories')),
      body: FutureBuilder<
          (List<Map<String, dynamic>>, List<Map<String, dynamic>>)>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting &&
              snapshot.data == null) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: TextButton(
                onPressed: () => setState(() => _future = _load()),
                child: const Text('Réessayer'),
              ),
            );
          }
          final (types, categories) = snapshot.data!;
          final withImage = categories
              .where((c) => (c['image_url']?.toString() ?? '').startsWith('http'))
              .length;
          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              Card(
                color: AppColors.yellowSoft,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    'Touchez une case pour ajouter sa photo. Conseil : photo '
                    'carrée, fond blanc, objet bien centré (comme Pinduoduo). '
                    'Cadre vert = photo déjà ajoutée.\n'
                    '$withImage / ${categories.length} catégories ont une photo.',
                  ),
                ),
              ),
              for (final type in types) ...[
                const SizedBox(height: 14),
                Row(
                  children: [
                    SizedBox(
                      width: 84,
                      child: _tile(
                        kind: 'type',
                        item: type,
                        label: 'Rayon',
                        fallbackEmoji: typeEmoji(type['slug']?.toString()),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        shortTypeLabel(
                          type['slug']?.toString(),
                          type['name']?.toString() ?? '',
                        ),
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                GridView.count(
                  crossAxisCount: 5,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  childAspectRatio: 0.62,
                  children: [
                    for (final category in categories.where((c) =>
                        c['category_type_id']?.toString() ==
                        type['id']?.toString()))
                      _tile(
                        kind: 'category',
                        item: category,
                        label: category['name']?.toString() ?? '',
                        fallbackEmoji: categoryEmoji(
                          category['name']?.toString() ?? '',
                          typeSlug: type['slug']?.toString(),
                        ),
                      ),
                  ],
                ),
                const Divider(),
              ],
            ],
          );
        },
      ),
    );
  }
}
