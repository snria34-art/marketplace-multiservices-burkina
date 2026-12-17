import '../../features/admin/presentation/admin_delivery_incidents_page.dart';
import '../../features/geo/villes_page.dart';
import '../../features/account/presentation/addresses_page.dart';
import '../../features/account/presentation/profile_page.dart';
import '../../features/account/presentation/wallet_page.dart';
import '../../features/admin/presentation/admin_agents_page.dart';
import '../../features/admin/presentation/admin_delivery_companies_page.dart';
import '../../features/delivery_company/delivery_company_page.dart';
import '../../features/shop/presentation/shop_page.dart';
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/navigation/app_navigation.dart';
import '../../core/providers/repository_providers.dart';
import '../../features/auth/presentation/access_status_page.dart';
import '../../features/account/presentation/account_page.dart';
import '../../features/seller/presentation/agent_page.dart';
import '../../features/seller/presentation/seller_staff_page.dart';
import '../../features/admin/presentation/admin_work_sessions_page.dart';
import '../../features/account/presentation/settings_page.dart';
import '../../features/catalog/presentation/product_page.dart';
import 'route_access.dart';
import '../security/platform_owner.dart';

import '../../features/auth/presentation/sign_in_page.dart';
import '../../features/auth/presentation/forgot_password_page.dart';
import '../../features/auth/presentation/phone_sign_in_page.dart';
import '../../features/auth/presentation/auth_recovery_page.dart';
import '../../features/cart/presentation/cart_page.dart';
import '../../features/catalog/presentation/home_page.dart';
import '../../features/catalog/presentation/product_details_page.dart';
import '../../features/checkout/presentation/checkout_page.dart';
import '../../features/checkout/presentation/orders_page.dart';
import '../../features/checkout/presentation/order_details_page.dart';
import '../../features/common/presentation/module_placeholder_page.dart';
import '../../features/courier/presentation/courier_page.dart';
import '../../features/delivery/presentation/delivery_tracking_page.dart';
import '../../features/expiry/presentation/expiry_page.dart';
import '../../features/follows/presentation/follows_page.dart';
import '../../features/group_buy/presentation/group_buy_page.dart';
import '../../features/mechanics/presentation/mechanics_page.dart';
import '../../features/messaging/presentation/messages_page.dart';
import '../../features/notifications/presentation/notification_preferences_page.dart';
import '../../features/notifications/presentation/notifications_page.dart';
import '../../features/restaurants/presentation/restaurants_page.dart';
import '../../features/restaurants/presentation/seller_restaurant_page.dart';
import '../../features/seller/presentation/seller_dashboard_page.dart';
import '../../features/seller/presentation/seller_orders_page.dart';
import '../../features/seller/presentation/seller_products_page.dart';
import '../../features/seller/presentation/seller_tools_page.dart';
import '../../features/admin/presentation/admin_category_images_page.dart';
import '../../features/restaurants/presentation/my_meal_subscriptions_page.dart';
import '../../features/restaurants/presentation/seller_meal_plans_page.dart';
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
import '../../features/admin/presentation/admin_platform_settings_page.dart';
import '../../features/admin/presentation/admin_provider_applications_page.dart';
import '../../features/admin/presentation/admin_provider_listings_page.dart';
import '../../features/providers/presentation/provider_application_page.dart';
import '../../features/providers/presentation/provider_listings_page.dart';
import '../../features/providers/presentation/provider_rides_page.dart';
import '../../features/providers/presentation/provider_space_page.dart';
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
import '../../features/admin/presentation/owner_sanctions_page.dart';
import '../../features/admin/presentation/owner_dispute_deadlines_page.dart';
import '../../features/admin/presentation/admin_product_questions_page.dart';
import '../../features/admin/presentation/admin_seller_access_page.dart';
import '../../features/admin/presentation/owner_terms_page.dart';
import '../../features/admin/presentation/owner_delivery_page.dart';
import '../../features/relay/presentation/relay_pages.dart';
import '../../features/support/presentation/support_pages.dart';
import '../../features/coupons/presentation/my_coupons_page.dart';
import '../../features/shop_chat/presentation/shop_chat_pages.dart';
import '../../features/legal/legal_texts.dart';
import '../../features/legal/presentation/legal_pages.dart';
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
import '../../features/admin/presentation/admin_partners_page.dart';
import '../../features/admin/presentation/admin_security_page.dart';
import '../../features/account/presentation/partner_page.dart';
import '../../features/admin/presentation/admin_dispatch_page.dart';
import '../../features/account/presentation/kyc_page.dart';

