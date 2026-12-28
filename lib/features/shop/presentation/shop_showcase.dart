import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import '../../../core/format/fcfa_text.dart';
import '../../../core/format/weight_text.dart';
import '../../../core/theme/app_colors.dart';
import '../../catalog/presentation/widgets/product_grid.dart'
    show soldCountOf;
import '../../catalog/presentation/widgets/favorite_heart.dart';
import '../../catalog/presentation/widgets/kilo_quantity_bar.dart'
    show isMeatProduct, pricePerKg;
import 'shop_logo.dart';

// ---------------------------------------------------------------------------
// Présentoir des boutiques de restauration rapide, pizzerias, restaurants et
// boucheries : en-tête avec recherche, grande bannière, catégories en ronds,
// articles populaires avec badge, bandeau d'offre et rappels utiles.
// Tout le contenu vient des articles de la boutique : rien n'est inventé.
// ---------------------------------------------------------------------------

enum ShowcaseKind { fastFood, pizzeria, restaurant, butcher }

num _num(Object? v) => v is num ? v : num.tryParse('${v ?? ''}') ?? 0;

String? productCategoryName(Map<String, dynamic> p) {
  final c = p['categories'];
  final row = c is List ? (c.isEmpty ? null : c.first) : c;
  final name = row is Map ? row['name']?.toString().trim() : null;
  return name == null || name.isEmpty ? null : name;
}

/// Quel présentoir pour cette boutique ? null = page boutique classique.
/// - restaurant : selon son type (fast-food, pizzeria, autre) ;
/// - boucherie : « boucher » dans le nom ou la description, ou au moins la
///   moitié des articles en viande.
ShowcaseKind? showcaseKindFor({
  String? restaurantType,
  String shopName = '',
  String description = '',
  List<Map<String, dynamic>> products = const [],
}) {
  if (restaurantType != null && restaurantType.trim().isNotEmpty) {
    switch (restaurantType.trim().toUpperCase()) {
      case 'FAST_FOOD':
        return ShowcaseKind.fastFood;
      case 'PIZZERIA':
        return ShowcaseKind.pizzeria;
      default:
        return ShowcaseKind.restaurant;
    }
  }
  final text = '$shopName $description'.toLowerCase();
  if (text.contains('boucher')) return ShowcaseKind.butcher;
  if (products.isNotEmpty) {
    final meat = products.where(isMeatProduct).length;
    if (meat * 2 >= products.length) return ShowcaseKind.butcher;
  }
  return null;
}

/// Remise en % (prix barré), 0 sans promotion.
int discountPercent(Map<String, dynamic> p) {
  final old = _num(p['compare_at_price']);
  final now = _num(p['price']);
  if (old <= now || old <= 0) return 0;
  return ((old - now) * 100 / old).round();
}

/// Plus forte remise de la boutique.
int maxDiscountPercent(List<Map<String, dynamic>> products) => products.fold(
    0, (best, p) => discountPercent(p) > best ? discountPercent(p) : best);

/// Note et nombre d'avis d'un article.
({double? rating, int count}) productRating(Map<String, dynamic> p) {
  final raw = p['product_sales_stats'];
  final s = raw is List ? (raw.isEmpty ? null : raw.first) : raw;
  if (s is! Map) return (rating: null, count: 0);
  final count = _num(s['reviews_count']).toInt();
  if (count <= 0) return (rating: null, count: 0);
  return (rating: _num(s['rating_avg']).toDouble(), count: count);
}

enum ShowcaseBadgeTone { red, yellow, green }

/// Badge d'une carte : remise, meilleure vente, nouveau, populaire.
({String label, ShowcaseBadgeTone tone})? showcaseBadge(
  Map<String, dynamic> p, {
  required bool topSeller,
  required DateTime now,
}) {
  final d = discountPercent(p);
  if (d > 0) return (label: '−$d %', tone: ShowcaseBadgeTone.red);
  if (topSeller) {
    return (label: 'Meilleure vente', tone: ShowcaseBadgeTone.red);
  }
  final created = DateTime.tryParse('${p['created_at']}');
  if (created != null && now.difference(created).inDays < 14) {
    return (label: 'Nouveau', tone: ShowcaseBadgeTone.green);
  }
  if (soldCountOf(p) > 0) {
    return (label: 'Populaire', tone: ShowcaseBadgeTone.yellow);
  }
  return null;
}

