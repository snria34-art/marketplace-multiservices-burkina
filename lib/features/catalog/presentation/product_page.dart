import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/security/security_messages.dart';
import '../../../core/format/fcfa_text.dart';
import '../../../core/widgets/app_error_view.dart';
import 'widgets/product_grid.dart';
import 'widgets/variant_picker_sheet.dart';
import '../../shop_chat/presentation/shop_chat_pages.dart';
import '../../restaurants/presentation/dish_order_sheet.dart';
import '../../marketing/data/whatsapp_links.dart';
import '../../growth/presentation/growth_pages.dart' show ShopBadgesRow;
import '../../seller/presentation/seller_vacation_page.dart' show shopOnVacation, vacationLabel;
import '../../marketing/presentation/marketing_widgets.dart';
import 'widgets/product_illustration.dart';
import '../../shop/presentation/shop_logo.dart';
import '../../samples/presentation/sample_pages.dart' show SampleRequestCard;
import '../../resellers/presentation/reseller_pages.dart' show ResellerPickCard;

class _C {
  static const red = Color(0xFFE5322D);
  static const redSoft = Color(0xFFF4A6A3);
  static const green = Color(0xFF1FA83C);
  static const yellow = Color(0xFFFFF6C9);
  static const muted = Color(0xFF8C8C8C);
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

class _ProductData {
  const _ProductData({
    required this.product,
    required this.imageUrls,
    required this.groups,
    required this.reviews,
    this.buyOptions = const {},
    this.groupSummary = const {},
    this.coupons = const [],
    this.attributes = const [],
  });

  final Map<String, dynamic> product;
  final Map<String, dynamic> buyOptions;
  final Map<String, dynamic> groupSummary;
  final List<Map<String, dynamic>> coupons;
  final List<String> imageUrls;
  final List<Map<String, dynamic>> groups;
  final List<Map<String, dynamic>> reviews;

  /// Caractéristiques saisies par le fournisseur (nom → valeur).
  final List<Map<String, dynamic>> attributes;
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
  int _imageIndex = 0;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _loadFavorite();
    _loadDish();
    // « Vus récemment » et recommandations personnalisées.
    ref.read(catalogRepositoryProvider)?.recordView(widget.productId);
  }

