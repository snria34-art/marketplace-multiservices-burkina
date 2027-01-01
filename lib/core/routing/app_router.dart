import '../../features/checkout/presentation/order_placed_page.dart';
import '../../features/payment/mobile_money.dart';
import '../../features/payment/presentation/mobile_money_payment_page.dart';
import '../../features/admin/presentation/admin_delivery_incidents_page.dart';
import '../../features/returns/presentation/returns_pages.dart';
import '../../features/geo/villes_page.dart';
import '../../features/account/presentation/addresses_page.dart';
import '../../features/account/presentation/login_change_page.dart';
import '../../features/account/presentation/profile_complete_page.dart';
import '../../features/auth/presentation/customer_details.dart';
import '../../features/account/presentation/profile_page.dart';
import '../../features/account/presentation/wallet_page.dart';
import '../../features/admin/presentation/admin_agents_page.dart';
import '../../features/admin/presentation/admin_delivery_companies_page.dart';
import '../../features/delivery_company/delivery_company_page.dart';
import '../../features/shop/presentation/shop_page.dart';
import '../../features/transport_agents/presentation/my_transport_page.dart';
import '../../features/transport_agents/presentation/transport_agent_page.dart';
import '../../features/market_agents/presentation/admin_market_page.dart';
import '../../features/market_agents/presentation/market_agent_page.dart';
import '../../features/market_agents/presentation/market_list_page.dart';
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/auth/auth_recovery_state.dart';
import '../../core/navigation/app_navigation.dart';
import '../../core/navigation/root_back_scope.dart';
import '../../core/providers/repository_providers.dart';
import '../../features/auth/presentation/access_status_page.dart';
import '../../features/account/presentation/account_page.dart';
import '../../features/seller/presentation/agent_page.dart';
import '../../features/seller/presentation/seller_staff_page.dart';
import '../../features/admin/presentation/admin_work_sessions_page.dart';
import '../../features/account/presentation/settings_page.dart';
import '../../features/catalog/presentation/product_page.dart';
import '../../features/catalog/presentation/product_qr_poster_page.dart';
import '../../features/catalog/presentation/product_scan_page.dart';
import 'route_access.dart';
import 'route_access_cache.dart';

import '../../features/auth/presentation/sign_in_page.dart';
import '../../features/auth/presentation/forgot_password_page.dart';
import '../../features/auth/presentation/auth_recovery_page.dart';
import '../../features/cart/presentation/cart_page.dart';
import '../../features/catalog/presentation/home_page.dart';
import '../../features/checkout/presentation/checkout_page.dart';
import '../../features/checkout/presentation/orders_page.dart';
import '../../features/checkout/presentation/order_details_page.dart';
import '../../features/common/presentation/module_placeholder_page.dart';
import '../../features/common/presentation/not_found_page.dart';
import '../../features/courier/presentation/courier_page.dart';
import '../../features/courier/presentation/delivery_scan_page.dart';
import '../../features/delivery/presentation/delivery_tracking_page.dart';
import '../../features/expiry/presentation/expiry_page.dart';
import '../../features/follows/presentation/follows_page.dart';
import '../../features/group_buy/presentation/group_buy_page.dart';
import '../../features/mechanics/presentation/mechanics_page.dart';
import '../../features/messaging/presentation/messages_page.dart';
import '../../features/notifications/presentation/notification_preferences_page.dart';
import '../../features/notifications/presentation/notifications_page.dart';
import '../../features/restaurants/presentation/restaurants_page.dart';
import '../../features/seller/presentation/seller_dashboard_page.dart';
import '../../features/seller/presentation/seller_orders_page.dart';
import '../../features/seller/presentation/seller_products_page.dart';
import '../../features/seller/presentation/seller_tools_page.dart';
import '../../features/admin/presentation/admin_category_images_page.dart';
import '../../features/restaurants/presentation/seller_restaurant_page.dart';
import '../../features/catalog/presentation/discovery_pages.dart';
import '../../features/admin/presentation/admin_orders_categories_pages.dart';
import '../../features/marketing/presentation/admin_marketing_pages.dart';
import '../../features/seller/presentation/seller_vacation_page.dart';
import '../../features/tax/presentation/tax_pages.dart';
import '../../features/ai/presentation/ai_pages.dart';
import '../../features/ai/presentation/shop_agents_page.dart';
import '../../features/growth/presentation/growth_pages.dart';
import '../../features/marketing/presentation/seller_marketing_pages.dart';
import '../../features/modules/presentation/service_module_sliver.dart'
    show ModulesPage;
