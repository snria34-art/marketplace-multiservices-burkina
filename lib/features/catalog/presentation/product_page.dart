import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/security/security_messages.dart';
import '../../../core/format/fcfa_text.dart';
import '../../../core/format/weight_text.dart';
import '../../../core/widgets/app_error_view.dart';
import 'widgets/favorite_heart.dart';
import 'widgets/kilo_quantity_bar.dart';
import '../../checkout/presentation/buy_now_sheet.dart';
import 'widgets/quick_buy_panel.dart';
import 'widgets/product_grid.dart';
import 'widgets/rating_summary.dart';
import 'widgets/variant_picker_sheet.dart';
import '../../shop_chat/presentation/shop_chat_pages.dart';
import '../../restaurants/presentation/dish_order_sheet.dart';
import '../../marketing/data/whatsapp_links.dart';
import '../../growth/presentation/growth_pages.dart' show ShopBadgesRow;
import '../../seller/presentation/seller_vacation_page.dart' show shopOnVacation, vacationLabel;
import '../../marketing/presentation/marketing_widgets.dart';
import 'widgets/product_illustration.dart';
import '../data/review_tags.dart';
import '../../shop/presentation/shop_logo.dart';
import '../../samples/presentation/sample_pages.dart' show SampleRequestCard;
import '../../resellers/presentation/reseller_pages.dart' show ResellerPickCard;
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_back_button.dart';
import '../../../core/format/error_text.dart';
import '../../../core/format/status_text.dart';

class _C {
  static const red = AppColors.red;
  static const green = AppColors.green;
  static const yellow = AppColors.yellow;
  static const yellowSoft = AppColors.yellowSoft;
  static const muted = AppColors.textMuted;
  static const page = Color(0xFFF4F4F4);
}

/// Nombre court : 1 200 -> « 1,2 k », 19 000 -> « 19 k ».
String _compact(int n) {
  if (n < 1000) return '$n';
  final k = n / 1000;
  final text = k >= 10 ? k.round().toString() : k.toStringAsFixed(1).replaceAll('.', ',');
  return '$text k';
}

/// « Expédié sous 24 h » / « sous 2 jours ».
String _handlingText(Object? raw) {
  final h = int.tryParse('$raw') ?? 48;
  if (h <= 24) return 'Expédié par la boutique sous $h h';
  final days = (h / 24).ceil();
  return 'Expédié par la boutique sous $days jours';
}

String _xof(Object? raw) {
  final value = raw is num ? raw : num.tryParse(raw?.toString() ?? '');
  if (value == null) return '—';
  final digits = value.round().abs().toString();
  final out = StringBuffer(value < 0 ? '-' : '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write(' ');
    out.write(digits[i]);
  }
  return out.toString();
}

/// Image de présentation affichée en grand sous « Détails de l'article ».
class _DetailImage {
  const _DetailImage(this.url, this.caption);
  final String url;
  final String? caption;
}

class _ProductData {
  const _ProductData({
    required this.product,
    required this.imageUrls,
    required this.groups,
    required this.reviews,
    this.detailImages = const [],
    this.buyOptions = const {},
    this.groupSummary = const {},
    this.coupons = const [],
    this.attributes = const [],
    this.socialProof = const {},
    this.shopReviews = const {},
  });

  final Map<String, dynamic> product;
  final Map<String, dynamic> buyOptions;
  final Map<String, dynamic> groupSummary;
  final List<Map<String, dynamic>> coupons;

  /// Photos du carrousel (rôles PRODUCT, PACKAGING, LABEL).
  final List<String> imageUrls;

  /// Images de description (rôle DETAIL), avec leur légende.
  final List<_DetailImage> detailImages;
  final List<Map<String, dynamic>> groups;

  /// Deux derniers avis publiés (auteur masqué).
  final List<Map<String, dynamic>> reviews;

  /// Caractéristiques saisies par le fournisseur (nom → valeur).
  final List<Map<String, dynamic>> attributes;

  /// Ventes, nombre d'avis, note, clients fidèles, rang.
  final Map<String, dynamic> socialProof;

  /// Avis de la boutique : nombre, note, étiquettes, articles vendus.
  final Map<String, dynamic> shopReviews;

  int get reviewsCount =>
      int.tryParse('${socialProof['reviews_count']}') ?? reviews.length;
}

/// Fiche produit : galerie, prix, achats groupés en cours, avis, boutique,
/// description, et barre d'achat basse (Boutique · Panier · Service client ·
/// Achat seul · Achat groupé).
class ProductPage extends ConsumerStatefulWidget {
  const ProductPage({super.key, required this.productId, this.groupId});

  final String productId;

  /// Groupe reçu par invitation : affiché en premier s'il est encore ouvert.
  final String? groupId;

  @override
  ConsumerState<ProductPage> createState() => _ProductPageState();
}

class _ProductPageState extends ConsumerState<ProductPage> {
  late Future<_ProductData?> _future = _load();
  final _pageController = PageController();
  final _scroll = ScrollController();
  int _imageIndex = 0;
  bool _busy = false;

  /// Barre de titre blanche et bandeau bas, une fois la galerie passée.
  bool _showTopBar = false;

  /// Bouton « Haut » après deux écrans de défilement.
  bool _showBackToTop = false;

  @override
  void initState() {
    super.initState();
    _loadFavorite();
    _loadDish();
    _loadCartCount();
    _scroll.addListener(_onScroll);
    // « Vus récemment » et recommandations personnalisées.
    ref.read(catalogRepositoryProvider)?.recordView(widget.productId);
  }