/// Articles les plus demandés : ventes, puis remise, puis ordre d'origine.
List<Map<String, dynamic>> popularProducts(List<Map<String, dynamic>> products,
    {int max = 6}) {
  final indexed = [for (var i = 0; i < products.length; i++) (i, products[i])];
  indexed.sort((a, b) {
    final s = soldCountOf(b.$2).compareTo(soldCountOf(a.$2));
    if (s != 0) return s;
    final d = discountPercent(b.$2).compareTo(discountPercent(a.$2));
    if (d != 0) return d;
    return a.$1.compareTo(b.$1);
  });
  return [for (final e in indexed.take(max)) e.$2];
}

/// Identifiant de l'article le plus vendu (null si aucune vente).
String? topSellerId(List<Map<String, dynamic>> products) {
  String? id;
  var best = 0;
  for (final p in products) {
    final s = soldCountOf(p);
    if (s > best) {
      best = s;
      id = '${p['id']}';
    }
  }
  return id;
}

/// Articles mis en avant dans la bannière : promotions d'abord, puis les
/// plus vendus ; 3 au plus.
List<Map<String, dynamic>> bannerProducts(List<Map<String, dynamic>> products) {
  final promo = [...products.where((p) => discountPercent(p) > 0)]
    ..sort((a, b) => discountPercent(b).compareTo(discountPercent(a)));
  final out = <Map<String, dynamic>>[...promo.take(3)];
  for (final p in popularProducts(products, max: products.length)) {
    if (out.length >= 3) break;
    if (!out.any((o) => '${o['id']}' == '${p['id']}')) out.add(p);
  }
  return out;
}

class ShowcaseCategory {
  const ShowcaseCategory(this.label, this.productIds);
  final String label;
  final Set<String> productIds;
}

/// Catégories en ronds : les menus du restaurant (s'il y en a au moins 2),
/// sinon les catégories des articles. Liste vide s'il n'y a qu'un groupe.
List<ShowcaseCategory> showcaseCategories(
  List<Map<String, dynamic>> products, {
  List<Map<String, dynamic>> menus = const [],
}) {
  final ids = {for (final p in products) '${p['id']}'};
  final fromMenus = <ShowcaseCategory>[];
  for (final m in menus) {
    final items = m['restaurant_menu_items'];
    final inMenu = <String>{
      if (items is List)
        for (final i in items.whereType<Map>())
          if (i['active'] != false && ids.contains('${i['product_id']}'))
            '${i['product_id']}',
    };
    final name = m['name']?.toString().trim() ?? '';
    if (inMenu.isNotEmpty && name.isNotEmpty) {
      fromMenus.add(ShowcaseCategory(name, inMenu));
    }
  }
  if (fromMenus.length >= 2) return fromMenus;

  final byName = <String, Set<String>>{};
  for (final p in products) {
    final name = productCategoryName(p);
    if (name == null) continue;
    byName.putIfAbsent(name, () => <String>{}).add('${p['id']}');
  }
  if (byName.length < 2) return const [];
  return [for (final e in byName.entries) ShowcaseCategory(e.key, e.value)];
}

/// Filtre : catégorie choisie (null = tout), promotions seules, recherche.
List<Map<String, dynamic>> filterShowcase(
  List<Map<String, dynamic>> products, {
  ShowcaseCategory? category,
  bool promoOnly = false,
  String query = '',
}) {
  final q = query.trim().toLowerCase();
  return [
    for (final p in products)
      if ((category == null || category.productIds.contains('${p['id']}')) &&
          (!promoOnly || discountPercent(p) > 0) &&
          (q.isEmpty ||
              '${p['name'] ?? ''} ${p['description'] ?? ''}'
                  .toLowerCase()
                  .contains(q)))
        p,
  ];
}