import '../../features/services/presentation/services_page.dart';
import '../../features/transport/presentation/transport_page.dart';
import '../../features/promotions/presentation/promotions_page.dart';
import '../../features/promotions/presentation/festive_page.dart';
import '../../features/seller/presentation/seller_finance_page.dart';
import '../../features/seller/presentation/seller_shop_page.dart';
import '../../features/seller/presentation/seller_coupons_page.dart';
import '../../features/seller/presentation/seller_promotions_page.dart';
import '../../features/seller/presentation/seller_clients_page.dart';
import '../../features/seller/presentation/seller_reviews_page.dart';
import '../../features/seller/presentation/seller_stats_page.dart';
import '../../features/seller/presentation/seller_settings_page.dart';
import '../../features/seller/presentation/seller_moderation_page.dart';
import '../../features/verticals/data/vertical_repository.dart';
import '../../features/verticals/presentation/vertical_discovery_page.dart';
import '../../features/admin/presentation/admin_dashboard_page.dart';
import '../../features/admin/presentation/admin_assistant_page.dart';
import '../../features/admin/presentation/admin_return_policies_page.dart';
import '../../features/admin/presentation/admin_catalog_moderation_page.dart';
import '../../features/admin/presentation/admin_platform_health_page.dart';
import '../../features/admin/presentation/admin_app_status_page.dart';
import '../../features/admin/presentation/admin_review_moderation_page.dart';
import '../../features/admin/presentation/admin_accounts_page.dart';
import '../../features/admin/presentation/admin_refunds_page.dart';
import '../../features/admin/presentation/admin_coupons_page.dart';
import '../../features/admin/presentation/admin_stats_page.dart';
import '../../features/admin/presentation/admin_disputes_page.dart';
import '../../features/admin/presentation/owner_space_page.dart';
import '../../features/admin/presentation/owner_terms_page.dart';
import '../../features/admin/presentation/owner_delivery_page.dart';
import '../../features/relay/presentation/relay_pages.dart';
import '../../features/support/presentation/support_pages.dart';
import '../../features/coupons/presentation/my_coupons_page.dart';
import '../../features/shop_chat/presentation/shop_chat_pages.dart';
import '../../features/legal/legal_texts.dart';
import '../../features/legal/presentation/legal_pages.dart';
import '../../features/legal/presentation/photo_credits_page.dart';
import '../../features/disputes/presentation/dispute_pages.dart';
import '../../features/counter/presentation/counter_page.dart';
import '../../features/counter/presentation/staff_report_page.dart';
import '../../features/referral/presentation/referral_page.dart';
import '../../features/loyalty/presentation/rewards_hub_page.dart';
import '../../features/seller/presentation/seller_plan_page.dart';
import '../../features/samples/presentation/sample_pages.dart';
import '../../features/resellers/presentation/reseller_pages.dart';
import '../../features/marketing/presentation/seller_marketing_hub_page.dart';
import '../../features/admin/presentation/admin_finance_page.dart';
import '../../features/admin/presentation/admin_payouts_page.dart';
import '../../features/admin/presentation/admin_partners_page.dart';
import '../../features/admin/presentation/admin_security_page.dart';
import '../../features/account/presentation/partner_page.dart';
import '../../features/admin/presentation/admin_dispatch_page.dart';
import '../../features/account/presentation/kyc_page.dart';

class _AuthRefreshListenable extends ChangeNotifier {
  _AuthRefreshListenable(SupabaseClient? client) {
    _subscription = client?.auth.onAuthStateChange.listen((data) {
      // Autre compte ou déconnexion : les droits gardés ne valent plus.
      if (data.event == AuthChangeEvent.signedIn ||
          data.event == AuthChangeEvent.signedOut) {
        _accessCache.clear();
      }
      notifyListeners();
    });
  }

  StreamSubscription<dynamic>? _subscription;

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }
}

String _loginLocation(GoRouterState state) {
  return Uri(
    path: '/auth',
    queryParameters: {'from': state.uri.toString()},
  ).toString();
}

