import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/providers/repository_providers.dart';
import '../../../../core/theme/app_colors.dart';

/// Favoris de la personne connectée, chargés une fois et partagés par
/// tous les cœurs des cartes produits.
class FavoriteStore {
  FavoriteStore._();

  static final ids = ValueNotifier<Set<String>>(<String>{});
  static String? _loadedFor;
  static Future<void>? _loading;

  static Future<void> ensureLoaded(dynamic client) {
    final user = client?.auth.currentUser;
    if (user == null) {
      _loadedFor = null;
      if (ids.value.isNotEmpty) ids.value = <String>{};
      return Future.value();
    }
    if (_loadedFor == user.id) return _loading ?? Future.value();
    _loadedFor = user.id;
    return _loading = () async {
      try {
        final rows = await client
            .from('product_favorites')
            .select('product_id')
            .eq('user_id', user.id)
            .limit(500);
        ids.value = {
          for (final r in rows as List)
            if (r is Map && r['product_id'] != null) '${r['product_id']}',
        };
      } catch (_) {
        _loadedFor = null; // nouvel essai au prochain affichage
      }
    }();
  }

  static void set(String productId, bool favorite) {
    final next = {...ids.value};
    favorite ? next.add(productId) : next.remove(productId);
    ids.value = next;
  }
}

/// Cœur « favori » posé sur une carte produit.
class FavoriteHeart extends ConsumerStatefulWidget {
  const FavoriteHeart({super.key, required this.productId, this.size = 32});

  final String productId;
  final double size;

  @override
  ConsumerState<FavoriteHeart> createState() => _FavoriteHeartState();
}

class _FavoriteHeartState extends ConsumerState<FavoriteHeart> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    FavoriteStore.ensureLoaded(ref.read(supabaseProvider));
  }

  Future<void> _toggle(bool current) async {
    final client = ref.read(supabaseProvider);
    if (client == null || client.auth.currentUser == null) {
      context.push('/auth');
      return;
    }
    if (_busy) return;
    _busy = true;
    FavoriteStore.set(widget.productId, !current); // affichage immédiat
    try {
      await client.rpc('toggle_product_favorite',
          params: {'p_product_id': widget.productId});
    } catch (_) {
      FavoriteStore.set(widget.productId, current);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Favori non enregistré. Réessayez.')),
        );
      }
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Set<String>>(
      valueListenable: FavoriteStore.ids,
      builder: (context, ids, _) {
        final on = ids.contains(widget.productId);
        return Tooltip(
          message: on ? 'Retirer des favoris' : 'Ajouter aux favoris',
          child: Material(
            color: Colors.white.withValues(alpha: 0.92),
            shape: const CircleBorder(),
            elevation: 1,
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () => _toggle(on),
              child: SizedBox(
                width: widget.size,
                height: widget.size,
                child: Icon(
                  on ? Icons.favorite : Icons.favorite_border,
                  size: widget.size * 0.58,
                  color: on ? AppColors.red : AppColors.ink,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