  @override
  void dispose() {
    _pageController.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<_ProductData?> _load() async {
    final catalog = ref.read(catalogRepositoryProvider);
    if (catalog == null) return null;

    final product = await catalog.product(widget.productId);
    if (product == null) return null;

    final rawImages = product['product_images'];
    final images = (rawImages is List ? rawImages : const [])
        .whereType<Map>()
        .toList()
      ..sort((a, b) => ((a['sort_order'] as num?) ?? 0)
          .compareTo((b['sort_order'] as num?) ?? 0));
    final galleryImages =
        images.where((i) => i['image_role']?.toString() != 'DETAIL').toList();
    final detailRows =
        images.where((i) => i['image_role']?.toString() == 'DETAIL').toList();
    final shopId = product['shops'] is Map
        ? (product['shops'] as Map)['id']?.toString()
        : product['shop_id']?.toString();
    final client = ref.read(supabaseProvider);

    // Les blocs secondaires ne doivent jamais bloquer la fiche produit.
    Future<List<Map<String, dynamic>>> safe(
      Future<List<Map<String, dynamic>>> Function() load,
    ) async {
      try {
        return await load();
      } catch (_) {
        return const [];
      }
    }

    Future<Map<String, dynamic>> safeMap(
      Future<Map<String, dynamic>> Function() load,
    ) async {
      try {
        return await load();
      } catch (_) {
        return const {};
      }
    }

    Future<String?> url(Map image) async {
      final path = image['storage_path']?.toString();
      if (path == null) return null;
      try {
        return await catalog.productImageUrl(path);
      } catch (_) {
        return null;
      }
    }

    final results = await Future.wait([
      Future.wait(galleryImages.map(url)),
      safe(() => catalog.groupBuyPreviews(widget.productId)),
      safe(() => catalog.publicProductReviews(widget.productId, limit: 2)),
      safeMap(() => catalog.buyOptions(widget.productId)),
      safeMap(() => catalog.groupSummary(widget.productId)),
      safe(() => catalog.productCoupons(widget.productId)),
      safe(() async {
        if (client == null) return const <Map<String, dynamic>>[];
        final rows = await client
            .from('product_attributes')
            .select('attribute_name,attribute_value,sort_order')
            .eq('product_id', widget.productId)
            .order('sort_order');
        return [for (final r in rows) Map<String, dynamic>.from(r)];
      }),
      Future.wait(detailRows.map(url)),
      safeMap(() => catalog.socialProof(widget.productId)),
      safeMap(() async =>
          shopId == null ? const {} : await catalog.shopReviewSummary(shopId)),
    ]);

    final detailUrls = results[7] as List<String?>;
    return _ProductData(
      product: product,
      imageUrls: (results[0] as List<String?>).whereType<String>().toList(),
      detailImages: [
        for (var i = 0; i < detailRows.length; i++)
          if (detailUrls[i] != null)
            _DetailImage(
              detailUrls[i]!,
              detailRows[i]['alt_text']?.toString().trim().isEmpty ?? true
                  ? null
                  : detailRows[i]['alt_text'].toString().trim(),
            ),
      ],
      groups: _invitedFirst(results[1] as List<Map<String, dynamic>>),
      reviews: results[2] as List<Map<String, dynamic>>,
      buyOptions: results[3] as Map<String, dynamic>,
      groupSummary: results[4] as Map<String, dynamic>,
      coupons: results[5] as List<Map<String, dynamic>>,
      attributes: results[6] as List<Map<String, dynamic>>,
      socialProof: results[8] as Map<String, dynamic>,
      shopReviews: results[9] as Map<String, dynamic>,
    );
  }

  List<Map<String, dynamic>> _invitedFirst(List<Map<String, dynamic>> groups) {
    final id = widget.groupId;
    if (id == null) return groups;
    final invited = groups.where((g) => g['group_buy_id']?.toString() == id);
    if (invited.isEmpty) return groups;
    return [
      ...invited,
      ...groups.where((g) => g['group_buy_id']?.toString() != id),
    ];
  }

  bool _requireLogin() {
    final user = ref.read(supabaseProvider)?.auth.currentUser;
    if (user != null) return true;
    context.push('/auth?from=/product/${widget.productId}');
    return false;
  }

  _ProductData? _data;
  bool? _favorite;

  /// Nombre d'articles dans le panier, affiché sur l'icône Panier.
  int _cartCount = 0;

  Future<void> _loadCartCount() async {
    try {
      final cart = await ref.read(cartRepositoryProvider)?.activeCart();
      final items = (cart?['items'] as List?) ?? const [];
      var total = 0;
      for (final item in items) {
        total += int.tryParse('${(item as Map)['quantity'] ?? 0}') ?? 0;
      }
      if (mounted) setState(() => _cartCount = total);
    } catch (_) {
      // Le compteur est un confort : jamais bloquant.
    }
  }

  Future<void> _loadFavorite() async {
    final client = ref.read(supabaseProvider);
    final user = client?.auth.currentUser;
    if (client == null || user == null) return;
    try {
      final rows = await client
          .from('product_favorites')
          .select('product_id')
          .eq('product_id', widget.productId)
          .eq('user_id', user.id)
          .limit(1);
      if (mounted) setState(() => _favorite = (rows as List).isNotEmpty);
    } catch (_) {}
  }

  Future<void> _toggleFavorite() async {
    if (!_requireLogin()) return;
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    final before = _favorite ?? false;
    setState(() => _favorite = !before); // affichage immédiat
    try {
      await client.rpc('toggle_product_favorite',
          params: {'p_product_id': widget.productId});
      // Les cœurs des cartes produits suivent la fiche.
      FavoriteStore.set(widget.productId, !before);
      if (!mounted) return;
      // Routeur capturé ici : le bouton « Voir » peut être touché après la fermeture de la fiche.
      final router = GoRouter.of(context);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(before ? 'Retiré de vos favoris.' : 'Ajouté à vos favoris.'),
        // Disparaît seul : ne reste pas affiché sur les autres écrans.
        persist: false,
        action: before
            ? null
            : SnackBarAction(label: 'Voir', onPressed: () => router.push('/mes-suivis')),
      ));
    } catch (_) {
      if (!mounted) return;
      setState(() => _favorite = before);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Favori non enregistré. Réessayez.')),
      );
    }
  }

  Future<void> _share() async {
    final text = productShareText(
        '${_data?.product['name'] ?? 'Produit'}', widget.productId);
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.chat, color: Color(0xFF25D366)),
              title: const Text('Partager sur WhatsApp'),
              subtitle: const Text('Contact, groupe ou statut'),
              onTap: () => Navigator.pop(sheet, 'wa'),
            ),
            ListTile(
              leading: const Icon(Icons.copy),
              title: const Text('Copier le lien'),
              onTap: () => Navigator.pop(sheet, 'copy'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'wa') {
      await openExternalLink(context, whatsappShareUri(text));
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Lien copié : collez-le dans WhatsApp ou un SMS.')),
    );
  }

  /// Le sélecteur s'ouvre s'il y a des variantes, un minimum ou des paliers.
  bool _needsPicker(Map<String, dynamic> o) {
    final variants = o['variants'];
    final tiers = o['tiers'];
    final min = int.tryParse('${o['min_order_qty']}') ?? 1;
    return (variants is List && variants.isNotEmpty) ||
        (tiers is List && tiers.isNotEmpty) ||
        min > 1;
  }

  /// Plat de restaurant (ingrédients au choix) : null pour un produit classique.
  Map<String, dynamic>? _dish;

  Future<void> _loadDish() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    try {
      final data = await client.rpc(
        'restaurant_dish',
        params: {'p_product_id': widget.productId},
      );
      if (mounted && data is Map) {
        setState(() => _dish = Map<String, dynamic>.from(data));
      }
    } catch (_) {
      // Produit classique : rien à faire.
    }
  }

  Future<void> _addToCart({required bool thenOpenCart}) async {
    if (_busy || !_requireLogin()) return;
    final data = _data;
    final dish = _dish;
    if (dish != null) {
      final added = await showDishOrderSheet(
        context,
        ref,
        productName: data?.product['name']?.toString() ??
            dish['name']?.toString() ??
            'Plat',
        basePrice: num.tryParse('${data?.product['price']}') ?? 0,
        dish: dish,
      );
      if (!mounted || !added) return;
      if (thenOpenCart) {
        context.push('/cart');
        return;
      }
      final router = GoRouter.of(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Plat ajouté au panier.'),
          // Disparaît seul : ne reste pas affiché sur les autres écrans.
          persist: false,
          action: SnackBarAction(
            label: 'Commander',
            onPressed: () => router.push('/cart'),
          ),
        ),
      );
      return;
    }
    if (data != null && _needsPicker(data.buyOptions)) {
      final added = await showVariantPicker(
        context,
        productId: widget.productId,
        productName: data.product['name']?.toString() ?? 'Produit',
        basePrice: num.tryParse('${data.product['price']}') ?? 0,
        options: data.buyOptions,
        fallbackImageUrl: data.imageUrls.isEmpty ? null : data.imageUrls.first,
      );
      if (!mounted || !added) return;
      if (thenOpenCart) {
        context.push('/cart');
      } else {
        final router = GoRouter.of(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Ajouté au panier.'),
            // Disparaît seul : ne reste pas affiché sur les autres écrans.
            persist: false,
            action: SnackBarAction(label: 'Voir', onPressed: () => router.push('/cart')),
          ),
        );
      }
      return;
    }
    final cart = ref.read(cartRepositoryProvider);
    if (cart == null) return;
    setState(() => _busy = true);
    try {
      await cart.addToCart(productId: widget.productId);
      if (!mounted) return;
      _loadCartCount();
      if (thenOpenCart) {
        context.push('/cart');
      } else {
        final router = GoRouter.of(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Produit ajouté au panier.'),
            // Disparaît seul : ne reste pas affiché sur les autres écrans.
            persist: false,
            action: SnackBarAction(
              label: 'Voir',
              onPressed: () => router.push('/cart'),
            ),
          ),
        );
      }
    } catch (error) {
      if (!mounted) return;
      final text = error.toString();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(text.contains('min_order_not_reached')
              ? 'Ce produit a un minimum de commande.'
              : cartErrorMessage(text)),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// « Acheter maintenant » : fenêtre d'achat en une étape pour cet article
  /// seul (adresse, taille, quantité, code promo, paiement). Le panier ne
  /// change pas.
  Future<void> _buyNow() async {
    if (_busy || !_requireLogin()) return;
    final data = _data;
    if (data == null) return;
    final p = data.product;
    await showBuyNowSheet(
      context,
      productId: widget.productId,
      productName: p['name']?.toString() ?? 'Produit',
      basePrice: num.tryParse('${p['price']}') ?? 0,
      buyOptions: data.buyOptions,
      imageUrl: data.imageUrls.isEmpty ? null : data.imageUrls.first,
      weightGrams: isSoldByWeight(p) ? int.tryParse('${p['weight_grams']}') : null,
      handlingText: p['shops'] is Map
          ? _handlingText((p['shops'] as Map)['handling_hours'])
          : null,
    );
  }

  /// Achat groupé : on passe toujours par le paiement.
  /// Avec [group] : rejoindre ce groupe. Sans : rejoindre le groupe ouvert
  /// du produit ou en lancer un (à partager après paiement).
  void _joinGroup(Map<String, dynamic>? group) {
    if (_busy || !_requireLogin()) return;
    final id = group == null ? null : (group['group_buy_id'] ?? group['id'])?.toString();
    final query = id == null ? '' : '?groupe=${Uri.encodeQueryComponent(id)}';
    context.push('/checkout-groupe/${widget.productId}$query');
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_ProductData?>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return Scaffold(
            appBar: AppBar(leading: const AppBackButton()),
            body: const Center(child: CircularProgressIndicator(color: _C.red)),
          );
        }
        if (snapshot.hasError) {
          return Scaffold(
            appBar: AppBar(),
            body: AppErrorView(
              message: 'Impossible de charger ce produit. ${friendlyError(snapshot.error)}',
              onRetry: () => setState(() => _future = _load()),
            ),
          );
        }
        final data = snapshot.data;
        _data = data;
        if (data == null) {
          return Scaffold(
            appBar: AppBar(),
            body: const Center(
              child: Text('Ce produit n’est plus disponible.'),
            ),
          );
        }
        return _buildPage(data);
      },
    );
  }

  void _onScroll() {
    final offset = _scroll.hasClients ? _scroll.offset : 0.0;
    final galleryHeight = MediaQuery.sizeOf(context).width;
    final showBar = offset > galleryHeight - kToolbarHeight * 2;
    final showTop = offset > galleryHeight * 2;
    if (showBar != _showTopBar || showTop != _showBackToTop) {
      setState(() {
        _showTopBar = showBar;
        _showBackToTop = showTop;
      });
    }
  }

  void _backToTop() {
    if (!_scroll.hasClients) return;
    _scroll.animateTo(0,
        duration: const Duration(milliseconds: 450), curve: Curves.easeOutCubic);
  }

  void _openGuarantees(bool hasGroup, String handling) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Vos garanties',
                  style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              _GuaranteeTile(Icons.lock_outline, 'Paiement sécurisé',
                  'Le vendeur n’est payé qu’une fois la commande livrée.'),
              _GuaranteeTile(Icons.assignment_return_outlined, 'Retour sous 7 jours',
                  'Retour possible dans les 7 jours suivant la livraison, si l’article est en bon état.'),
              _GuaranteeTile(Icons.local_shipping_outlined, 'Livraison suivie', handling),
              _GuaranteeTile(Icons.gavel_outlined, 'Litige arbitré',
                  'En cas de problème, la plateforme examine le litige et tranche.'),
              if (hasGroup)
                _GuaranteeTile(Icons.groups_outlined, 'Achat groupé protégé',
                    'Si le groupe n’atteint pas son objectif, vous êtes remboursé intégralement.'),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openAllReviews(int count) async {
    final catalog = ref.read(catalogRepositoryProvider);
    if (catalog == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.75,
        maxChildSize: 0.95,
        builder: (_, controller) => FutureBuilder<List<Map<String, dynamic>>>(
          future: catalog.publicProductReviews(widget.productId, limit: 50),
          builder: (context, snapshot) {
            final reviews = snapshot.data ?? const <Map<String, dynamic>>[];
            return ListView(
              controller: controller,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              children: [
                Text('Avis sur l’article ($count)',
                    style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                if (snapshot.connectionState == ConnectionState.waiting)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: CircularProgressIndicator(color: _C.red)),
                  )
                else if (reviews.isEmpty)
                  const Text('Pas encore d’avis sur cet article.',
                      style: TextStyle(color: _C.muted))
                else
                  for (final r in reviews) _ReviewTile(review: r, maxLines: null),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildPage(_ProductData data) {
    final p = data.product;
    final group = data.groups.isEmpty ? null : data.groups.first;
    // Prix groupé : celui du groupe en cours, sinon l'offre du vendeur.
    final offerGroupPrice = group?['group_price'] ?? p['group_price'];
    final price = p['price'];
    final compareAt = num.tryParse(p['compare_at_price']?.toString() ?? '');
    final priceNum = num.tryParse(price?.toString() ?? '');
    final shop = p['shops'] is Map
        ? Map<String, dynamic>.from(p['shops'] as Map)
        : const <String, dynamic>{};
    final description = p['description']?.toString().trim() ?? '';
    final expiry = p['is_expirable'] == true ? p['expiry_date']?.toString() : null;
    final weightGrams = int.tryParse('${p['weight_grams']}');
    // Boucherie : prix au kg ; sinon achat direct (taille, quantité, total).
    final kiloShown = _dish == null &&
        !_needsPicker(data.buyOptions) &&
        isSoldByWeight(p) &&
        (weightGrams ?? 0) > 0 &&
        priceNum != null;
    final quickShown = _dish == null &&
        priceNum != null &&
        !kiloShown &&
        quickBuyFits(data.buyOptions);
    final ingredients = ingredientChips(data.attributes);
    final name = p['name']?.toString() ?? 'Produit';
    final handling = _handlingText(shop['handling_hours']);
    final topInset = MediaQuery.paddingOf(context).top;
    // Sans images de description, les photos du carrousel sont montrées en
    // grand en bas, pour que la fiche garde toujours sa partie « images ».
    final detailImages = data.detailImages.isNotEmpty
        ? data.detailImages
        : [for (final u in data.imageUrls) _DetailImage(u, null)];
    final openShop = shop['id'] == null
        ? null
        : () => context.push('/boutique/${shop['id']}');

    return Scaffold(
      backgroundColor: _C.page,
      body: Stack(
        children: [
          CustomScrollView(
            controller: _scroll,
            slivers: [
              // ---- Galerie
              SliverToBoxAdapter(
                child: AspectRatio(
                  aspectRatio: 1,
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: data.imageUrls.isEmpty
                            ? ProductIllustration(name: name)
                            : PageView.builder(
                                controller: _pageController,
                                itemCount: data.imageUrls.length,
                                onPageChanged: (i) =>
                                    setState(() => _imageIndex = i),
                                itemBuilder: (_, i) => GestureDetector(
                                  onTap: () => _openViewer(data.imageUrls, i),
                                  child: Image.network(
                                    data.imageUrls[i],
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, _, _) => const Icon(
                                        Icons.broken_image_outlined,
                                        size: 60,
                                        color: _C.muted),
                                  ),
                                ),
                              ),
                      ),
                      Positioned(
                        top: topInset + 8,
                        left: 10,
                        child: _RoundButton(
                          icon: Icons.arrow_back_ios_new,
                          tooltip: 'Retour',
                          onTap: _goBack,
                        ),
                      ),
                      Positioned(
                        top: topInset + 8,
                        right: 10,
                        child: Row(
                          children: [
                            _RoundButton(
                              icon: _favorite == true ? Icons.favorite : Icons.favorite_border,
                              tooltip: 'Favori',
                              onTap: _toggleFavorite,
                            ),
                            const SizedBox(width: 8),
                            _RoundButton(
                              icon: Icons.ios_share,
                              tooltip: 'Partager',
                              onTap: _share,
                            ),
                          ],
                        ),
                      ),
                      if (data.imageUrls.length > 1)
                        Positioned(
                          right: 12,
                          bottom: 12,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 5),
                            decoration: BoxDecoration(
                              color: Colors.black45,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Text(
                              '${_imageIndex + 1}/${data.imageUrls.length}',
                              style: const TextStyle(color: Colors.white, fontSize: 15),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              // ---- Bandeau prix
              SliverToBoxAdapter(
                child: _PriceBand(
                  price: price,
                  compareAt: compareAt != null &&
                          priceNum != null &&
                          compareAt > priceNum
                      ? compareAt
                      : null,
                  group: group,
                  offerGroupPrice: offerGroupPrice,
                  shopGroupSold:
                      int.tryParse('${data.groupSummary['shop_group_sold']}') ?? 0,
                ),
              ),
              if (priceNum != null &&
                  buyTiers(data.buyOptions, priceNum).length > 1 &&
                  _dish == null)
                SliverToBoxAdapter(
                  child: _TierPrices(tiers: buyTiers(data.buyOptions, priceNum)),
                ),
              // Vendu au poids : prix au kg et quantité en kilos.
              if (kiloShown)
                SliverToBoxAdapter(
                  child: KiloQuantityBar(
                    productId: widget.productId,
                    price: priceNum,
                    weightGrams: weightGrams!,
                    unitWord: isMeatProduct(p) ? 'morceau' : 'lot',
                    onAdded: _loadCartCount,
                  ),
                ),
              // Taille ou contenance en boutons, quantité et total.
              if (quickShown)
                SliverToBoxAdapter(
                  child: QuickBuyPanel(
                    productId: widget.productId,
                    basePrice: priceNum,
                    options: data.buyOptions,
                    onAdded: _loadCartCount,
                  ),
                ),
              // Plat : suppléments en aperçu, puis le choix complet.
              if (_dish != null && dishExtras(_dish!).isNotEmpty)
                SliverToBoxAdapter(
                  child: DishExtrasPanel(
                    dish: _dish!,
                    onChoose: () => _addToCart(thenOpenCart: false),
                  ),
                ),
              if (ingredients.isNotEmpty)
                SliverToBoxAdapter(
                  child: IngredientChipsPanel(
                    title: ingredientTitle(data.attributes),
                    items: ingredients,
                  ),
                ),
              if (data.coupons.isNotEmpty)
                SliverToBoxAdapter(child: _CouponStrip(coupons: data.coupons)),
              if (_needsPicker(data.buyOptions) && !quickShown)
                SliverToBoxAdapter(
                  child: _BuyOptionsBar(
                    options: data.buyOptions,
                    onTap: () => _addToCart(thenOpenCart: false),
                  ),
                ),
              // ---- Bandeau livraison, titre, preuves sociales
              SliverToBoxAdapter(
                child: Container(
                  color: Colors.white,
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _DeliveryBanner(text: handling),
                      if (expiry != null)
                        Container(
                          width: double.infinity,
                          margin: const EdgeInsets.only(top: 10),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                            color: AppColors.greenSoft,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            'Anti-gaspi · à consommer avant le $expiry',
                            style: const TextStyle(
                              color: AppColors.greenDark,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      if (weightGrams != null && weightGrams > 0)
                        Padding(
                          padding: const EdgeInsets.only(top: 10, left: 4),
                          child: Row(
                            children: [
                              const Icon(Icons.scale_outlined, size: 18, color: Colors.black54),
                              const SizedBox(width: 6),
                              Text(
                                'Poids : ${formatWeight(weightGrams)}',
                                style: const TextStyle(
                                  color: Colors.black87,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      const SizedBox(height: 10),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Text.rich(
                          TextSpan(
                            style: const TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w600,
                              height: 1.4,
                              color: Colors.black87,
                            ),
                            children: [
                              TextSpan(text: '$name '),
                              const WidgetSpan(
                                alignment: PlaceholderAlignment.middle,
                                child: _InlineTag('Retour 7 jours'),
                              ),
                            ],
                          ),
                        ),
                      ),
                      _SocialProofChips(data: data.socialProof),
                    ],
                  ),
                ),
              ),
              // ---- Achats groupés en cours
              if (data.groups.isNotEmpty)
                SliverToBoxAdapter(
                  child: _GroupSection(
                    groups: data.groups,
                    summary: data.groupSummary,
                    onSeeAll: () => context.push('/group-buy'),
                    busy: _busy,
                    onJoin: _joinGroup,
                  ),
                ),
              // ---- Ligne des garanties
              SliverToBoxAdapter(
                child: _GuaranteeLine(
                  onTap: () => _openGuarantees(offerGroupPrice != null, handling),
                ),
              ),
              SliverToBoxAdapter(child: SampleRequestCard(productId: widget.productId)),
              SliverToBoxAdapter(
                child: ResellerPickCard(productId: widget.productId, price: priceNum),
              ),
              // ---- Avis sur l'article
              SliverToBoxAdapter(
                child: _ReviewsSection(
                  reviews: data.reviews,
                  count: data.reviewsCount,
                  rating: data.socialProof['rating_avg'],
                  onSeeAll: () => _openAllReviews(data.reviewsCount),
                ),
              ),
              // ---- Avis sur la boutique (étiquettes)
              if (_tagsOf(data.shopReviews).isNotEmpty)
                SliverToBoxAdapter(
                  child: _ShopReviewTags(
                    summary: data.shopReviews,
                    onSeeAll: openShop,
                  ),
                ),
              // ---- Boutique
              SliverToBoxAdapter(
                child: _ShopCard(
                  shop: shop,
                  summary: data.shopReviews,
                  onOpen: openShop,
                ),
              ),
              // ---- Questions-réponses
              SliverToBoxAdapter(
                child: _QuestionsSection(productId: widget.productId),
              ),
              // ---- Détails : caractéristiques, description, images en grand
              SliverToBoxAdapter(
                child: _DetailsSection(
                  description: description,
                  attributes: data.attributes,
                  variants: productVariants(data.buyOptions),
                ),
              ),
              SliverList.builder(
                itemCount: detailImages.length,
                itemBuilder: (_, i) => _DetailImageBlock(image: detailImages[i]),
              ),
              // ---- Explication des prix et des ventes (transparence)
              SliverToBoxAdapter(
                child: _PriceExplanation(hasGroup: offerGroupPrice != null),
              ),
              const SliverToBoxAdapter(child: _SalesExplanation()),
              RecommendedProductsSliver(
                title: 'Produits similaires',
                excludeProductId: widget.productId,
              ),
            ],
          ),
          // ---- Barre de titre qui apparaît au défilement
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: IgnorePointer(
              ignoring: !_showTopBar,
              child: AnimatedOpacity(
                opacity: _showTopBar ? 1 : 0,
                duration: const Duration(milliseconds: 180),
                child: Material(
                  color: Colors.white,
                  elevation: 0.5,
                  child: Padding(
                    padding: EdgeInsets.only(top: topInset),
                    child: SizedBox(
                      height: kToolbarHeight,
                      child: Row(
                        children: [
                          IconButton(
                            tooltip: 'Retour',
                            onPressed: _goBack,
                            icon: const Icon(Icons.arrow_back_ios_new, size: 22),
                          ),
                          Expanded(
                            child: Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 17),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Partager',
                            onPressed: _share,
                            icon: const Icon(Icons.ios_share, size: 24),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          // ---- Bouton « Haut »
          Positioned(
            right: 14,
            bottom: 16,
            child: AnimatedScale(
              scale: _showBackToTop ? 1 : 0,
              duration: const Duration(milliseconds: 180),
              child: _BackToTopButton(onTap: _backToTop),
            ),
          ),
        ],
      ),
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (group != null)
            _StickyStrip(
              icon: Icons.local_fire_department,
              message: const Text(
                'Achat groupé en cours : commandez pour le rejoindre',
                style: TextStyle(fontSize: 15),
              ),
              action: 'Rejoindre',
              onAction: _busy ? null : () => _joinGroup(group),
            ),
          _BuyBar(
            price: price,
            groupPrice: offerGroupPrice,
            busy: _busy,
            onShop: openShop,
            favorite: _favorite == true,
            onFavorite: _toggleFavorite,
            cartCount: _cartCount,
            onCart: () async {
              ScaffoldMessenger.of(context).hideCurrentSnackBar();
              await context.push('/cart');
              _loadCartCount();
            },
            onSupport: () => shop['id'] == null
                ? context.push('/messages')
                : _requireLogin()
                    ? contactShop(
                        context,
                        ref,
                        shopId: '${shop['id']}',
                        shopName: shop['name']?.toString() ?? 'la boutique',
                        productId: widget.productId,
                      )
                    : null,
            dishMode: _dish != null,
            joining: group != null,
            onBuyAlone: _dish != null
                ? () => _addToCart(thenOpenCart: true)
                : _buyNow,
            onAddToCart: () => _addToCart(thenOpenCart: false),
            onGroup: () => _joinGroup(group),
          ),
        ],
      ),
    );
  }

  void _goBack() => context.canPop() ? context.pop() : context.go('/');

  /// Photo du carrousel en plein écran, avec zoom.
  void _openViewer(List<String> urls, int initial) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => _PhotoViewer(urls: urls, initial: initial),
    ));
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black38,
      shape: const CircleBorder(),
      child: IconButton(
        tooltip: tooltip,
        onPressed: onTap,
        icon: Icon(icon, color: Colors.white, size: 20),
      ),
    );
  }
}

class _PriceBand extends StatelessWidget {
  const _PriceBand({
    required this.price,
    required this.compareAt,
    required this.group,
    this.offerGroupPrice,
    this.shopGroupSold = 0,
  });

  final Object? price;
  final num? compareAt;
  final Map<String, dynamic>? group;
  final Object? offerGroupPrice;
  final int shopGroupSold;

  @override
  Widget build(BuildContext context) {
    final groupPrice = group?['group_price'] ?? offerGroupPrice;
    final mainPrice = groupPrice ?? price;
    final saving = groupPrice == null
        ? 0
        : (num.tryParse('$price') ?? 0) - (num.tryParse('$groupPrice') ?? 0);
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Container(
              color: _C.red,
              padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text.rich(
                    TextSpan(
                      style: const TextStyle(color: Colors.white),
                      children: [
                        TextSpan(
                          text: groupPrice != null ? 'Prix groupé  ' : '',
                          style: const TextStyle(fontSize: 15),
                        ),
                        TextSpan(
                          text: _xof(mainPrice),
                          style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const TextSpan(
                          text: ' FCFA',
                          style: TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                  if (saving > 0)
                    Container(
                      margin: const EdgeInsets.only(top: 4),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: AppColors.yellow,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        'Économie ${_xof(saving)} FCFA',
                        style: const TextStyle(
                          color: AppColors.onYellow,
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                        ),
                      ),
                    ),
                  if (groupPrice != null || compareAt != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        groupPrice != null
                            ? 'Prix seul ${_xof(price)} FCFA'
                            : 'Avant ${_xof(compareAt)} FCFA',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.9),
                          fontSize: 14,
                          decoration: groupPrice != null
                              ? null
                              : TextDecoration.lineThrough,
                          decorationColor: Colors.white,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (group != null || shopGroupSold > 0)
            Container(
              width: 120,
              color: AppColors.yellow,
              alignment: Alignment.center,
              padding: const EdgeInsets.all(8),
              child: Text(
                shopGroupSold > 0
                    ? 'Boutique :\n${_compact(shopGroupSold)} achats\ngroupés réussis'
                    : 'Achat groupé\nen cours',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: AppColors.onYellow,
                  fontWeight: FontWeight.w900,
                  fontSize: 15,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _GroupSection extends StatelessWidget {
  const _GroupSection({
    required this.groups,
    required this.busy,
    required this.onJoin,
    this.summary = const {},
    this.onSeeAll,
  });

  final List<Map<String, dynamic>> groups;
  final Map<String, dynamic> summary;
  final VoidCallback? onSeeAll;
  final bool busy;
  final ValueChanged<Map<String, dynamic>> onJoin;

  int get _people => int.tryParse('${summary['people_grouping']}') ?? 0;

  int? _remaining(Map<String, dynamic> g) {
    final list = summary['groups'];
    if (list is! List) return null;
    for (final s in list) {
      if (s is Map && s['group_buy_id']?.toString() == g['group_buy_id']?.toString()) {
        return int.tryParse('${s['remaining']}');
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      child: Container(
        decoration: BoxDecoration(
          color: _C.red,
          borderRadius: BorderRadius.circular(12),
        ),
        padding: const EdgeInsets.all(3),
        child: Column(
          children: [
            InkWell(
              onTap: onSeeAll,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 6, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Text.rich(
                        TextSpan(
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w900,
                          ),
                          children: [
                            TextSpan(
                              text: _people > 0
                                  ? '$_people personne${_people > 1 ? 's' : ''} en train de grouper, '
                                  : 'Achat groupé : ',
                            ),
                            const TextSpan(
                              text: 'rejoignez vite',
                              style: TextStyle(color: AppColors.yellow),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const Icon(Icons.chevron_right, color: Colors.white),
                  ],
                ),
              ),
            ),
            Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                children: [
                  for (final g in groups.take(3))
                    _GroupRow(
                      group: g,
                      remaining: _remaining(g),
                      busy: busy,
                      onJoin: () => onJoin(g),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GroupRow extends StatefulWidget {
  const _GroupRow({
    required this.group,
    required this.busy,
    required this.onJoin,
    this.remaining,
  });

  final Map<String, dynamic> group;
  final int? remaining;
  final bool busy;
  final VoidCallback onJoin;

  @override
  State<_GroupRow> createState() => _GroupRowState();
}

class _GroupRowState extends State<_GroupRow> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    // Compte à rebours au dixième de seconde, comme sur les grandes plateformes.
    _timer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final g = widget.group;
    final people = (g['participants'] is List
            ? g['participants'] as List
            : const [])
        .whereType<Map>()
        .toList();
    final names = people
        .map((p) => p['name']?.toString() ?? 'Acheteur')
        .take(2)
        .join(', ');
    final ends = DateTime.tryParse(g['ends_at']?.toString() ?? '');
    final left = ends == null
        ? Duration.zero
        : ends.difference(DateTime.now().toUtc());
    String two(int v) => v.toString().padLeft(2, '0');
    final countdown = left.isNegative
        ? 'Terminé'
        : '${two(left.inHours)}:${two(left.inMinutes % 60)}:'
            '${two(left.inSeconds % 60)}.${(left.inMilliseconds % 1000) ~/ 100}';

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      child: Row(
        children: [
          // Photos des participants qui se chevauchent
          SizedBox(
            width: 76,
            height: 44,
            child: Stack(
              children: [
                // Le plus récent (en tête de liste) est dessiné en dernier,
                // donc au premier plan, à droite.
                for (var i = people.length.clamp(1, 3) - 1; i >= 0; i--)
                  Positioned(
                    left: (people.length.clamp(1, 3) - 1 - i) * 16.0,
                    child: _Avatar(
                      url: i < people.length
                          ? people[i]['avatar_url']?.toString()
                          : null,
                      name: i < people.length
                          ? people[i]['name']?.toString()
                          : null,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  names.isEmpty ? 'Achat groupé' : names,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 16),
                ),
                const SizedBox(height: 2),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(
                    border: Border.all(color: _C.red.withValues(alpha: 0.5)),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    widget.remaining == null
                        ? 'Achat groupé en cours'
                        : widget.remaining == 0
                            ? 'Groupe complet'
                            : 'Plus que ${widget.remaining} place${widget.remaining! > 1 ? 's' : ''}',
                    style: const TextStyle(color: _C.red, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              const Text(
                'Se termine dans',
                style: TextStyle(color: _C.red, fontSize: 12),
              ),
              Text(
                countdown,
                style: const TextStyle(
                  fontSize: 14,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: 4),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: _C.red,
                  visualDensity: VisualDensity.compact,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                onPressed:
                    widget.busy || left.isNegative ? null : widget.onJoin,
                child: const Text('Rejoindre\ndirectement',
                    textAlign: TextAlign.center),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Avatar extends StatelessWidget {
  const _Avatar({this.url, this.name});

  final String? url;
  final String? name;

  @override
  Widget build(BuildContext context) {
    final initial = (name == null || name!.isEmpty || name == 'Acheteur')
        ? null
        : name!.characters.first.toUpperCase();
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 2),
        color: const Color(0xFFFDECEC),
      ),
      clipBehavior: Clip.antiAlias,
      child: url != null
          ? Image.network(
              url!,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => const Icon(Icons.person, color: _C.red),
            )
          : Center(
              child: initial == null
                  ? const Icon(Icons.person, color: _C.red)
                  : Text(
                      initial,
                      style: const TextStyle(
                        color: _C.red,
                        fontWeight: FontWeight.w700,
                        fontSize: 18,
                      ),
                    ),
            ),
    );
  }
}

/// Un avis : avatar à l'initiale, prénom masqué, étoiles, texte, étiquettes.
class _ReviewTile extends StatelessWidget {
  const _ReviewTile({required this.review, this.maxLines = 3});

  final Map<String, dynamic> review;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final author = review['author']?.toString().trim();
    final name = author == null || author.isEmpty ? 'Acheteur vérifié' : author;
    final rating = (review['rating'] as num?)?.toInt() ?? 0;
    final body = review['body']?.toString().trim() ?? '';
    final tags = [
      for (final t in (review['praise_tags'] as List? ?? const []))
        if (praiseTagLabel(t) != null) praiseTagLabel(t)!,
    ];
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0xFFF0F0F0))),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 16,
                backgroundColor: AppColors.redSoft,
                child: Text(
                  name.characters.first.toUpperCase(),
                  style: const TextStyle(color: _C.red, fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(name, style: const TextStyle(fontSize: 16)),
              ),
              for (var i = 1; i <= 5; i++)
                Icon(
                  i <= rating ? Icons.star : Icons.star_border,
                  size: 15,
                  color: AppColors.star,
                ),
            ],
          ),
          if (body.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                body,
                maxLines: maxLines,
                overflow: maxLines == null ? null : TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 16, height: 1.5),
              ),
            ),
          if (tags.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final t in tags)
                    Text('#$t',
                        style: const TextStyle(color: _C.muted, fontSize: 13)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// En-tête de bloc : « Titre (n) » et « Voir tout › » à droite.
class _BlockHeader extends StatelessWidget {
  const _BlockHeader({required this.title, this.onSeeAll});

  final String title;
  final VoidCallback? onSeeAll;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onSeeAll,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            Expanded(
              child: Text(title,
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            ),
            if (onSeeAll != null) ...[
              const Text('Voir tout', style: TextStyle(color: _C.muted, fontSize: 14)),
              const Icon(Icons.chevron_right, color: _C.muted, size: 20),
            ],
          ],
        ),
      ),
    );
  }
}

class _ReviewsSection extends StatelessWidget {
  const _ReviewsSection({
    required this.reviews,
    required this.count,
    required this.onSeeAll,
    this.rating,
  });

  final List<Map<String, dynamic>> reviews;
  final int count;
  final VoidCallback onSeeAll;

  /// Moyenne publiée ; sans avis, aucune étoile n'est affichée.
  final Object? rating;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 8),
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _BlockHeader(
            title: count > 0 ? 'Avis sur l’article ($count)' : 'Avis sur l’article',
            onSeeAll: count > 0 ? onSeeAll : null,
          ),
          if (count > 0)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: RatingSummary(
                rating: rating,
                count: count,
                color: AppColors.star,
                size: 17,
                textStyle: const TextStyle(fontSize: 15, color: _C.muted),
              ),
            ),
          if (reviews.isEmpty)
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: Text(
                'Pas encore d’avis sur cet article. Les avis viennent d’acheteurs '
                'qui l’ont reçu.',
                style: TextStyle(color: _C.muted),
              ),
            ),
          for (final r in reviews.take(2)) _ReviewTile(review: r),
        ],
      ),
    );
  }
}

List<Map<String, dynamic>> _tagsOf(Map<String, dynamic> summary) => [
      for (final t in (summary['tags'] as List? ?? const []))
        if (t is Map && praiseTagLabel(t['code']) != null)
          Map<String, dynamic>.from(t),
    ];

/// « Avis sur la boutique (n) » : étiquettes avec leur nombre.
class _ShopReviewTags extends StatelessWidget {
  const _ShopReviewTags({required this.summary, this.onSeeAll});

  final Map<String, dynamic> summary;
  final VoidCallback? onSeeAll;

  @override
  Widget build(BuildContext context) {
    final count = int.tryParse('${summary['reviews_count']}') ?? 0;
    final tags = _tagsOf(summary);
    return Container(
      margin: const EdgeInsets.only(top: 8),
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _BlockHeader(
            title: 'Avis sur la boutique (${_compact(count)})',
            onSeeAll: onSeeAll,
          ),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (var i = 0; i < tags.length && i < 6; i++)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: i == 0 ? AppColors.greenSoft : AppColors.redSoft,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (i == 0) ...[
                        const Icon(Icons.verified_user, size: 17, color: _C.green),
                        const SizedBox(width: 4),
                      ],
                      Text(
                        '${praiseTagLabel(tags[i]['code'])} (${tags[i]['count']})',
                        style: TextStyle(
                          fontSize: 15,
                          color: i == 0 ? AppColors.greenDark : AppColors.redDark,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Carte boutique : logo, nom, « Entrer », note, articles vendus, garanties.
class _ShopCard extends StatelessWidget {
  const _ShopCard({required this.shop, required this.summary, this.onOpen});

  final Map<String, dynamic> shop;
  final Map<String, dynamic> summary;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final sold = int.tryParse('${summary['sold_total']}') ?? 0;
    final logo = shop['logo_url']?.toString() ?? '';
    final shopMap = Map<String, dynamic>.from(shop);
    final handlingHours = int.tryParse('${shop['handling_hours']}') ?? 48;
    return Container(
      margin: const EdgeInsets.only(top: 8),
      child: Material(
        color: Colors.white,
        child: InkWell(
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 60,
                      height: 60,
                      clipBehavior: Clip.antiAlias,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: AppColors.yellowSoft,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppColors.yellow),
                      ),
                      child: ShopLogoImage(
                        raw: logo,
                        width: 60,
                        height: 60,
                        fallback: const Icon(Icons.storefront, color: _C.red, size: 30),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            shop['name']?.toString() ?? 'Boutique',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 4),
                          // Note et ventes sur deux lignes : sur un écran de
                          // 320 dp, les deux ne tiennent pas côte à côte.
                          RatingSummary(
                            rating: summary['rating_avg'],
                            count: summary['reviews_count'],
                            color: _C.red,
                            size: 16,
                            textStyle: const TextStyle(
                                color: Color(0xFF555555), fontSize: 14),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            sold > 0
                                ? (sold == 1 ? '1 article vendu' : '${formatSoldCount(sold)} articles vendus')
                                : 'Nouvelle boutique',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Color(0xFF555555), fontSize: 14),
                          ),
                        ],
                      ),
                    ),
                    if (onOpen != null) ...[
                      const Text('Entrer', style: TextStyle(color: _C.muted, fontSize: 15)),
                      const Icon(Icons.chevron_right, color: _C.muted),
                    ],
                  ],
                ),
                if (shop['id'] != null) ShopBadgesRow(shopId: '${shop['id']}'),
                if (shopOnVacation(shopMap))
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      '🏖 Boutique en pause ${vacationLabel(shopMap)}'
                      '${(shop['vacation_message'] ?? '').toString().isEmpty ? '' : ' · ${shop['vacation_message']}'}',
                      style: const TextStyle(
                          color: AppColors.red, fontWeight: FontWeight.w600),
                    ),
                  ),
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F3F5),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.verified_user, size: 18, color: _C.green),
                      const SizedBox(width: 6),
                      const Text('Garanties',
                          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Retour 7 jours · Expédié sous '
                          '${handlingHours <= 24 ? '$handlingHours h' : '${(handlingHours / 24).ceil()} j'}'
                          ' · Litige arbitré',
                          textAlign: TextAlign.end,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Bandeau vert « Expédié sous 24 h » sous le prix.
class _DeliveryBanner extends StatelessWidget {
  const _DeliveryBanner({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppColors.greenDark, AppColors.green],
        ),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        children: [
          const Icon(Icons.bolt, color: AppColors.yellow, size: 22),
          const SizedBox(width: 4),
          const Text('Livraison suivie',
              style: TextStyle(
                  color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15)),
          Container(
            width: 1,
            height: 14,
            margin: const EdgeInsets.symmetric(horizontal: 8),
            color: Colors.white54,
          ),
          Expanded(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 14.5),
            ),
          ),
        ],
      ),
    );
  }
}

/// Petite étiquette verte collée au titre (« Retour 7 jours »).
class _InlineTag extends StatelessWidget {
  const _InlineTag(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: _C.green,
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(label,
          style: const TextStyle(
              color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
    );
  }
}

/// Puces « 120 vendus · ★ 4,8 (32 avis) · … », défilant à l'horizontale.
class _SocialProofChips extends StatelessWidget {
  const _SocialProofChips({required this.data});

  final Map<String, dynamic> data;

  int _int(dynamic v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;

  @override
  Widget build(BuildContext context) {
    final sold = _int(data['sold_total']);
    final sold7 = _int(data['sold_7d']);
    final reviews = _int(data['reviews_count']);
    final repeat = _int(data['repeat_buyers']);
    final rank = _int(data['category_rank']);
    final rating = data['rating_avg'] is num
        ? (data['rating_avg'] as num).toDouble()
        : double.tryParse('${data['rating_avg']}');
    final chips = <String>[
      if (rank > 0 && rank <= 10) 'N°$rank des ventes de la catégorie',
      if (sold > 0) soldLabel(sold),
      if (sold7 > 0) '$sold7 vendus cette semaine',
      if (ratingOrNull(rating, reviews) != null)
        '★ ${ratingSummaryLabel(rating, reviews)}',
      if (repeat > 0) '$repeat clients fidèles',
    ];
    if (chips.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: 42,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.only(top: 10, left: 4),
        itemCount: chips.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (_, i) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            border: Border.all(color: AppColors.yellow),
            borderRadius: BorderRadius.circular(3),
          ),
          child: Text(
            chips[i],
            style: const TextStyle(fontSize: 14, color: AppColors.yellowText),
          ),
        ),
      ),
    );
  }
}

/// Ligne verte des garanties ; un appui ouvre le détail.
class _GuaranteeLine extends StatelessWidget {
  const _GuaranteeLine({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: Color(0xFFF0F0F0))),
          ),
          child: const Row(
            children: [
              Expanded(
                child: Text(
                  'Paiement sécurisé · Retour sous 7 jours · Litige arbitré · Livraison suivie',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: _C.green, fontSize: 15),
                ),
              ),
              Icon(Icons.chevron_right, color: _C.muted),
            ],
          ),
        ),
      ),
    );
  }
}

class _GuaranteeTile extends StatelessWidget {
  const _GuaranteeTile(this.icon, this.title, this.text);

  final IconData icon;
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: _C.green),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                const SizedBox(height: 2),
                Text(text, style: const TextStyle(color: Color(0xFF555555), height: 1.4)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Bandeau jaune collé au-dessus de la barre d'achat.
class _StickyStrip extends StatelessWidget {
  const _StickyStrip({
    required this.icon,
    required this.message,
    required this.action,
    required this.onAction,
  });

  final IconData icon;
  static const Color iconColor = _C.red;
  final Widget message;
  final String action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: _C.yellowSoft,
      padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
      child: Row(
        children: [
          Icon(icon, color: iconColor),
          const SizedBox(width: 8),
          Expanded(child: message),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: _C.red),
            onPressed: onAction,
            child: Text(action),
          ),
        ],
      ),
    );
  }
}

class _BackToTopButton extends StatelessWidget {
  const _BackToTopButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      shape: const CircleBorder(side: BorderSide(color: Color(0xFFE6E6E6))),
      elevation: 2,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: const SizedBox(
          width: 56,
          height: 56,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.keyboard_arrow_up, size: 24, color: Color(0xFF444444)),
              Text('Haut', style: TextStyle(fontSize: 12, color: Color(0xFF444444))),
            ],
          ),
        ),
      ),
    );
  }
}