/// Liens profonds `marketplaceburkina://orders/<id>`, `://product/<id>?groupe=…`
/// Selon la plateforme, l'hôte (orders, product…) peut arriver séparé du chemin :
/// on reconstruit l'adresse interne `/orders/<id>`, `/product/<id>`…
String? normalizeDeepLink(Uri uri) {
  if (uri.scheme != 'marketplaceburkina' || uri.host.isEmpty) return null;
  // Récupération de mot de passe : gérée par Supabase (jeton), ne pas toucher.
  if (uri.host == 'auth') {
    // Confirmation d'inscription : Supabase lit le jeton du lien, on affiche l'accueil.
    if (uri.path.startsWith('/callback')) return '/';
    return null;
  }
  const allowedHosts = {'orders', 'notifications', 'product', 'group-buy'};
  if (!allowedHosts.contains(uri.host)) return '/';
  final rest = uri.path == '/' ? '' : uri.path;
  final query = uri.hasQuery ? '?${uri.query}' : '';
  return sanitizeInternalLocation('/${uri.host}$rest$query') ?? '/';
}

/// Prénom, nom ou adresse manquants (jamais bloquant : délai et erreurs
/// laissent passer).
Future<bool> _profileIncomplete(SupabaseClient client, String userId) =>
    boundedProfileCheck(() => fetchProfileIncomplete(client, userId));

Future<String?> _guardRoute(
  SupabaseClient? client,
  GoRouterState state,
) async {
  final deepLink = normalizeDeepLink(state.uri);
  if (deepLink != null) return deepLink;

  final path = state.matchedLocation;

  if (path == '/access-status') return null;

  final user = client?.auth.currentUser;
  final requiresAuth = routeRequiresAuthentication(path);

  if (user == null) {
    return requiresAuth ? _loginLocation(state) : null;
  }

  if (client == null) {
    return requiresAuth ? '/access-status?reason=verification_unavailable' : null;
  }

  // Public catalogue pages remain browseable without extra profile requests.
  // Session and role checks apply to protected routes and the login page.
  if (!requiresAuth && path != '/auth') return null;

  final facts = await _accessFacts(client, user.id, path);
  if (facts == null) {
    // Fail closed: never open a protected route when role checks cannot run.
    return '/access-status?reason=verification_unavailable';
  }
  final denied = accessRedirectFor(path, facts);
  if (denied != null) return denied;
  if (path == '/auth') {
    final from =
        sanitizeInternalLocation(state.uri.queryParameters['from']) ?? '/';
    // Juste connecté sans nom ni adresse : « Complétez votre profil ».
    if (await _profileIncomplete(client, user.id)) {
      return Uri(path: '/profil/completer', queryParameters: {'from': from})
          .toString();
    }
    return from;
  }
  return null;
}

/// Droits du compte, gardés 2 minutes : plus de requête à chaque écran ni à
/// chaque rafraîchissement de session.
final _accessCache = RouteAccessCache();

/// Délai au-delà duquel on se rabat sur la dernière réponse connue.
const _accessCheckTimeout = Duration(seconds: 8);

Future<RouteAccessFacts?> _accessFacts(
  SupabaseClient client,
  String userId,
  String path,
) async {
  final fresh = _accessCache.fresh(userId);
  // Accès permis il y a peu : inutile de redemander. Un refus est toujours
  // revérifié (rôle validé entre-temps).
  if (fresh != null &&
      fresh.covers(path) &&
      accessRedirectFor(path, fresh) == null) {
    return fresh;
  }
  try {
    final loaded = await _loadAccessFacts(client, userId, path)
        .timeout(_accessCheckTimeout);
    final merged = loaded.mergedWith(fresh);
    _accessCache.store(userId, merged);
    return merged;
  } catch (_) {
    // Réseau faible ou serveur muet : la dernière réponse connue, sinon rien.
    final known = _accessCache.fallback(userId);
    return known != null && known.covers(path) ? known : null;
  }
}

