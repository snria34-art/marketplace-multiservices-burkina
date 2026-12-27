import 'route_access.dart';

/// Ce que l'App doit savoir d'un compte pour ouvrir une page protégée.
/// `null` = pas encore demandé au serveur (pas utile jusqu'ici).
class RouteAccessFacts {
  const RouteAccessFacts({
    required this.profileActive,
    this.isAdmin,
    this.roles,
    this.hasSellerProfile,
  });

  final bool profileActive;
  final bool? isAdmin;
  final Set<String>? roles;
  final bool? hasSellerProfile;

  /// Vrai si tout ce qu'il faut pour décider de [path] est connu.
  bool covers(String path) {
    final need = routeAccessNeeds(path);
    return (!need.admin || isAdmin != null) &&
        (!need.roles || roles != null) &&
        (!need.seller || hasSellerProfile != null);
  }

  /// Complète avec [older] ce qui n'a pas été redemandé.
  RouteAccessFacts mergedWith(RouteAccessFacts? older) => RouteAccessFacts(
        profileActive: profileActive,
        isAdmin: isAdmin ?? older?.isAdmin,
        roles: roles ?? older?.roles,
        hasSellerProfile: hasSellerProfile ?? older?.hasSellerProfile,
      );
}

/// Ce qu'il faut demander au serveur pour [path], en plus du statut du profil.
({bool admin, bool roles, bool seller}) routeAccessNeeds(String path) {
  final admin = isAdminRoute(path);
  final seller = isSellerRoute(path);
  return (
    admin: admin,
    roles: admin || seller || isCourierRoute(path),
    seller: seller,
  );
}

/// Page d'explication à ouvrir à la place de [path], ou null si l'accès est
/// permis. [facts] doit couvrir [path] (voir [RouteAccessFacts.covers]).
String? accessRedirectFor(String path, RouteAccessFacts facts) {
  if (!facts.profileActive) return '/access-status?reason=account_inactive';
  final roles = facts.roles ?? const <String>{};

  if (isAdminRoute(path) && facts.isAdmin != true) {
    if (!isModerationRoute(path)) return '/access-status?reason=admin_required';
    if (!roles.contains('MODERATOR')) {
      return '/access-status?reason=moderator_required';
    }
  }

  if (isSellerRoute(path)) {
    final hasShop = facts.hasSellerProfile == true;
    // Un vendeur en attente de validation peut déjà préparer sa boutique ;
    // le reste de l'espace vendeur s'ouvre après validation (rôle SELLER).
    final pendingShopSetup = path == '/seller/shop' && hasShop;
    if (!pendingShopSetup && (!roles.contains('SELLER') || !hasShop)) {
      return '/access-status?reason=seller_required';
    }
  }

  if (isCourierRoute(path) && !roles.contains('COURIER')) {
    return '/access-status?reason=courier_required';
  }
  return null;
}

/// Mémoire courte des droits du compte connecté : évite d'interroger le
/// serveur à chaque écran, et garde le livreur dans l'App quand le réseau
/// est faible. Vidée à chaque connexion ou déconnexion.
class RouteAccessCache {
  RouteAccessCache({
    this.freshFor = const Duration(minutes: 2),
    this.keepFor = const Duration(hours: 12),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// Durée pendant laquelle un accès permis est réutilisé sans demander.
  final Duration freshFor;

  /// Durée pendant laquelle la dernière réponse sert de secours si le
  /// serveur ne répond pas.
  final Duration keepFor;
  final DateTime Function() _now;

  String? _userId;
  RouteAccessFacts? _facts;
  DateTime? _storedAt;

  RouteAccessFacts? _within(String userId, Duration age) {
    final storedAt = _storedAt;
    if (_userId != userId || _facts == null || storedAt == null) return null;
    final elapsed = _now().difference(storedAt);
    if (elapsed.isNegative || elapsed > age) return null;
    return _facts;
  }

  /// Réponse récente (moins de [freshFor]) pour ce compte.
  RouteAccessFacts? fresh(String userId) => _within(userId, freshFor);

  /// Dernière réponse connue (moins de [keepFor]), en secours.
  RouteAccessFacts? fallback(String userId) => _within(userId, keepFor);

  void store(String userId, RouteAccessFacts facts) {
    _userId = userId;
    _facts = facts;
    _storedAt = _now();
  }

  void clear() {
    _userId = null;
    _facts = null;
    _storedAt = null;
  }
}