/// Image de présentation en pleine largeur, avec sa légende en dessous.
class _DetailImageBlock extends StatelessWidget {
  const _DetailImageBlock({required this.image});

  final _DetailImage image;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Colors.white,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Image.network(
            image.url,
            fit: BoxFit.fitWidth,
            loadingBuilder: (_, child, progress) => progress == null
                ? child
                : const AspectRatio(
                    aspectRatio: 1,
                    child: ColoredBox(color: Color(0xFFF2F2F2)),
                  ),
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
          if (image.caption != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Text(
                image.caption!,
                style: const TextStyle(fontSize: 16, height: 1.55, color: Color(0xFF333333)),
              ),
            ),
        ],
      ),
    );
  }
}

/// Carrousel en plein écran avec zoom.
class _PhotoViewer extends StatefulWidget {
  const _PhotoViewer({required this.urls, required this.initial});

  final List<String> urls;
  final int initial;

  @override
  State<_PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<_PhotoViewer> {
  late final _controller = PageController(initialPage: widget.initial);
  late int _index = widget.initial;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text('${_index + 1}/${widget.urls.length}'),
      ),
      body: PageView.builder(
        controller: _controller,
        itemCount: widget.urls.length,
        onPageChanged: (i) => setState(() => _index = i),
        itemBuilder: (_, i) => InteractiveViewer(
          maxScale: 4,
          child: Center(
            child: Image.network(
              widget.urls[i],
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) =>
                  const Icon(Icons.broken_image_outlined, color: Colors.white54, size: 60),
            ),
          ),
        ),
      ),
    );
  }
}