  @override
  void dispose() {
    _pageController.dispose();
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

    final results = await Future.wait([
      Future.wait(images.map((image) async {
        final path = image['storage_path']?.toString();
        if (path == null) return null;
        try {
          return await catalog.productImageUrl(path);
        } catch (_) {
          return null;
        }
      })),
      safe(() => catalog.groupBuyPreviews(widget.productId)),
      safe(() => catalog.productReviews(widget.productId)),
      catalog.buyOptions(widget.productId).catchError((_) => <String, dynamic>{}),
      catalog.groupSummary(widget.productId).catchError((_) => <String, dynamic>{}),
      safe(() => catalog.productCoupons(widget.productId)),
      safe(() async {
        final client = ref.read(supabaseProvider);
        if (client == null) return const <Map<String, dynamic>>[];
        final rows = await client
            .from('product_attributes')
            .select('attribute_name,attribute_value,sort_order')
            .eq('product_id', widget.productId)
            .order('sort_order');
        return [for (final r in rows) Map<String, dynamic>.from(r)];
      }),
    ]);

    return _ProductData(
      product: product,
      imageUrls: (results[0] as List<String?>).whereType<String>().toList(),
      groups: _invitedFirst(results[1] as List<Map<String, dynamic>>),
      reviews: results[2] as List<Map<String, dynamic>>,
      buyOptions: results[3] as Map<String, dynamic>,
      groupSummary: results[4] as Map<String, dynamic>,
      coupons: results[5] as List<Map<String, dynamic>>,
      attributes: results[6] as List<Map<String, dynamic>>,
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
      if (!mounted) return;
      // Routeur capturé ici : le bouton « Voir » peut être touché après la fermeture de la fiche.
      final router = GoRouter.of(context);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(before ? 'Retiré de vos favoris.' : 'Ajouté à vos favoris.'),
        action: before
            ? null
            : SnackBarAction(label: 'Voir', onPressed: () => router.push('/follows')),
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
      if (thenOpenCart) {
        context.push('/cart');
      } else {
        final router = GoRouter.of(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Produit ajouté au panier.'),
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
          return const Scaffold(
            body: Center(child: CircularProgressIndicator(color: _C.red)),
          );
        }
        if (snapshot.hasError) {
          return Scaffold(
            appBar: AppBar(),
            body: AppErrorView(
              message: 'Impossible de charger ce produit : ${snapshot.error}',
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
    final logo = shop['logo_url']?.toString() ?? '';
    final description = p['description']?.toString().trim() ?? '';
    final expiry = p['is_expirable'] == true ? p['expiry_date']?.toString() : null;

    return Scaffold(
      backgroundColor: _C.page,
      body: CustomScrollView(
        slivers: [
          // ---- Galerie
          SliverToBoxAdapter(
            child: AspectRatio(
              aspectRatio: 1,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: data.imageUrls.isEmpty
                        ? ProductIllustration(name: p['name']?.toString() ?? '')
                        : PageView.builder(
                            controller: _pageController,
                            itemCount: data.imageUrls.length,
                            onPageChanged: (i) =>
                                setState(() => _imageIndex = i),
                            itemBuilder: (_, i) => Image.network(
                              data.imageUrls[i],
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => const Icon(
                                  Icons.broken_image_outlined,
                                  size: 60,
                                  color: _C.muted),
                            ),
                          ),
                  ),
                  Positioned(
                    top: MediaQuery.paddingOf(context).top + 8,
                    left: 10,
                    child: _RoundButton(
                      icon: Icons.arrow_back_ios_new,
                      tooltip: 'Retour',
                      onTap: () => context.canPop()
                          ? context.pop()
                          : context.go('/'),
                    ),
                  ),
                  Positioned(
                    top: MediaQuery.paddingOf(context).top + 8,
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
                          style: const TextStyle(
                              color: Colors.white, fontSize: 15),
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
          if (data.coupons.isNotEmpty)
            SliverToBoxAdapter(child: _CouponStrip(coupons: data.coupons)),
          if (_needsPicker(data.buyOptions))
            SliverToBoxAdapter(
              child: _BuyOptionsBar(
                options: data.buyOptions,
                onTap: () => _addToCart(thenOpenCart: false),
              ),
            ),
          // ---- Titre, badges, description courte
          SliverToBoxAdapter(
            child: Container(
              color: Colors.white,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (expiry != null)
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEAF7EC),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        'Anti-gaspi · à consommer avant le $expiry',
                        style: const TextStyle(
                          color: Color(0xFF157A2B),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  Text(
                    p['name']?.toString() ?? 'Produit',
                    style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w600,
                      height: 1.35,
                    ),
                  ),
                  if (description.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xFF8A6D3B),
                        fontSize: 15,
                        height: 1.4,
                      ),
                    ),
                  ],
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
          // ---- Preuve sociale (ventes, avis, clients fidèles, rang)
          SliverToBoxAdapter(
            child: _SocialProofRow(productId: widget.productId),
          ),
          // ---- Garanties
          SliverToBoxAdapter(
            child: Container(
              color: Colors.white,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.local_shipping_outlined,
                          color: Color(0xFF1A9A3C)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _handlingText(shop['handling_hours']),
                          style: const TextStyle(
                            color: Color(0xFF1A9A3C),
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 14,
                    runSpacing: 6,
                    children: [
                      const _Guarantee('Paiement sécurisé', highlight: true),
                      const _Guarantee('Livraison suivie'),
                      const _Guarantee('Litige arbitré par la plateforme'),
                      if (offerGroupPrice != null)
                        const _Guarantee('Remboursé si le groupe échoue'),
                    ],
                  ),
                ],
              ),
            ),
          ),
          SliverToBoxAdapter(child: SampleRequestCard(productId: widget.productId)),
          SliverToBoxAdapter(
            child: ResellerPickCard(productId: widget.productId, price: priceNum),
          ),
          // ---- Avis
          SliverToBoxAdapter(
            child: _ReviewsSection(reviews: data.reviews),
          ),
          // ---- Questions-réponses
          SliverToBoxAdapter(
            child: _QuestionsSection(productId: widget.productId),
          ),
          // ---- Boutique : carte cliquable (logo, badges, retour)
          SliverToBoxAdapter(
            child: Container(
              margin: const EdgeInsets.only(top: 8),
              child: Material(
                color: Colors.white,
                child: InkWell(
                  onTap: shop['id'] == null
                      ? null
                      : () => context.push('/boutique/${shop['id']}'),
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
                                color: const Color(0xFF2F6FDB),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: ShopLogoImage(
                                raw: logo,
                                width: 60,
                                height: 60,
                                fallback: const Icon(Icons.storefront,
                                    color: Colors.white, size: 30),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    shop['name']?.toString() ?? 'Boutique',
                                    style: const TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  if (shop['id'] != null)
                                    ShopBadgesRow(shopId: '${shop['id']}'),
                                  if (shopOnVacation(Map<String, dynamic>.from(shop)))
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Text(
                                        '🏖 Boutique en pause ${vacationLabel(Map<String, dynamic>.from(shop))}'
                                        '${(shop['vacation_message'] ?? '').toString().isEmpty ? '' : ' · ${shop['vacation_message']}'}',
                                        style: const TextStyle(
                                            color: Colors.deepOrange,
                                            fontWeight: FontWeight.w600),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            if (shop['id'] != null) ...[
                              const SizedBox(width: 4),
                              const Text('Voir la boutique',
                                  style: TextStyle(color: _C.muted, fontSize: 13)),
                              const Icon(Icons.chevron_right, color: _C.muted),
                            ],
                          ],
                        ),
                        const SizedBox(height: 12),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 8),
                          decoration: BoxDecoration(
                            color: _C.page,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Row(
                            children: [
                              Icon(Icons.assignment_return_outlined,
                                  size: 18, color: _C.green),
                              SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Retour possible dans les 7 jours suivant la livraison, si l’article est en bon état.',
                                  style: TextStyle(fontSize: 13),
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
            ),
          ),
          // ---- Détails : description, caractéristiques, conditionnements
          if (description.isNotEmpty ||
              data.attributes.isNotEmpty ||
              productVariants(data.buyOptions).isNotEmpty)
            SliverToBoxAdapter(
              child: _DetailsSection(
                description: description,
                attributes: data.attributes,
                variants: productVariants(data.buyOptions),
              ),
            ),
          // ---- Images de présentation (galerie en grand)
          if (data.imageUrls.length > 1)
            SliverList.builder(
              itemCount: data.imageUrls.length - 1,
              itemBuilder: (_, i) => Image.network(
                data.imageUrls[i + 1],
                fit: BoxFit.fitWidth,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
          // ---- Explication des prix (transparence)
          SliverToBoxAdapter(
            child: _PriceExplanation(hasGroup: offerGroupPrice != null),
          ),
          RecommendedProductsSliver(
            title: 'Produits similaires',
            excludeProductId: widget.productId,
          ),
        ],
      ),
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (group != null)
            Container(
              color: _C.yellow,
              padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
              child: Row(
                children: [
                  const Icon(Icons.local_fire_department, color: _C.red),
                  const SizedBox(width: 8),
                  Expanded(
                    child: const Text(
                      'Achat groupé en cours : commandez pour le rejoindre',
                      style: TextStyle(fontSize: 15),
                    ),
                  ),
                  FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: _C.red),
                    onPressed: _busy ? null : () => _joinGroup(group),
                    child: const Text('Rejoindre'),
                  ),
                ],
              ),
            ),
          _BuyBar(
            price: price,
            groupPrice: offerGroupPrice,
            busy: _busy,
            onShop: shop['id'] == null
                ? null
                : () => context.push('/boutique/${shop['id']}'),
            favorite: _favorite == true,
            onFavorite: _toggleFavorite,
            onCart: () => context.push('/cart'),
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
            onBuyAlone: () => _addToCart(thenOpenCart: true),
            onAddToCart: () => _addToCart(thenOpenCart: false),
            onGroup: () => _joinGroup(group),
          ),
        ],
      ),
    );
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
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        'Économie ${_xof(saving)} FCFA',
                        style: const TextStyle(
                          color: _C.red,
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
              color: const Color(0xFFFFE14D),
              alignment: Alignment.center,
              padding: const EdgeInsets.all(8),
              child: Text(
                shopGroupSold > 0
                    ? 'Boutique :\n${_compact(shopGroupSold)} achats\ngroupés réussis'
                    : 'Achat groupé\nen cours',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Color(0xFF7A2E00),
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
                              style: TextStyle(color: Color(0xFFFFE14D)),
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

class _Guarantee extends StatelessWidget {
  const _Guarantee(this.label, {this.highlight = false});

  final String label;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.verified_user,
            size: 16, color: highlight ? _C.green : _C.muted),
        const SizedBox(width: 4),
        Text(
          label,
          style: TextStyle(
            fontSize: 15,
            color: highlight ? _C.green : const Color(0xFF555555),
          ),
        ),
      ],
    );
  }
}

class _ReviewsSection extends StatelessWidget {
  const _ReviewsSection({required this.reviews});

  final List<Map<String, dynamic>> reviews;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 8),
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Avis des acheteurs', style: TextStyle(fontSize: 19)),
          const SizedBox(height: 8),
          if (reviews.isEmpty)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text(
                'Pas encore d’avis sur ce produit.',
                style: TextStyle(color: _C.muted),
              ),
            ),
          for (final r in reviews)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      for (var i = 1; i <= 5; i++)
                        Icon(
                          i <= ((r['rating'] as num?)?.toInt() ?? 0)
                              ? Icons.star
                              : Icons.star_border,
                          size: 16,
                          color: const Color(0xFFF5A623),
                        ),
                      const SizedBox(width: 6),
                      const Text(
                        'Acheteur vérifié',
                        style: TextStyle(color: _C.muted, fontSize: 13),
                      ),
                    ],
                  ),
                  if ((r['body']?.toString() ?? '').isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        r['body'].toString(),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 15, height: 1.45),
                      ),
                    ),
                ],
              ),
            ),
        ],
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
      if (variants.isNotEmpty) '${variants.length} conditionnement(s)',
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
              const Icon(Icons.inventory_2_outlined, color: Color(0xFFFF6A00)),
              const SizedBox(width: 10),
              Expanded(
                child: Text(parts.join(' · '),
                    style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
              const Text('Choisir', style: TextStyle(color: Color(0xFFFF6A00))),
              const Icon(Icons.chevron_right, color: Color(0xFF8C8C8C)),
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
  final VoidCallback onSupport;
  final VoidCallback onBuyAlone;
  final VoidCallback onGroup;

  num get _saving => groupPrice == null
      ? 0
      : (num.tryParse('$price') ?? 0) - (num.tryParse('$groupPrice') ?? 0);

  @override
  Widget build(BuildContext context) {
    Widget small(IconData icon, String label, VoidCallback? onTap,
            {Color? color}) =>
        Expanded(
          flex: 2,
          child: InkWell(
            onTap: onTap,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 26, color: color ?? const Color(0xFF555555)),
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

    Widget big(Color color, String top, String bottom, VoidCallback onTap,
            int flex) =>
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
                      style: const TextStyle(
                        color: Colors.white,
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
                      style: const TextStyle(color: Colors.white, fontSize: 15),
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
              small(Icons.shopping_cart_outlined, 'Panier', onCart),
              small(Icons.support_agent, 'Service', onSupport),
              if (dishMode)
                big(_C.red, '${_xof(price)} F', 'Commander ce plat', onBuyAlone, 9)
              else if (groupPrice != null) ...[
              // Comme Pinduoduo : prix seul | prix groupé.
              big(_C.redSoft, '${_xof(price)} F', 'Achat seul', onBuyAlone, 4),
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
              big(_C.redSoft, 'Ajouter', 'au panier', onAddToCart, 4),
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
                      color: Color(0xFFE5322D), fontWeight: FontWeight.w700)),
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
                      color: Color(0xFF1FA83C), fontWeight: FontWeight.w700)),
              Expanded(
                child: Text(
                  answer ??
                      (mine
                          ? 'Votre question attend la réponse du vendeur.'
                          : 'En attente de réponse.'),
                  style: TextStyle(
                    color: answer == null
                        ? const Color(0xFF999999)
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
class _SocialProofRow extends ConsumerStatefulWidget {
  const _SocialProofRow({required this.productId});

  final String productId;

  @override
  ConsumerState<_SocialProofRow> createState() => _SocialProofRowState();
}

class _SocialProofRowState extends ConsumerState<_SocialProofRow> {
  late final Future<Map<String, dynamic>> _future = _load();

  Future<Map<String, dynamic>> _load() async {
    try {
      return await ref.read(catalogRepositoryProvider)?.socialProof(
                widget.productId,
              ) ??
          const {};
    } catch (_) {
      return const {};
    }
  }

  int _int(dynamic v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>>(
      future: _future,
      builder: (context, snapshot) {
        final data = snapshot.data ?? const <String, dynamic>{};
        final sold = _int(data['sold_total']);
        final reviews = _int(data['reviews_count']);
        final repeat = _int(data['repeat_buyers']);
        final rank = _int(data['category_rank']);
        final rating = data['rating_avg'] is num
            ? (data['rating_avg'] as num).toDouble()
            : double.tryParse('${data['rating_avg']}');
        final chips = <String>[
          if (sold > 0) '${formatSoldCount(sold)} vendus',
          if (reviews > 0 && rating != null)
            '★ ${rating.toStringAsFixed(1).replaceAll('.', ',')} ($reviews avis)',
          if (repeat > 0) '$repeat clients fidèles',
          if (rank > 0 && rank <= 10) 'N°$rank des ventes de la catégorie',
        ];
        if (chips.isEmpty) return const SizedBox.shrink();
        return Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final chip in chips)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    border: Border.all(color: const Color(0xFFE0E0E0)),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    chip,
                    style: const TextStyle(
                      fontSize: 13,
                      color: Color(0xFF555555),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}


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

/// « Détails du produit » : description, tableau des caractéristiques et
/// des conditionnements (comme « Product Attributes » sur 1688).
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
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Détails du produit', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w600)),
          if (description.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(description, style: const TextStyle(fontSize: 16, height: 1.5)),
          ],
          if (attributes.isNotEmpty) ...[
            const SizedBox(height: 16),
            const Text('Caractéristiques', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Table(
              columnWidths: const {0: FlexColumnWidth(2), 1: FlexColumnWidth(3)},
              border: border,
              children: [
                for (final a in attributes)
                  row('${a['attribute_name']}', '${a['attribute_value']}'),
              ],
            ),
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
        ],
      ),
    );
  }
}

/// « Explication des prix », comme le 价格说明 de Pinduoduo.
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