/// Boutique vérifiée par l'équipe (shops.verification_status).
bool shopIsVerified(Map<String, dynamic> shop) =>
    shop['verification_status']?.toString() == 'VERIFIED';

/// Nom court sous un rond : sans la précision entre parenthèses.
String shortCategoryLabel(String label) {
  final short = label.replaceAll(RegExp(r'\s*\(.*?\)'), '').trim();
  return short.isEmpty ? label : short;
}

/// « 11 h », « 11 h 30 » depuis « 11:30:00 ».
String? hourText(Object? time) {
  final parts = '${time ?? ''}'.split(':');
  if (parts.length < 2) return null;
  final h = int.tryParse(parts[0]);
  final m = int.tryParse(parts[1]);
  if (h == null || m == null) return null;
  return m == 0 ? '$h h' : '$h h ${m.toString().padLeft(2, '0')}';
}

/// Horaires d'ouverture affichés, null si inconnus ou ouvert toute la journée.
String? openingHoursText(Object? opensAt, Object? closesAt) {
  final o = hourText(opensAt);
  final c = hourText(closesAt);
  if (o == null || c == null) return null;
  if ('$opensAt'.startsWith('00:00') && '$closesAt'.startsWith('23:59')) {
    return 'Ouvert 24 h/24';
  }
  return '$o – $c';
}

/// Textes propres à chaque type de boutique.
class ShowcaseCopy {
  const ShowcaseCopy({
    required this.searchHint,
    required this.popularTitle,
    required this.allTitle,
    required this.allIcon,
  });
  final String searchHint;
  final String popularTitle;
  final String allTitle;
  final IconData allIcon;

  static ShowcaseCopy of(ShowcaseKind kind) {
    switch (kind) {
      case ShowcaseKind.fastFood:
        return const ShowcaseCopy(
          searchHint: 'Rechercher un burger, un menu…',
          popularTitle: 'Menus populaires',
          allTitle: 'Toute la carte',
          allIcon: Icons.lunch_dining,
        );
      case ShowcaseKind.pizzeria:
        return const ShowcaseCopy(
          searchHint: 'Rechercher une pizza…',
          popularTitle: 'Pizzas populaires',
          allTitle: 'Toute la carte',
          allIcon: Icons.local_pizza,
        );
      case ShowcaseKind.restaurant:
        return const ShowcaseCopy(
          searchHint: 'Rechercher un plat…',
          popularTitle: 'Plats populaires',
          allTitle: 'Toute la carte',
          allIcon: Icons.restaurant,
        );
      case ShowcaseKind.butcher:
        return const ShowcaseCopy(
          searchHint: 'Rechercher une viande, un morceau…',
          popularTitle: 'Meilleures ventes',
          allTitle: 'Toute la boucherie',
          allIcon: Icons.outdoor_grill,
        );
    }
  }
}

// ---------------------------------------------------------------------------
// Écran
// ---------------------------------------------------------------------------

const _page = Color(0xFFFFF8F1);
const _cardShadow = [
  BoxShadow(color: Color(0x14000000), blurRadius: 10, offset: Offset(0, 3)),
];

class ShopShowcaseView extends StatefulWidget {
  const ShopShowcaseView({
    super.key,
    required this.kind,
    required this.shop,
    required this.products,
    required this.imageUrl,
    required this.onAdd,
    required this.onOpenProduct,
    required this.onOpenCart,
    required this.onFollow,
    required this.onChat,
    required this.onRefresh,
    required this.onShowReviews,
    this.restaurant,
    this.menus = const [],
    this.following = false,
    this.cartCount = 0,
    this.rating,
    this.reviewsCount = 0,
    this.vacation,
  });