Future<RouteAccessFacts> _loadAccessFacts(
  SupabaseClient client,
  String userId,
  String path,
) async {
  final need = routeAccessNeeds(path);

  Future<bool> profileActive() async {
    final row = await client
        .from('profiles')
        .select('status')
        .eq('id', userId)
        .maybeSingle();
    return row != null && row['status'] == 'ACTIVE';
  }

  Future<bool> isAdmin() async {
    final row = await client
        .from('admin_users')
        .select('user_id')
        .eq('user_id', userId)
        .eq('active', true)
        .maybeSingle();
    return row != null;
  }

  Future<Set<String>> roles() async {
    final rows = await client
        .from('user_roles')
        .select('role')
        .eq('user_id', userId);
    return {for (final row in rows) row['role'].toString()};
  }

  Future<bool> hasSellerProfile() async {
    final row = await client
        .from('sellers')
        .select('id')
        .eq('user_id', userId)
        .maybeSingle();
    return row != null;
  }

  // Requêtes lancées ensemble ; Future.wait prend en charge toutes les erreurs.
  final activeF = profileActive();
  final adminF = need.admin ? isAdmin() : null;
  final rolesF = need.roles ? roles() : null;
  final sellerF = need.seller ? hasSellerProfile() : null;
  await Future.wait<Object>([
    activeF,
    ?adminF,
    ?rolesF,
    ?sellerF,
  ]);
  return RouteAccessFacts(
    profileActive: await activeF,
    isAdmin: adminF == null ? null : await adminF,
    roles: rolesF == null ? null : await rolesF,
    hasSellerProfile: sellerF == null ? null : await sellerF,
  );
}

