import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/providers/repository_providers.dart';
import '../../../../core/status/feature_flags.dart';

/// Recherche par photo : choisit une photo (appareil ou galerie), la réduit,
/// demande les mots-clés à la fonction `search-by-image` et les renvoie.
/// Retourne `null` si l'utilisateur annule ou si rien n'a été reconnu.
Future<String?> searchByImage(
  BuildContext context,
  SupabaseClient? client,
) async {
  final messenger = ScaffoldMessenger.of(context);
  if (client == null || client.auth.currentUser == null) {
    messenger.showSnackBar(
      SnackBar(
        content: const Text('Connectez-vous pour chercher avec une photo.'),
        action: SnackBarAction(
          label: 'Se connecter',
          onPressed: () => context.push('/auth'),
        ),
      ),
    );
    return null;
  }

  final source = await showModalBottomSheet<ImageSource>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              'Chercher un produit avec une photo',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('Prendre une photo'),
            onTap: () => Navigator.pop(sheetContext, ImageSource.camera),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('Choisir dans la galerie'),
            onTap: () => Navigator.pop(sheetContext, ImageSource.gallery),
          ),
        ],
      ),
    ),
  );
  if (source == null) return null;

  XFile? photo;
  try {
    photo = await ImagePicker().pickImage(
      source: source,
      maxWidth: 768,
      maxHeight: 768,
      imageQuality: 70,
    );
  } catch (_) {
    messenger.showSnackBar(
      const SnackBar(content: Text('Impossible d\'ouvrir l\'appareil photo.')),
    );
    return null;
  }
  if (photo == null) return null;

  messenger.showSnackBar(
    const SnackBar(
      content: Text('Analyse de la photo…'),
      duration: Duration(seconds: 20),
    ),
  );
  try {
    final bytes = await photo.readAsBytes();
    final response = await client.functions.invoke(
      'search-by-image',
      body: {'image_base64': base64Encode(bytes)},
    );
    messenger.hideCurrentSnackBar();
    final data = response.data;
    final query = data is Map ? (data['query'] ?? '').toString().trim() : '';
    if (query.isEmpty) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Produit non reconnu. Essayez une photo plus nette.'),
        ),
      );
      return null;
    }
    return query;
  } on FunctionException catch (error) {
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          error.status == 503 || error.status == 404
              ? 'La recherche par photo sera bientôt disponible.'
              : 'Recherche par photo impossible pour le moment.',
        ),
      ),
    );
    return null;
  } catch (_) {
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      const SnackBar(
        content: Text('Recherche par photo impossible. Vérifiez la connexion.'),
      ),
    );
    return null;
  }
}

/// Vrai si la recherche par photo est configurée côté serveur. Un appel à vide
/// reçoit 503 tant que la clé IA est absente ; toute autre réponse (ou une
/// panne réseau) laisse le bouton visible.
final imageSearchAvailableProvider = FutureProvider<bool>((ref) async {
  final client = ref.watch(supabaseProvider);
  if (client == null) return true;
  try {
    await client.functions.invoke('search-by-image', body: const {});
    return true;
  } on FunctionException catch (error) {
    return !(error.status == 503 || error.status == 404);
  } catch (_) {
    return true;
  }
});

/// Vrai si le bouton « Chercher avec une photo » doit être caché : le propriétaire
/// l'a coupé (drapeau image_search), ou le serveur n'est pas configuré.
bool imageSearchHidden(WidgetRef ref) {
  final flags = ref.watch(featureFlagsProvider).asData?.value ?? FeatureFlags.allOn;
  if (!flags.isOn('image_search')) return true;
  return ref.watch(imageSearchAvailableProvider).asData?.value == false;
}