  final ShowcaseKind kind;
  final Map<String, dynamic> shop;
  final List<Map<String, dynamic>> products;
  final Map<String, dynamic>? restaurant;
  final List<Map<String, dynamic>> menus;
  final bool following;
  final int cartCount;
  final double? rating;
  final int reviewsCount;
  final String? vacation;
  final Future<String?> Function(Map<String, dynamic> product) imageUrl;
  final Future<void> Function(Map<String, dynamic> product) onAdd;
  final void Function(Map<String, dynamic> product) onOpenProduct;
  final VoidCallback onOpenCart;
  final VoidCallback onFollow;
  final VoidCallback onChat;
  final Future<void> Function() onRefresh;
  final VoidCallback onShowReviews;

  @override
  State<ShopShowcaseView> createState() => _ShopShowcaseViewState();
}

class _ShopShowcaseViewState extends State<ShopShowcaseView> {
  final _search = TextEditingController();
  final _allKey = GlobalKey();
  final _banner = PageController();
  int _bannerIndex = 0;
  int _category = 0; // 0 = Tout
  bool _promoOnly = false;

  @override
  void dispose() {
    _search.dispose();
    _banner.dispose();
    super.dispose();
  }

  void _showAll({bool promo = false}) {
    setState(() {
      _promoOnly = promo;
      if (promo) _category = 0;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _allKey.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(ctx,
            duration: const Duration(milliseconds: 350));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final copy = ShowcaseCopy.of(widget.kind);
    final categories =
        showcaseCategories(widget.products, menus: widget.menus);
    final selected = _category > 0 && _category <= categories.length
        ? categories[_category - 1]
        : null;
    final visible = filterShowcase(widget.products,
        category: selected, promoOnly: _promoOnly, query: _search.text);
    final popular = popularProducts(visible);
    final top = topSellerId(widget.products);
    final banner = bannerProducts(widget.products);
    final maxDiscount = maxDiscountPercent(widget.products);
    final filtering =
        _search.text.trim().isNotEmpty || selected != null || _promoOnly;

    return ColoredBox(
      color: _page,
      child: RefreshIndicator(
        onRefresh: widget.onRefresh,
        child: CustomScrollView(
          // Tirer pour actualiser marche même quand la page est courte.
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            if ((widget.shop['cover_url']?.toString() ?? '').trim().isNotEmpty)
              SliverToBoxAdapter(
                child: ShopCoverBanner(raw: widget.shop['cover_url'].toString()),
              ),
            SliverToBoxAdapter(child: _header(context)),
            SliverToBoxAdapter(child: _searchBar(copy)),
            if (widget.vacation != null)
              SliverToBoxAdapter(
                child: Container(
                  margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.yellowSoft,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text('🌴 ${widget.vacation}',
                      style: const TextStyle(fontSize: 13)),
                ),
              ),
            if (banner.isNotEmpty && !filtering)
              SliverToBoxAdapter(child: _bannerCarousel(banner)),
            if (categories.isNotEmpty)
              SliverToBoxAdapter(child: _categoryRow(copy, categories)),
            if (popular.isNotEmpty) ...[
              SliverToBoxAdapter(
                child: _sectionTitle(copy.popularTitle,
                    action: 'Tout voir', onAction: _showAll),
              ),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 262,
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
                    scrollDirection: Axis.horizontal,
                    itemCount: popular.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 12),
                    itemBuilder: (_, i) => SizedBox(
                      width: 168,
                      child: _card(popular[i], top),
                    ),
                  ),
                ),
              ),
            ],
            if (maxDiscount > 0 && !_promoOnly)
              SliverToBoxAdapter(child: _offerBand(maxDiscount)),
            SliverToBoxAdapter(child: _trustRow()),
            SliverToBoxAdapter(
              child: KeyedSubtree(
                key: _allKey,
                child: _sectionTitle(
                  _promoOnly
                      ? 'Promotions'
                      : (selected?.label ?? copy.allTitle),
                  action: _promoOnly ? 'Tout afficher' : null,
                  onAction: _promoOnly ? () => _showAll(promo: false) : null,
                ),
              ),
            ),
            if (visible.isEmpty)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: Text('Aucun article trouvé.')),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                sliver: SliverLayoutBuilder(builder: (context, c) {
                  final columns = c.crossAxisExtent >= 700 ? 3 : 2;
                  return SliverGrid(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 12,
                      mainAxisExtent: 250,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (_, i) => _card(visible[i], top),
                      childCount: visible.length,
                    ),
                  );
                }),
              ),
          ],
        ),
      ),
    );
  }

  // ------------------------------------------------------------- En-tête
  Widget _roundIcon(IconData icon, VoidCallback onTap,
      {String? tooltip, int badge = 0, Color color = AppColors.ink}) {
    final button = Material(
      color: Colors.white,
      shape: const CircleBorder(),
      elevation: 1.5,
      shadowColor: const Color(0x33000000),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Icon(icon, size: 22, color: color),
        ),
      ),
    );
    final withBadge = badge <= 0
        ? button
        : Badge(
            backgroundColor: AppColors.red,
            label: Text('$badge'),
            child: button,
          );
    return tooltip == null ? withBadge : Tooltip(message: tooltip, child: withBadge);
  }

  Widget _header(BuildContext context) {
    final shop = widget.shop;
    final name = shop['name']?.toString() ?? 'Boutique';
    final logo = shop['logo_url']?.toString() ?? '';
    final description = shop['description']?.toString().trim() ?? '';
    final top = MediaQuery.paddingOf(context).top;
    final icon = ShowcaseCopy.of(widget.kind).allIcon;
    final hasReviews = widget.rating != null && widget.reviewsCount > 0;
    final verified = shopIsVerified(shop);
    return Padding(
      padding: EdgeInsets.fromLTRB(12, top + 8, 12, 12),
      child: Column(
        children: [
          Row(
            children: [
              _roundIcon(
                Icons.arrow_back,
                () => context.canPop() ? context.pop() : context.go('/'),
                tooltip: 'Retour',
              ),
              const Spacer(),
              _roundIcon(
                widget.following ? Icons.favorite : Icons.favorite_border,
                widget.onFollow,
                tooltip: widget.following ? 'Boutique suivie' : 'Suivre',
                color: widget.following ? AppColors.red : AppColors.ink,
              ),
              const SizedBox(width: 8),
              _roundIcon(Icons.chat_bubble_outline, widget.onChat,
                  tooltip: 'Écrire à la boutique'),
              const SizedBox(width: 8),
              _roundIcon(Icons.shopping_bag_outlined, widget.onOpenCart,
                  tooltip: 'Panier', badge: widget.cartCount),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              const SizedBox(width: 4),
              ClipOval(
                child: Container(
                  width: 56,
                  height: 56,
                  color: Colors.white,
                  child: ShopLogoImage(
                    raw: logo,
                    width: 56,
                    height: 56,
                    fallback: Icon(icon, color: AppColors.red),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Bienvenue chez',
                        style: TextStyle(
                            fontSize: 12.5, color: AppColors.textMuted)),
                    Text(name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 22,
                            height: 1.1,
                            fontWeight: FontWeight.w900,
                            color: AppColors.red)),
                    if (verified)
                      Container(
                        margin: const EdgeInsets.only(top: 4, bottom: 2),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: AppColors.greenSoft,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.verified,
                                size: 15, color: AppColors.green),
                            SizedBox(width: 4),
                            Text('Boutique vérifiée',
                                style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.greenDark)),
                          ],
                        ),
                      ),
                    if (description.isNotEmpty)
                      Text(description,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 12.5, color: AppColors.ink)),
                    InkWell(
                      onTap: widget.onShowReviews,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          hasReviews
                              ? '★ ${widget.rating!.toStringAsFixed(1).replaceAll('.', ',')} · ${widget.reviewsCount} avis'
                              : 'Pas encore d’avis',
                          style: const TextStyle(
                              fontSize: 12, color: AppColors.textMuted),
                        ),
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

  Widget _searchBar(ShowcaseCopy copy) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      child: Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(28),
          boxShadow: _cardShadow,
        ),
        child: TextField(
          controller: _search,
          onChanged: (_) => setState(() {}),
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: copy.searchHint,
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _search.text.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Effacer',
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(_search.clear),
                  ),
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            filled: false,
            contentPadding: const EdgeInsets.symmetric(vertical: 14),
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------------------ Bannière
  Widget _bannerCarousel(List<Map<String, dynamic>> items) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: SizedBox(
        height: 196,
        child: Stack(
          children: [
            PageView.builder(
              controller: _banner,
              itemCount: items.length,
              onPageChanged: (i) => setState(() => _bannerIndex = i),
              itemBuilder: (_, i) => _bannerSlide(items[i]),
            ),
            if (items.length > 1)
              Positioned(
                bottom: 10,
                left: 0,
                right: 0,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < items.length; i++)
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        width: i == _bannerIndex ? 18 : 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: i == _bannerIndex
                              ? AppColors.yellow
                              : Colors.white70,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _bannerSlide(Map<String, dynamic> p) {
    final d = discountPercent(p);
    final pizzeria = widget.kind == ShowcaseKind.pizzeria;
    final kicker = d > 0 ? 'PROMOTION' : 'À LA UNE';
    final description = p['description']?.toString().trim() ?? '';
    final perKg = widget.kind == ShowcaseKind.butcher
        ? pricePerKg(p['price'], p['weight_grams'])
        : null;
    final priceLine = perKg != null
        ? '${amountText(perKg)} F / kg'
        : fcfaText(p['price']);
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: pizzeria
                ? const [Color(0xFF1B1B1B), Color(0xFF4A0D14)]
                : const [AppColors.redDark, AppColors.red],
          ),
        ),
        child: Row(
          children: [
            Expanded(
              flex: 11,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 6, 22),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: AppColors.yellow,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(kicker,
                          style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: AppColors.onYellow)),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      (p['name']?.toString() ?? '').toUpperCase(),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 20,
                          height: 1.05,
                          fontWeight: FontWeight.w900),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      d > 0
                          ? '−$d % · $priceLine'
                          : (description.isEmpty ? priceLine : description),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: Colors.white, fontSize: 12.5, height: 1.25),
                    ),
                    const Spacer(),
                    SizedBox(
                      height: 36,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: AppColors.red,
                          padding: const EdgeInsets.only(left: 14, right: 6),
                        ),
                        onPressed: () => widget.onOpenProduct(p),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('Commander',
                                style: TextStyle(fontWeight: FontWeight.w800)),
                            SizedBox(width: 6),
                            CircleAvatar(
                              radius: 12,
                              backgroundColor: AppColors.red,
                              child: Icon(Icons.arrow_forward,
                                  size: 15, color: Colors.white),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              flex: 9,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(0, 14, 12, 26),
                child: _ProductImage(
                  future: widget.imageUrl(p),
                  name: p['name']?.toString() ?? '',
                  radius: 100,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------- Catégories
  Widget _categoryRow(ShowcaseCopy copy, List<ShowcaseCategory> categories) {
    Map<String, dynamic>? firstOf(ShowcaseCategory c) {
      for (final p in widget.products) {
        if (c.productIds.contains('${p['id']}')) return p;
      }
      return null;
    }

    return SizedBox(
      height: 118,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        scrollDirection: Axis.horizontal,
        itemCount: categories.length + 1,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (_, i) {
          final active = i == _category && !_promoOnly;
          final label = i == 0 ? 'Tout' : shortCategoryLabel(categories[i - 1].label);
          final sample = i == 0 ? null : firstOf(categories[i - 1]);
          return InkWell(
            borderRadius: BorderRadius.circular(40),
            onTap: () => setState(() {
              _category = i;
              _promoOnly = false;
            }),
            child: SizedBox(
              width: 76,
              child: Column(
                children: [
                  Container(
                    width: 64,
                    height: 64,
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: active ? AppColors.redSoft : Colors.white,
                      border: Border.all(
                          color: active ? AppColors.red : Colors.transparent,
                          width: 2),
                      boxShadow: _cardShadow,
                    ),
                    child: sample == null
                        ? Icon(copy.allIcon, color: AppColors.red, size: 30)
                        : _ProductImage(
                            future: widget.imageUrl(sample),
                            name: label,
                            radius: 40,
                          ),
                  ),
                  const SizedBox(height: 6),
                  Text(label,
                      maxLines: 2,
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 12,
                          height: 1.15,
                          fontWeight:
                              active ? FontWeight.w800 : FontWeight.w500,
                          color: active ? AppColors.red : AppColors.ink)),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _sectionTitle(String title,
      {String? action, VoidCallback? onAction}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 8, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(title,
                style: const TextStyle(
                    fontSize: 18, fontWeight: FontWeight.w800)),
          ),
          if (action != null)
            TextButton(
              onPressed: onAction,
              style: TextButton.styleFrom(foregroundColor: AppColors.red),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(action,
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(width: 4),
                  const Icon(Icons.arrow_forward, size: 16),
                ],
              ),
            ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------- Carte
  Widget _card(Map<String, dynamic> p, String? topId) {
    final badge = showcaseBadge(p,
        topSeller: topId != null && topId == '${p['id']}', now: DateTime.now());
    final r = productRating(p);
    final description = p['description']?.toString().trim() ?? '';
    final perKg = widget.kind == ShowcaseKind.butcher
        ? pricePerKg(p['price'], p['weight_grams'])
        : null;
    final old = discountPercent(p) > 0 ? p['compare_at_price'] : null;
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      elevation: 1.5,
      shadowColor: const Color(0x22000000),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => widget.onOpenProduct(p),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: 104,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: _ProductImage(
                        future: widget.imageUrl(p),
                        name: p['name']?.toString() ?? '',
                        radius: 12,
                      ),
                    ),
                    if (badge != null)
                      Positioned(
                        top: 4,
                        left: 4,
                        child: _Badge(label: badge.label, tone: badge.tone),
                      ),
                    if (p['id'] != null)
                      Positioned(
                        top: 4,
                        right: 4,
                        child: FavoriteHeart(productId: '${p['id']}', size: 28),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Text(p['name']?.toString() ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w800)),
              const SizedBox(height: 2),
              Text(
                perKg != null && _num(p['weight_grams']) > 0
                    ? '${formatWeight(p['weight_grams'])} · ${amountText(p['price'])} F le morceau'
                    : description,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 11.5, color: AppColors.textMuted, height: 1.25),
              ),
              const SizedBox(height: 4),
              if (r.rating != null)
                Row(
                  children: [
                    const Icon(Icons.star, size: 14, color: AppColors.star),
                    const SizedBox(width: 3),
                    Text(
                      '${r.rating!.toStringAsFixed(1).replaceAll('.', ',')} (${r.count})',
                      style: const TextStyle(
                          fontSize: 11.5, color: AppColors.textMuted),
                    ),
                  ],
                ),
              const Spacer(),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (old != null && perKg == null)
                          Text(fcfaText(old),
                              style: const TextStyle(
                                  fontSize: 11,
                                  color: AppColors.textMuted,
                                  decoration: TextDecoration.lineThrough)),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            perKg != null
                                ? '${amountText(perKg)} F / kg'
                                : fcfaText(p['price']),
                            style: const TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w900,
                                color: AppColors.ink),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  _AddButton(onTap: () => widget.onAdd(p)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------------- Bandeau d'offre
  Widget _offerBand(int discount) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 14),
      padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: const LinearGradient(
          colors: [AppColors.yellowSoft, AppColors.redSoft],
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('OFFRE DE LA BOUTIQUE',
                    style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: AppColors.red)),
                const SizedBox(height: 2),
                Text('Jusqu’à −$discount %',
                    style: const TextStyle(
                        fontSize: 22, fontWeight: FontWeight.w900)),
                const Text('Sur une sélection d’articles',
                    style:
                        TextStyle(fontSize: 12.5, color: AppColors.textMuted)),
                const SizedBox(height: 8),
                SizedBox(
                  height: 34,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                        backgroundColor: AppColors.red,
                        padding: const EdgeInsets.symmetric(horizontal: 14)),
                    onPressed: () => _showAll(promo: true),
                    child: const Text('Voir les promos'),
                  ),
                ),
              ],
            ),
          ),
          Container(
            width: 84,
            height: 84,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              color: AppColors.red,
              shape: BoxShape.circle,
            ),
            child: Text('−$discount %',
                textAlign: TextAlign.center,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w900)),
          ),
        ],
      ),
    );
  }

  // ------------------------------------------------------- Rappels utiles
  Widget _trustRow() {
    final r = widget.restaurant;
    final items = <(IconData, String)>[];
    if (widget.kind == ShowcaseKind.butcher) {
      items
        ..add((Icons.scale_outlined, 'Prix au kg'))
        ..add((Icons.straighten, 'Poids indiqué'));
    } else {
      final hours = openingHoursText(r?['opens_at'], r?['closes_at']);
      final prep = _num(r?['preparation_time_min']).toInt();
      if (prep > 0) items.add((Icons.timer_outlined, 'Prêt en $prep min'));
      if (hours != null) items.add((Icons.schedule, hours));
      items.add(r?['delivery_available'] == false
          ? (Icons.storefront_outlined, 'À emporter')
          : (Icons.delivery_dining_outlined, 'Livraison'));
    }
    final shown = items.take(3).toList();
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: _cardShadow,
      ),
      child: Row(
        children: [
          for (var i = 0; i < shown.length; i++) ...[
            if (i > 0)
              Container(width: 1, height: 36, color: AppColors.border),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Column(
                  children: [
                    Icon(shown[i].$1, size: 22, color: AppColors.green),
                    const SizedBox(height: 4),
                    Text(shown[i].$2,
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            fontSize: 11.5, fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.label, required this.tone});
  final String label;
  final ShowcaseBadgeTone tone;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = switch (tone) {
      ShowcaseBadgeTone.red => (AppColors.red, Colors.white),
      ShowcaseBadgeTone.yellow => (AppColors.yellow, AppColors.onYellow),
      ShowcaseBadgeTone.green => (AppColors.green, Colors.white),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(label,
          style: TextStyle(
              color: fg, fontSize: 10.5, fontWeight: FontWeight.w800)),
    );
  }
}

class _AddButton extends StatefulWidget {
  const _AddButton({required this.onTap});
  final Future<void> Function() onTap;

  @override
  State<_AddButton> createState() => _AddButtonState();
}

class _AddButtonState extends State<_AddButton> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Ajouter au panier',
      child: Material(
        color: AppColors.red,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: _busy
              ? null
              : () async {
                  setState(() => _busy = true);
                  try {
                    await widget.onTap();
                  } finally {
                    if (mounted) setState(() => _busy = false);
                  }
                },
          child: SizedBox(
            width: 34,
            height: 34,
            child: _busy
                ? const Padding(
                    padding: EdgeInsets.all(9),
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white),
                  )
                : const Icon(Icons.add, color: Colors.white, size: 22),
          ),
        ),
      ),
    );
  }
}

class _ProductImage extends StatelessWidget {
  const _ProductImage({
    required this.future,
    required this.name,
    required this.radius,
  });
  final Future<String?> future;
  final String name;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: FutureBuilder<String?>(
        future: future,
        builder: (_, snap) {
          final url = snap.data;
          if (url == null) {
            return Container(
              color: AppColors.redSoft,
              alignment: Alignment.center,
              child: Text(name.isEmpty ? '🍽️' : name.characters.first,
                  style: const TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w800,
                      color: AppColors.red)),
            );
          }
          return Image.network(
            url,
            fit: BoxFit.cover,
            width: double.infinity,
            height: double.infinity,
            cacheWidth: 600,
            errorBuilder: (_, _, _) => Container(
              color: AppColors.redSoft,
              alignment: Alignment.center,
              child: const Icon(Icons.image_not_supported_outlined,
                  color: AppColors.red),
            ),
          );
        },
      ),
    );
  }
}