final appRouterProvider = Provider<GoRouter>((ref) {
  final client = ref.watch(supabaseProvider);
  final authRefresh = _AuthRefreshListenable(client);
  final recoveryRedirect = AuthRecoveryRedirect();

  final router = GoRouter(
    // Le lien « mot de passe oublié » relance aussi les redirections.
    refreshListenable: Listenable.merge([authRefresh, AuthRecoveryState.pending]),
    redirect: (context, state) {
      final recovery = recoveryRedirect.redirect(
        pending: AuthRecoveryState.pending.value,
        path: state.uri.path,
      );
      if (recovery != null) return recovery;
      return _guardRoute(client, state);
    },
    navigatorKey: appNavigatorKey,
    initialLocation: '/',
    // Adresse inconnue : page en français avec retour à l'accueil.
    errorBuilder: (_, _) => const RootBackScope(
      location: '/introuvable',
      child: NotFoundPage(),
    ),
    // Bouton retour du téléphone : retour à l'accueil au lieu de fermer l'App.
    routes: withRootBackHandling([
      GoRoute(
        path: '/',
        builder: (_, state) =>
            HomePage(initialSearch: state.uri.queryParameters['q'] ?? ''),
      ),
      GoRoute(path: '/auth', builder: (_, _) => const SignInPage()),
      GoRoute(
        path: '/auth/forgot-password',
        builder: (_, _) => const ForgotPasswordPage(),
      ),
      GoRoute(
        path: '/auth/recovery',
        builder: (_, _) => const AuthRecoveryPage(),
      ),
      // Some platform deep-link handlers expose only the URI path (/recovery)
      // and omit the custom-scheme host (auth). Keep this equivalent route.
      GoRoute(
        path: '/recovery',
        builder: (_, _) => const AuthRecoveryPage(),
      ),
      GoRoute(
        path: '/access-status',
        builder: (_, state) => AccessStatusPage(
          reason: state.uri.queryParameters['reason'],
        ),
      ),
      GoRoute(path: '/cart', builder: (_, _) => const CartPage()),
      GoRoute(
        path: '/checkout/:cartId',
        builder: (_, state) {
          final cartId = state.pathParameters['cartId'];

          if (cartId == null || cartId.isEmpty) {
            return const ModulePlaceholderPage(
              title: 'Panier invalide',
              icon: Icons.shopping_cart_outlined,
            );
          }

          return CheckoutPage(cartId: cartId);
        },
      ),
      GoRoute(
        path: '/checkout-groupe/:productId',
        builder: (_, state) => CheckoutPage.groupBuy(
          productId: state.pathParameters['productId'] ?? '',
          groupBuyId: state.uri.queryParameters['groupe'],
        ),
      ),
      GoRoute(
        path: '/orders',
        builder: (_, state) => OrdersPage(
          bucket: OrderBucket.byName(state.uri.queryParameters['etape']),
        ),
      ),
      GoRoute(path: '/moi', builder: (_, _) => const AccountPage()),
      GoRoute(path: '/agent', builder: (_, _) => const AgentPage()),
      GoRoute(path: '/caisse', builder: (_, _) => const CounterPage()),
      GoRoute(path: '/villes', builder: (_, _) => const VillesPage()),
      GoRoute(path: '/portefeuille', builder: (_, _) => const WalletPage()),
      GoRoute(path: '/mes-adresses', builder: (_, _) => const AddressesPage()),
      GoRoute(path: '/profil', builder: (_, _) => const ProfilePage()),
      GoRoute(path: '/profil/connexion', builder: (_, _) => const LoginChangePage()),
      GoRoute(
        path: '/profil/completer',
        builder: (_, state) =>
            ProfileCompletePage(returnTo: state.uri.queryParameters['from']),
      ),
      GoRoute(
        path: '/boutique/:id',
        builder: (_, state) => ShopPage(shopId: state.pathParameters['id']!),
      ),
      GoRoute(path: '/discussions', builder: (_, _) => const ShopConversationsPage()),
      GoRoute(
        path: '/legal/cgu',
        builder: (_, _) => LegalTextPage(title: 'Conditions générales', text: kTermsText),
      ),
      GoRoute(
        path: '/legal/confidentialite',
        builder: (_, _) => LegalTextPage(title: 'Confidentialité', text: kPrivacyText),
      ),
      GoRoute(
        path: '/legal/reglement',
        builder: (_, _) => LegalTextPage(title: 'Règlement de la marketplace', text: kRulesText),
      ),
      GoRoute(path: '/legal/credits-photos', builder: (_, _) => const PhotoCreditsPage()),
      GoRoute(path: '/confidentialite', builder: (_, _) => const PrivacySettingsPage()),
      GoRoute(path: '/admin/suppressions', builder: (_, _) => const AdminAccountDeletionsPage()),
      GoRoute(path: '/litiges', builder: (_, _) => const SellerDisputesPage()),
      GoRoute(
        path: '/litiges/:id',
        builder: (_, state) => DisputeThreadPage(disputeId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/discussions/:id',
        builder: (_, state) => ShopChatPage(
          conversationId: state.pathParameters['id']!,
          productId: state.uri.queryParameters['produit'],
        ),
      ),
      GoRoute(path: '/caisse/rapport', builder: (_, _) => const StaffReportPage()),
      GoRoute(
        path: '/seller/agents',
        builder: (_, _) => const SellerStaffPage(),
      ),
      GoRoute(
        path: '/admin/securite',
        builder: (_, _) => const AdminSecurityPage(),
      ),
      GoRoute(
        path: '/admin/partenaires',
        builder: (_, _) => const AdminPartnersPage(),
      ),
      GoRoute(
        path: '/admin/marche',
        builder: (_, _) => const AdminMarketPage(),
      ),
      GoRoute(
        path: '/partenaire',
        builder: (_, _) => const PartnerPage(),
      ),
      GoRoute(
        path: '/identite',
        builder: (_, _) => const KycPage(),
      ),
      GoRoute(
        path: '/admin/finance',
        builder: (_, _) => const AdminFinancePage(),
      ),
      GoRoute(
        path: '/admin/retraits-vendeurs',
        builder: (_, _) => const AdminPayoutsPage(),
      ),
      GoRoute(
        path: '/admin/coupons',
        builder: (_, _) => const AdminCouponsPage(),
      ),
      GoRoute(
        path: '/admin/statistiques',
        builder: (_, _) => const AdminStatsPage(),
      ),
      GoRoute(
        path: '/admin/photos-categories',
        builder: (_, _) => const AdminCategoryImagesPage(),
      ),
      GoRoute(
        path: '/admin/litiges',
        builder: (_, _) => const AdminDisputesPage(),
      ),
      GoRoute(
        path: '/admin/litiges/:id',
        builder: (_, state) => AdminDisputeDetailPage(disputeId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/admin/livraisons',
        builder: (_, _) => const AdminDispatchPage(),
      ),
      GoRoute(
        path: '/admin/agents',
        builder: (_, _) => const AdminAgentsPage(),
      ),
      GoRoute(
        path: '/admin/entreprises-livraison',
        builder: (_, _) => const AdminDeliveryCompaniesPage(),
      ),
      GoRoute(
        path: '/admin/livraisons-impossibles',
        builder: (_, _) => const AdminDeliveryIncidentsPage(),
      ),
      GoRoute(
        path: '/admin/connexions',
        builder: (_, _) => const AdminWorkSessionsPage(),
      ),
      GoRoute(path: '/parametres', builder: (_, _) => const SettingsPage()),
      GoRoute(
        // Le client scanne le code QR d'un article (affiché par le vendeur).
        path: '/scanner',
        builder: (_, _) => const ProductScanPage(),
      ),
      GoRoute(
        // Affiche à imprimer : code QR, nom et prix de l'article.
        path: '/affiche/:productId',
        builder: (_, state) => ProductQrPosterPage(
          productId: state.pathParameters['productId'] ?? '',
        ),
      ),
      GoRoute(
        path: '/product/:productId',
        builder: (_, state) => ProductPage(
          productId: state.pathParameters['productId'] ?? '',
          groupId: state.uri.queryParameters['groupe'],
        ),
      ),
      GoRoute(
        // « Commande passée ! » : récapitulatif juste après la commande.
        path: '/orders/:orderId/merci',
        builder: (_, state) => OrderPlacedPage(orderId: state.pathParameters['orderId'] ?? ''),
      ),
      GoRoute(
        // Paiement mobile d'une commande (Orange Money, Moov Money, Wave).
        path: '/orders/:orderId/payer',
        builder: (_, state) => MobileMoneyPaymentPage(
          orderId: state.pathParameters['orderId'] ?? '',
          initialOperator: MobileMoneyOperator.fromCode(state.uri.queryParameters['op']),
          initialPhone: state.uri.queryParameters['tel'],
        ),
      ),
      GoRoute(
        path: '/orders/:orderId',
        builder: (_, state) {
          final orderId = state.pathParameters['orderId'];
          if (orderId == null || orderId.isEmpty) {
            return const ModulePlaceholderPage(
              title: 'Commande invalide',
              icon: Icons.receipt_long_outlined,
            );
          }
          return OrderDetailsPage(orderId: orderId);
        },
      ),
      GoRoute(
        path: '/delivery/:orderId',
        builder: (_, state) {
          final orderId = state.pathParameters['orderId'];

          if (orderId == null || orderId.isEmpty) {
            return const ModulePlaceholderPage(
              title: 'Commande invalide',
              icon: Icons.local_shipping_outlined,
            );
          }

          return DeliveryTrackingPage(orderId: orderId);
        },
      ),
      GoRoute(path: '/courier', builder: (_, _) => const CourierPage()),
      GoRoute(
        path: '/courier/livraison/:packageId',
        builder: (_, state) => DeliveryScanPage(
          packageId: state.pathParameters['packageId'] ?? '',
        ),
      ),
      GoRoute(
        path: '/entreprise-livraison',
        builder: (_, _) => const DeliveryCompanyPage(),
      ),
      GoRoute(
        path: '/restaurants',
        builder: (_, _) => const RestaurantsPage(),
      ),
      GoRoute(
        path: '/transport',
        builder: (_, _) => const TransportPage(),
      ),
      GoRoute(
        path: '/mechanics',
        builder: (_, _) => const MechanicsPage(),
      ),
      GoRoute(
        path: '/agent-transport',
        builder: (_, _) => const TransportAgentPage(),
      ),
      GoRoute(
        path: '/mes-transports',
        builder: (_, _) => const MyTransportPage(),
      ),
      GoRoute(
        path: '/marche',
        builder: (_, _) => const MarketListPage(),
      ),
      GoRoute(
        path: '/agent-marche',
        builder: (_, _) => const MarketAgentPage(),
      ),
      GoRoute(
        path: '/expiry',
        builder: (_, _) => const ExpiryPage(),
      ),
      GoRoute(
        path: '/follows',
        builder: (_, _) => const FollowsPage(),
      ),
      GoRoute(
        path: '/mes-suivis',
        builder: (_, state) => MyFollowsPage(
          initialTab:
              state.uri.queryParameters['onglet'] == 'boutiques' ? 1 : 0,
        ),
      ),
      GoRoute(
        path: '/group-buy',
        builder: (_, state) => GroupBuyPage(
          initialTab: state.uri.queryParameters['onglet'] == 'mes' ? 1 : 0,
        ),
      ),
      GoRoute(
        path: '/services',
        builder: (_, _) => const ServicesPage(),
      ),
      GoRoute(
        path: '/modules',
        builder: (_, _) => const ModulesPage(),
      ),
      GoRoute(
        path: '/recherche',
        // Un lien « /recherche?q=riz » ouvert directement montre les résultats
        // (sans redirection, pour garder le bouton retour vers l'accueil).
        builder: (_, state) {
          final q = (state.uri.queryParameters['q'] ?? '').trim();
          if (state.extra is! String && q.isNotEmpty) {
            return HomePage(initialSearch: q);
          }
          return SearchPage(
            initial: state.extra is String ? state.extra as String : q,
          );
        },
      ),
      GoRoute(
        path: '/top-ventes',
        builder: (_, _) => const TopSalesPage(),
      ),
      GoRoute(
        path: '/vus-recemment',
        builder: (_, _) => const RecentlyViewedPage(),
      ),
      GoRoute(
        path: '/seller/restaurant',
        builder: (_, _) => const SellerRestaurantPage(),
      ),
      GoRoute(path: '/assistante', builder: (_, _) => const ShoppingAssistantPage()),
      GoRoute(path: '/seller/assistante-ia', builder: (_, _) => const SellerAiPage()),
      GoRoute(path: '/seller/agents-ia', builder: (_, _) => const ShopAgentsPage()),
      GoRoute(path: '/devis', builder: (_, _) => const MyRfqsPage()),
      GoRoute(path: '/seller/devis', builder: (_, _) => const SellerRfqsPage()),
      GoRoute(path: '/seller/ventes-flash', builder: (_, _) => const SellerFlashSalesPage()),
      GoRoute(path: '/admin/paiement-livraison', builder: (_, _) => const AdminCodPage()),
      GoRoute(path: '/seller/fiscal', builder: (_, _) => const SellerTaxInfoPage()),
      GoRoute(path: '/seller/rapport-mensuel', builder: (_, _) => const MonthlyReportPage(admin: false)),
      GoRoute(path: '/admin/rapport-mensuel', builder: (_, _) => const MonthlyReportPage(admin: true)),
      GoRoute(path: '/seller/vacances', builder: (_, _) => const SellerVacationPage()),
      GoRoute(path: '/admin/commandes', builder: (_, _) => const AdminOrdersPage()),
      GoRoute(path: '/admin/rayons', builder: (_, _) => const AdminCategoriesPage()),
      GoRoute(path: '/seller/publicite', builder: (_, _) => const SellerAdsPage()),
      GoRoute(path: '/seller/annonces', builder: (_, _) => const SellerCommunicationPage()),
      GoRoute(path: '/admin/bannieres', builder: (_, _) => const AdminBannersPage()),
      GoRoute(path: '/admin/annonces', builder: (_, _) => const AdminAnnouncementsPage()),
      GoRoute(path: '/admin/publicites', builder: (_, _) => const AdminAdsPage()),
      GoRoute(path: '/admin/communaute', builder: (_, _) => const AdminCommunityPage()),
      GoRoute(
        path: '/seller/questions',
        builder: (_, _) => const SellerQuestionsPage(),
      ),
      GoRoute(
        path: '/messages',
        builder: (_, _) => const MessagesPage(),
      ),
      GoRoute(
        path: '/notifications',
        builder: (_, state) =>
            NotificationsPage(category: state.uri.queryParameters['fil']),
      ),
      GoRoute(
        path: '/notifications/preferences',
        builder: (_, _) => const NotificationPreferencesPage(),
      ),
      GoRoute(
        path: '/admin',
        builder: (_, _) => const AdminDashboardPage(),
      ),
      GoRoute(
        path: '/admin/catalog-moderation',
        builder: (_, _) => const AdminCatalogModerationPage(),
      ),
      GoRoute(
        path: '/admin/return-policies',
        builder: (_, _) => const AdminReturnPoliciesPage(),
      ),
      GoRoute(
        path: '/admin/assistant',
        builder: (_, _) => const AdminAssistantPage(),
      ),
      GoRoute(path: '/relais', builder: (_, _) => const RelayOperatorPage()),
      GoRoute(path: '/admin/prix-livraison', builder: (_, _) => const OwnerDeliveryPage()),
      GoRoute(path: '/admin/termes-interdits', builder: (_, _) => const OwnerTermsPage()),
      GoRoute(path: '/aide', builder: (_, _) => const HelpPage()),
      GoRoute(
        path: '/aide/:id',
        builder: (_, state) => SupportThreadPage(ticketId: state.pathParameters['id']!),
      ),
      GoRoute(path: '/admin/support', builder: (_, _) => const AdminSupportPage()),
      GoRoute(path: '/admin/points-relais', builder: (_, _) => const OwnerRelaysPage()),
      GoRoute(
        path: '/admin/proprietaire',
        builder: (_, _) => const OwnerSpacePage(),
      ),
      GoRoute(
        path: '/admin/etat-app',
        builder: (_, _) => const AdminAppStatusPage(),
      ),
      GoRoute(
        path: '/admin/platform-health',
        builder: (_, _) => const AdminPlatformHealthPage(),
      ),
      GoRoute(
        path: '/admin/reviews',
        builder: (_, _) => const AdminReviewModerationPage(),
      ),
      GoRoute(
        path: '/admin/accounts',
        builder: (_, _) => const AdminAccountsPage(),
      ),
      GoRoute(
        path: '/admin/refunds',
        builder: (_, _) => const AdminRefundsPage(),
      ),
      GoRoute(
        path: '/seller',
        builder: (_, _) => const SellerToolsPage(),
      ),
      GoRoute(
        path: '/seller/moderation',
        builder: (_, _) => const SellerModerationPage(),
      ),
      GoRoute(
        path: '/seller/dashboard',
        builder: (_, _) => const SellerDashboardPage(),
      ),
      GoRoute(
        path: '/seller/products',
        builder: (_, _) => const SellerProductsPage(),
      ),
      GoRoute(
        path: '/seller/orders',
        builder: (_, _) => const SellerOrdersPage(),
      ),
      GoRoute(path: '/promotions', builder: (_, _) => const PromotionsPage()),
      GoRoute(path: '/fetes', builder: (_, _) => const FestivePage()),
      GoRoute(path: '/mes-coupons', builder: (_, _) => const MyCouponsPage()),
      GoRoute(path: '/avantages', builder: (_, _) => const RewardsHubPage()),
      GoRoute(path: '/parrainage', builder: (_, _) => const ReferralPage()),
      GoRoute(path: '/seller/shop', builder: (_, _) => const SellerShopPage()),
      GoRoute(path: '/seller/marketing', builder: (_, _) => const SellerMarketingHubPage()),
      GoRoute(path: '/seller/echantillons', builder: (_, _) => const SellerSamplesPage()),
      GoRoute(path: '/seller/retours', builder: (_, _) => const ReturnsPage(admin: false)),
      GoRoute(path: '/admin/retours', builder: (_, _) => const ReturnsPage(admin: true)),
      GoRoute(path: '/mes-echantillons', builder: (_, _) => const MySamplesPage()),
      GoRoute(path: '/revendeur', builder: (_, _) => const ResellerPage()),
      GoRoute(path: '/seller/forfait', builder: (_, _) => const SellerPlanPage()),
      GoRoute(path: '/admin/forfaits', builder: (_, _) => const OwnerPlansPage()),
      GoRoute(path: '/seller/coupons', builder: (_, _) => const SellerCouponsPage()),
      GoRoute(path: '/seller/promotions', builder: (_, _) => const SellerPromotionsPage()),
      GoRoute(path: '/seller/clients', builder: (_, _) => const SellerClientsPage()),
      GoRoute(path: '/seller/reviews', builder: (_, _) => const SellerReviewsPage()),
      GoRoute(path: '/seller/stats', builder: (_, _) => const SellerStatsPage()),
      GoRoute(path: '/seller/finance', builder: (_, _) => const SellerFinancePage()),
      for (final item in const <({String path, VerticalModule module})>[
        (path: '/rides', module: VerticalModule.rides),
        (path: '/rentals', module: VerticalModule.rentals),
        (path: '/real-estate', module: VerticalModule.realEstate),
        (path: '/accommodations', module: VerticalModule.accommodations),
        (path: '/events', module: VerticalModule.events),
        (path: '/jobs', module: VerticalModule.jobs),
        (path: '/professionals', module: VerticalModule.professionals),
        (path: '/agriculture', module: VerticalModule.agriculture),
        (path: '/freight', module: VerticalModule.freight),
        (path: '/health', module: VerticalModule.health),
        (path: '/beauty', module: VerticalModule.beauty),
        (path: '/home-services', module: VerticalModule.homeServices),
        (path: '/digital', module: VerticalModule.digital),
        (path: '/training', module: VerticalModule.training),
        (path: '/creative', module: VerticalModule.creative),
        (path: '/parcels', module: VerticalModule.parcels),
      ])
        GoRoute(
          path: item.path,
          builder: (_, _) => VerticalDiscoveryPage(module: item.module),
        ),
      GoRoute(path: '/seller/stock', builder: (_, _) => const SellerProductsPage()),
      GoRoute(path: '/seller/payouts', builder: (_, _) => const SellerFinancePage()),
      GoRoute(path: '/seller/commissions', builder: (_, _) => const SellerFinancePage()),
      GoRoute(path: '/seller/settings', builder: (_, _) => const SellerSettingsPage()),
    ]),
  );

  ref.onDispose(() {
    router.dispose();
    authRefresh.dispose();
  });

  return router;
});