class _AuthRefreshListenable extends ChangeNotifier {
  _AuthRefreshListenable(SupabaseClient? client) {
    _subscription = client?.auth.onAuthStateChange.listen((_) {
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

  try {
    final profile = await client
        .from('profiles')
        .select('status')
        .eq('id', user.id)
        .maybeSingle();

    if (profile == null || profile['status'] != 'ACTIVE') {
      return '/access-status?reason=account_inactive';
    }

    if (path == '/auth') {
      return sanitizeInternalLocation(state.uri.queryParameters['from']) ?? '/';
    }

    if (isAdminRoute(path)) {
      final admin = await client
          .from('admin_users')
          .select('user_id')
          .eq('user_id', user.id)
          .eq('active', true)
          .maybeSingle();

      if (admin == null) {
        if (!isModerationRoute(path)) {
          return '/access-status?reason=admin_required';
        }

        final rows = await client
            .from('user_roles')
            .select('role')
            .eq('user_id', user.id);
        final hasModeratorRole = 
            rows.any((row) => row['role'] == 'MODERATOR');

        if (!hasModeratorRole) {
          return '/access-status?reason=moderator_required';
        }
      }
    }

    if (isOwnerOnlyRoute(path)) {
      final isOwner = await isPlatformOwner(client);
      if (!isOwner) return '/access-status?reason=owner_required';
    }

    if (isSellerRoute(path)) {
      final rows = await client
          .from('user_roles')
          .select('role')
          .eq('user_id', user.id);
      final hasSellerRole = 
          rows.any((row) => row['role'] == 'SELLER');
      final sellerProfile = await client
          .from('sellers')
          .select('id')
          .eq('user_id', user.id)
          .maybeSingle();

      // Un vendeur en attente de validation peut déjà préparer sa boutique ;
      // le reste de l'espace vendeur s'ouvre après validation (rôle SELLER).
      final pendingShopSetup = path == '/seller/shop' && sellerProfile != null;
      if (!pendingShopSetup && (!hasSellerRole || sellerProfile == null)) {
        return '/access-status?reason=seller_required';
      }
    }

    if (isCourierRoute(path)) {
      final rows = await client
          .from('user_roles')
          .select('role')
          .eq('user_id', user.id);
      final hasCourierRole = 
          rows.any((row) => row['role'] == 'COURIER');

      if (!hasCourierRole) return '/access-status?reason=courier_required';
    }

    return null;
  } catch (_) {
    // Fail closed: never open a protected route when role checks cannot run.
    return '/access-status?reason=verification_unavailable';
  }
}

final appRouterProvider = Provider<GoRouter>((ref) {
  final client = ref.watch(supabaseProvider);
  final authRefresh = _AuthRefreshListenable(client);

  final router = GoRouter(
    refreshListenable: authRefresh,
    observers: [SnackBarResetObserver()],
    redirect: (context, state) => _guardRoute(client, state),
    navigatorKey: appNavigatorKey,
    initialLocation: '/',
    routes: [
      GoRoute(path: '/', builder: (_, _) => const HomePage()),
      GoRoute(path: '/auth', builder: (_, _) => const SignInPage()),
      GoRoute(
        path: '/auth/phone',
        builder: (_, _) => const PhoneSignInPage(),
      ),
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
        path: '/products/:productId',
        builder: (_, state) {
          final productId = state.pathParameters['productId'];
          if (productId == null || productId.isEmpty) {
            return const ModulePlaceholderPage(
              title: 'Produit introuvable',
              icon: Icons.inventory_2_outlined,
            );
          }
          return ProductDetailsPage(productId: productId);
        },
      ),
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

          return CheckoutPage(
            cartId: cartId,
            groupBuyId: state.uri.queryParameters['groupBuyId'],
          );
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
      GoRoute(
        path: '/boutique/:id',
        builder: (_, state) => ShopPage(shopId: state.pathParameters['id']!),
      ),
      GoRoute(path: '/discussions', builder: (_, _) => const ShopConversationsPage()),
      GoRoute(
        path: '/legal/cgu',
        builder: (_, _) => const LegalTextPage(title: 'Conditions générales', text: kTermsText),
      ),
      GoRoute(
        path: '/legal/confidentialite',
        builder: (_, _) => const LegalTextPage(title: 'Confidentialité', text: kPrivacyText),
      ),
      GoRoute(path: '/confidentialite', builder: (_, _) => const PrivacySettingsPage()),
      GoRoute(path: '/admin/suppressions', builder: (_, _) => const AdminAccountDeletionsPage()),
      GoRoute(path: '/litiges', builder: (_, _) => const SellerDisputesPage()),
      GoRoute(
        path: '/litiges/:id',
        builder: (_, state) => DisputeThreadPage(disputeId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/discussions/:id',
        builder: (_, state) => ShopChatPage(conversationId: state.pathParameters['id']!),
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
        path: '/product/:productId',
        builder: (_, state) => ProductPage(
          productId: state.pathParameters['productId'] ?? '',
          groupId: state.uri.queryParameters['groupe'],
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
        path: '/expiry',
        builder: (_, _) => const ExpiryPage(),
      ),
      GoRoute(
        path: '/follows',
        builder: (_, _) => const FollowsPage(),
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
        builder: (_, state) => SearchPage(
          initial: state.extra is String
              ? state.extra as String
              : (state.uri.queryParameters['q'] ?? ''),
        ),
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
      GoRoute(
        path: '/seller/restaurant/forfaits',
        builder: (_, state) => SellerMealPlansPage(
          restaurantId: state.uri.queryParameters['restaurant'] ?? '',
        ),
      ),
      GoRoute(
        path: '/restaurants/abonnements',
        builder: (_, _) => const MyMealSubscriptionsPage(),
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
        path: '/provider',
        builder: (_, _) => const ProviderSpacePage(),
      ),
      GoRoute(
        path: '/provider/apply',
        builder: (_, _) => const ProviderApplicationPage(),
      ),
      GoRoute(
        path: '/provider/courses',
        builder: (_, _) => const ProviderRidesPage(),
      ),
      GoRoute(
        path: '/provider/annonces/:module',
        builder: (_, state) => ProviderListingsPage(
          moduleCode: state.pathParameters['module'] ?? '',
        ),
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
        path: '/admin/settings',
        builder: (_, _) => const AdminPlatformSettingsPage(),
      ),
      GoRoute(
        path: '/admin/providers',
        builder: (_, _) => const AdminProviderApplicationsPage(),
      ),
      GoRoute(
        path: '/admin/annonces-prestataires',
        builder: (_, _) => const AdminProviderListingsPage(),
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
        path: '/admin/sanctions',
        builder: (_, _) => const OwnerSanctionsPage(),
      ),
      GoRoute(
        path: '/admin/retards-litiges',
        builder: (_, _) => const OwnerDisputeDeadlinesPage(),
      ),
      GoRoute(
        path: '/admin/questions-produits',
        builder: (_, _) => const AdminProductQuestionsPage(),
      ),
      GoRoute(
        path: '/admin/acces-vendeurs',
        builder: (_, _) => const AdminSellerAccessPage(),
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
        path: '/seller/restaurant',
        builder: (_, _) => const SellerRestaurantPage(),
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
      GoRoute(path: '/mes-coupons', builder: (_, _) => const MyCouponsPage()),
      GoRoute(path: '/avantages', builder: (_, _) => const RewardsHubPage()),
      GoRoute(path: '/parrainage', builder: (_, _) => const ReferralPage()),
      GoRoute(path: '/seller/shop', builder: (_, _) => const SellerShopPage()),
      GoRoute(path: '/seller/marketing', builder: (_, _) => const SellerMarketingHubPage()),
      GoRoute(path: '/seller/echantillons', builder: (_, _) => const SellerSamplesPage()),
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
    ],
  );

  ref.onDispose(() {
    router.dispose();
    authRefresh.dispose();
  });

  return router;
});