/// Coupons de la boutique et de la plateforme : un appui copie le code,
/// à saisir au paiement.
class _CouponStrip extends StatelessWidget {
  const _CouponStrip({required this.coupons});

  final List<Map<String, dynamic>> coupons;

  String _label(Map<String, dynamic> c) {
    final value = num.tryParse('${c['discount_value']}') ?? 0;
    final min = num.tryParse('${c['min_order_amount']}') ?? 0;
    final off = c['discount_type'] == 'PERCENT'
        ? '−${percentText(value)} %'
        : '−${fcfaText(value)}';
    final scope = c['scope'] == 'PLATFORM' ? 'Plateforme' : 'Boutique';
    final first = c['first_order_only'] == true ? ' (1re commande)' : '';
    return (min > 0 ? '$scope $off dès ${fcfaText(min)}' : '$scope $off sans minimum') + first;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
      child: SizedBox(
        height: 36,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            for (final c in coupons.take(6))
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: InkWell(
                  onTap: () async {
                    await Clipboard.setData(
                        ClipboardData(text: c['code']?.toString() ?? ''));
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                            'Code ${c['code']} copié : collez-le au paiement.'),
                      ),
                    );
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      border: Border.all(color: _C.red),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      _label(c),
                      style: const TextStyle(color: _C.red, fontSize: 14),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Bandeau « Conditionnements · minimum · prix de gros » (style 1688).
class _BuyOptionsBar extends StatelessWidget {
  const _BuyOptionsBar({required this.options, required this.onTap});

  final Map<String, dynamic> options;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final variants = options['variants'] is List ? options['variants'] as List : const [];
    final tiers = options['tiers'] is List ? options['tiers'] as List : const [];
    final min = int.tryParse('${options['min_order_qty']}') ?? 1;
    final parts = <String>[
      if (variants.isNotEmpty) countText(variants.length, 'conditionnement(s)'),
      if (min > 1) 'Minimum $min',
      if (tiers.isNotEmpty)
        'Jusqu’à −${percentText((tiers.last as Map)['discount_percent'])} % dès ${(tiers.last as Map)['min_qty']}',
    ];
    return Material(
      color: Colors.white,
      child: InkWell(
        onTap: onTap,
        child: Container(
          margin: const EdgeInsets.only(top: 8),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              const Icon(Icons.inventory_2_outlined, color: AppColors.yellowText),
              const SizedBox(width: 10),
              Expanded(
                child: Text(parts.join(' · '),
                    style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
              const Text('Choisir', style: TextStyle(color: AppColors.yellowText)),
              const Icon(Icons.chevron_right, color: AppColors.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}

/// Barre d'achat : Boutique · Favori · Panier · Service client · Achat · Groupe.
class _BuyBar extends StatelessWidget {
  const _BuyBar({
    required this.price,
    required this.groupPrice,
    required this.busy,
    required this.onShop,
    required this.favorite,
    required this.onFavorite,
    required this.onCart,
    this.cartCount = 0,
    required this.onSupport,
    required this.onBuyAlone,
    required this.onAddToCart,
    required this.onGroup,
    this.joining = false,
    this.dishMode = false,
  });

  /// Un groupe est déjà ouvert : le bouton propose de le rejoindre.
  final bool joining;
  final VoidCallback onAddToCart;

  /// Plat de restaurant : un seul bouton « Commander ce plat ».
  final bool dishMode;

  final Object? price;
  final Object? groupPrice;
  final bool busy;
  /// Ouvre la boutique du produit ; null si la boutique est inconnue.
  final VoidCallback? onShop;
  /// Produit déjà en favoris : cœur plein, en rouge.
  final bool favorite;
  final VoidCallback onFavorite;
  final VoidCallback onCart;

  /// Articles dans le panier (pastille rouge sur l'icône).
  final int cartCount;
  final VoidCallback onSupport;
  final VoidCallback onBuyAlone;
  final VoidCallback onGroup;

  num get _saving => groupPrice == null
      ? 0
      : (num.tryParse('$price') ?? 0) - (num.tryParse('$groupPrice') ?? 0);

  @override
  Widget build(BuildContext context) {
    Widget small(IconData icon, String label, VoidCallback? onTap,
            {Color? color, int badge = 0}) =>
        Expanded(
          flex: 2,
          child: InkWell(
            onTap: onTap,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Badge(
                  isLabelVisible: badge > 0,
                  backgroundColor: _C.red,
                  label: Text(badge > 99 ? '99+' : '$badge'),
                  child: Icon(icon, size: 26, color: color ?? const Color(0xFF555555)),
                ),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(label,
                      maxLines: 1,
                      style: const TextStyle(
                          fontSize: 12, color: Color(0xFF555555))),
                ),
              ],
            ),
          ),
        );

    // Bouton principal rouge (texte blanc) ; bouton secondaire jaune (texte foncé).
    Widget big(Color color, String top, String bottom, VoidCallback onTap,
            int flex, {Color foreground = Colors.white}) =>
        Expanded(
          flex: flex,
          child: Material(
            color: color,
            child: InkWell(
              onTap: busy ? null : onTap,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      top,
                      maxLines: 1,
                      style: TextStyle(
                        color: foreground,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      bottom,
                      maxLines: 1,
                      style: TextStyle(color: foreground, fontSize: 15),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );

    return Material(
      color: Colors.white,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 66,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              small(Icons.storefront_outlined, 'Boutique', onShop),
              small(
                favorite ? Icons.favorite : Icons.favorite_border,
                'Favori',
                onFavorite,
                color: favorite ? _C.red : null,
              ),
              small(Icons.shopping_cart_outlined, 'Panier', onCart, badge: cartCount),
              small(Icons.support_agent, 'Service', onSupport),
              if (dishMode)
                big(_C.red, '${_xof(price)} F', 'Commander ce plat', onBuyAlone, 9)
              else if (groupPrice != null) ...[
              // Comme Pinduoduo : prix seul | prix groupé.
              big(_C.yellow, '${_xof(price)} F', 'Achat seul', onBuyAlone, 4,
                  foreground: AppColors.onYellow),
              big(
                _C.red,
                '${_xof(groupPrice)} F',
                joining
                    ? 'Rejoindre le groupe'
                    : (_saving > 0 ? 'Lancer un groupe · −${_xof(_saving)}' : 'Lancer un groupe'),
                onGroup,
                5,
              ),
              ] else ...[
              // Sans prix groupé : comme 1688 / Alibaba.
              big(_C.yellow, 'Ajouter', 'au panier', onAddToCart, 4,
                  foreground: AppColors.onYellow),
              big(_C.red, '${_xof(price)} F', 'Acheter maintenant', onBuyAlone, 5),
              ],
            ],
          ),
        ),
      ),
    );
  }
}


// ---------------------------------------------------------------------------
// Questions-réponses : le client pose une question, le vendeur répond.
// ---------------------------------------------------------------------------
class _QuestionsSection extends ConsumerStatefulWidget {
  const _QuestionsSection({required this.productId});

  final String productId;

  @override
  ConsumerState<_QuestionsSection> createState() => _QuestionsSectionState();
}

class _QuestionsSectionState extends ConsumerState<_QuestionsSection> {
  late Future<List<Map<String, dynamic>>> _future = _load();
  bool _showAll = false;

  Future<List<Map<String, dynamic>>> _load() async {
    final catalog = ref.read(catalogRepositoryProvider);
    if (catalog == null) return const [];
    try {
      return await catalog.productQuestions(widget.productId);
    } catch (_) {
      return const [];
    }
  }

  Future<void> _ask() async {
    final client = ref.read(supabaseProvider);
    if (client == null || client.auth.currentUser == null) {
      context.push('/auth');
      return;
    }
    final controller = TextEditingController();
    final question = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          0,
          16,
          16 + MediaQuery.of(sheetContext).viewInsets.bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Poser une question au vendeur',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            const Text(
              'Votre nom n’est pas affiché. La réponse sera visible par tous.',
              style: TextStyle(color: Color(0xFF777777), fontSize: 13),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              autofocus: true,
              maxLength: 500,
              minLines: 2,
              maxLines: 5,
              decoration: const InputDecoration(
                hintText: 'Ex. : livrez-vous à Bobo-Dioulasso ?',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(sheetContext, controller.text.trim()),
              child: const Text('Envoyer'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (question == null || question.isEmpty || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    if (question.length < 5) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Question trop courte (5 caractères min.).')),
      );
      return;
    }
    try {
      final catalogRepo = ref.read(catalogRepositoryProvider);
      if (catalogRepo == null) throw StateError('catalogue indisponible');
      await catalogRepo.askQuestion(
            widget.productId,
            question,
          );
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Question envoyée. Vous serez prévenu de la réponse.'),
        ),
      );
      if (mounted) setState(() => _future = _load());
    } catch (error) {
      final text = error.toString();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            text.contains('too_many_questions')
                ? 'Trop de questions aujourd’hui. Réessayez demain.'
                : securityErrorMessage(error) ?? 'Impossible d’envoyer la question.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _future,
      builder: (context, snapshot) {
        final items = snapshot.data ?? const <Map<String, dynamic>>[];
        final visible = _showAll ? items : items.take(3).toList();
        return Container(
          margin: const EdgeInsets.only(top: 8),
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      items.isEmpty
                          ? 'Questions sur ce produit'
                          : 'Questions sur ce produit (${items.length})',
                      style: const TextStyle(fontSize: 19),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _ask,
                    icon: const Icon(Icons.help_outline, size: 18),
                    label: const Text('Poser'),
                  ),
                ],
              ),
              if (items.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(bottom: 6),
                  child: Text(
                    'Aucune question pour l’instant. Le vendeur répond '
                    'généralement en moins de 24 h.',
                    style: TextStyle(color: Color(0xFF777777)),
                  ),
                ),
              for (final item in visible) _QuestionTile(item: item),
              if (items.length > 3 && !_showAll)
                TextButton(
                  onPressed: () => setState(() => _showAll = true),
                  child: Text('Voir les ${items.length} questions'),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _QuestionTile extends StatelessWidget {
  const _QuestionTile({required this.item});

  final Map<String, dynamic> item;

  @override
  Widget build(BuildContext context) {
    final answer = item['answer']?.toString();
    final mine = item['mine'] == true;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Q ',
                  style: TextStyle(
                      color: AppColors.red, fontWeight: FontWeight.w700)),
              Expanded(
                child: Text(
                  item['question']?.toString() ?? '',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('R ',
                  style: TextStyle(
                      color: AppColors.green, fontWeight: FontWeight.w700)),
              Expanded(
                child: Text(
                  answer ??
                      (mine
                          ? 'Votre question attend la réponse du vendeur.'
                          : 'En attente de réponse.'),
                  style: TextStyle(
                    color: answer == null
                        ? AppColors.textMuted
                        : const Color(0xFF444444),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}


// ---------------------------------------------------------------------------
// Preuve sociale : « 1 234 vendus · ★ 4,6 (87 avis) · 152 clients fidèles ».
// Rien n'est affiché tant que le produit n'a ni vente ni avis.
// ---------------------------------------------------------------------------
/// Conditionnements (variantes) du produit.
List<Map<String, dynamic>> productVariants(Map<String, dynamic> options) {
  final v = options['variants'];
  if (v is! List) return const [];
  return [for (final e in v) if (e is Map) Map<String, dynamic>.from(e)];
}

/// Prix dégressifs façon 1688 : « 1+ : 23 000 · 5+ : 22 310 · 10+ : 21 620 ».
List<({int minQty, num price})> buyTiers(Map<String, dynamic> options, num price) {
  final raw = options['tiers'];
  final min = int.tryParse('${options['min_order_qty']}') ?? 1;
  final tiers = <({int minQty, num price})>[(minQty: min < 1 ? 1 : min, price: price)];
  if (raw is List) {
    for (final t in raw.whereType<Map>()) {
      final q = int.tryParse('${t['min_qty']}');
      final d = num.tryParse('${t['discount_percent']}');
      if (q == null || d == null || q <= tiers.last.minQty || d <= 0 || d >= 100) continue;
      tiers.add((minQty: q, price: (price * (100 - d) / 100).roundToDouble()));
    }
  }
  return tiers;
}

class _TierPrices extends StatelessWidget {
  const _TierPrices({required this.tiers});

  final List<({int minQty, num price})> tiers;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Row(
        children: [
          for (var i = 0; i < tiers.length; i++)
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      '${_xof(tiers[i].price)} F',
                      style: TextStyle(
                        color: _C.red,
                        fontSize: i == 0 ? 20 : 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Text(
                    i + 1 < tiers.length
                        ? '${tiers[i].minQty} à ${tiers[i + 1].minQty - 1} pièces'
                        : '≥ ${tiers[i].minQty} pièces',
                    style: const TextStyle(color: _C.muted, fontSize: 12.5),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// « Détails de l'article » : grille des caractéristiques (3 colonnes),
/// description complète et conditionnements. Les images de présentation
/// suivent en pleine largeur.
class _DetailsSection extends StatelessWidget {
  const _DetailsSection({
    required this.description,
    required this.attributes,
    required this.variants,
  });

  final String description;
  final List<Map<String, dynamic>> attributes;
  final List<Map<String, dynamic>> variants;

  @override
  Widget build(BuildContext context) {
    TableRow row(String a, String b, {bool head = false}) => TableRow(
          decoration: head ? const BoxDecoration(color: Color(0xFFF4F4F4)) : null,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 6),
              child: Text(a,
                  style: TextStyle(
                      color: head ? Colors.black87 : _C.muted,
                      fontWeight: head ? FontWeight.w700 : FontWeight.w400)),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 6),
              child: Text(b, style: TextStyle(fontWeight: head ? FontWeight.w700 : FontWeight.w500)),
            ),
          ],
        );
    const border = TableBorder(horizontalInside: BorderSide(color: Color(0xFFEDEDED)));
    return Container(
      margin: const EdgeInsets.only(top: 8),
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Détails de l’article',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w600)),
          if (attributes.isNotEmpty) ...[
            const SizedBox(height: 12),
            _SpecGrid(attributes: attributes),
          ],
          if (description.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(description, style: const TextStyle(fontSize: 16, height: 1.6)),
          ],
          if (variants.isNotEmpty) ...[
            const SizedBox(height: 16),
            const Text('Conditionnements', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Table(
              columnWidths: const {0: FlexColumnWidth(3), 1: FlexColumnWidth(2)},
              border: border,
              children: [
                row('Modèle', 'Prix', head: true),
                for (final v in variants)
                  row('${v['name']}', v['price'] == null ? '—' : '${_xof(v['price'])} FCFA'),
              ],
            ),
          ],
          if (attributes.isEmpty && description.isEmpty && variants.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('Le vendeur n’a pas encore ajouté de détails.',
                  style: TextStyle(color: _C.muted)),
            ),
        ],
      ),
    );
  }
}

/// Caractéristiques en grille grise : libellé au-dessus, valeur en dessous,
/// trois par ligne, séparées par un trait vertical.
class _SpecGrid extends StatelessWidget {
  const _SpecGrid({required this.attributes});

  final List<Map<String, dynamic>> attributes;

  @override
  Widget build(BuildContext context) {
    const perRow = 3;
    final rows = <List<Map<String, dynamic>>>[
      for (var i = 0; i < attributes.length; i += perRow)
        attributes.sublist(i, (i + perRow).clamp(0, attributes.length)),
    ];
    Widget cell(Map<String, dynamic>? a) => Expanded(
          child: a == null
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
                  child: Column(
                    children: [
                      Text('${a['attribute_name']}',
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: AppColors.textMuted, fontSize: 15)),
                      const SizedBox(height: 4),
                      Text('${a['attribute_value']}',
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 16)),
                    ],
                  ),
                ),
        );
    const divider = SizedBox(
      height: 40,
      child: VerticalDivider(width: 1, thickness: 1, color: Color(0xFFDDDDDD)),
    );
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFFF5F5F5),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        children: [
          for (var r = 0; r < rows.length; r++) ...[
            if (r > 0) const Divider(height: 1, color: Color(0xFFE6E6E6)),
            Row(
              children: [
                for (var c = 0; c < perRow; c++) ...[
                  if (c > 0) divider,
                  cell(c < rows[r].length ? rows[r][c] : null),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// « Explication des prix » : ce que veut dire chaque prix affiché.
class _PriceExplanation extends StatelessWidget {
  const _PriceExplanation({required this.hasGroup});

  final bool hasGroup;

  @override
  Widget build(BuildContext context) {
    TextSpan line(String label, String text) => TextSpan(children: [
          TextSpan(text: '$label : ', style: const TextStyle(fontWeight: FontWeight.w700, color: Colors.black87)),
          TextSpan(text: '$text\n'),
        ]);
    return Container(
      margin: const EdgeInsets.only(top: 8),
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Explication des prix', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Text.rich(
            TextSpan(
              style: const TextStyle(color: Color(0xFF666666), fontSize: 14, height: 1.55),
              children: [
                line('Prix seul', 'prix payé en achetant seul'),
                if (hasGroup)
                  line('Prix groupé', 'prix payé si le groupe atteint son objectif ; sinon vous êtes remboursé intégralement'),
                line('Prix dégressif', 'prix à l’unité selon la quantité commandée, s’il y en a'),
                line('Prix barré', 'prix affiché auparavant par le fournisseur, donné à titre indicatif'),
                const TextSpan(
                  text: 'Le prix final est celui affiché à la validation de la commande '
                      '(coupons et livraison compris).',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// « Explication des ventes » : ce que comptent les chiffres affichés.
class _SalesExplanation extends StatelessWidget {
  const _SalesExplanation();

  @override
  Widget build(BuildContext context) {
    TextSpan line(String label, String text) => TextSpan(children: [
          TextSpan(text: '$label : ', style: const TextStyle(fontWeight: FontWeight.w700, color: Colors.black87)),
          TextSpan(text: '$text\n'),
        ]);
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Divider(height: 20, color: Color(0xFFF0F0F0)),
          const Text('Explication des ventes', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Text.rich(
            TextSpan(
              style: const TextStyle(color: Color(0xFF666666), fontSize: 14, height: 1.55),
              children: [
                line('Vendus', 'nombre d’unités de cet article commandées sur la plateforme'),
                line('Vendus cette semaine', 'unités commandées ces 7 derniers jours'),
                line('Articles vendus (boutique)', 'unités commandées dans toute la boutique'),
                const TextSpan(
                  text: 'Les avis viennent uniquement d’acheteurs qui ont reçu l’article, '
                      'et sont publiés après vérification.',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
