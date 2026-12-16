bool _matchesRoute(String path, String base) {
  return path == base || path.startsWith('$base/');
}

bool isAdminRoute(String path) => _matchesRoute(path, '/admin');

bool isModerationRoute(String path) {
  return path == '/admin/catalog-moderation' ||
      path == '/admin/reviews';
}

/// Finance, remboursements et espace propriétaire : réservés au propriétaire.
bool isOwnerOnlyRoute(String path) {
  return _matchesRoute(path, '/admin/finance') ||
      _matchesRoute(path, '/admin/refunds') ||
      _matchesRoute(path, '/admin/proprietaire') ||
      _matchesRoute(path, '/admin/sanctions') ||
      _matchesRoute(path, '/admin/retards-litiges') ||
      _matchesRoute(path, '/admin/prix-livraison') ||
      _matchesRoute(path, '/admin/termes-interdits') ||
      _matchesRoute(path, '/admin/points-relais') ||
      _matchesRoute(path, '/admin/forfaits');
}

bool isSellerRoute(String path) => _matchesRoute(path, '/seller');

bool isCourierRoute(String path) => path == '/courier';

bool routeRequiresAuthentication(String path) {
  return _matchesRoute(path, '/cart') ||
      _matchesRoute(path, '/agent') ||
      _matchesRoute(path, '/caisse') ||
      _matchesRoute(path, '/discussions') ||
      _matchesRoute(path, '/litiges') ||
      _matchesRoute(path, '/confidentialite') ||
      _matchesRoute(path, '/partenaire') ||
      _matchesRoute(path, '/identite') ||
      _matchesRoute(path, '/avantages') ||
      _matchesRoute(path, '/mes-echantillons') ||
      _matchesRoute(path, '/revendeur') ||
      _matchesRoute(path, '/mes-coupons') ||
      _matchesRoute(path, '/parrainage') ||
      _matchesRoute(path, '/vus-recemment') ||
      _matchesRoute(path, '/assistante') ||
      _matchesRoute(path, '/devis') ||
      _matchesRoute(path, '/checkout') ||
      _matchesRoute(path, '/checkout-groupe') ||
      _matchesRoute(path, '/orders') ||
      _matchesRoute(path, '/delivery') ||
      _matchesRoute(path, '/follows') ||
      _matchesRoute(path, '/portefeuille') ||
      _matchesRoute(path, '/mes-adresses') ||
      _matchesRoute(path, '/profil') ||
      _matchesRoute(path, '/entreprise-livraison') ||
      _matchesRoute(path, '/group-buy') ||
      _matchesRoute(path, '/messages') ||
      _matchesRoute(path, '/notifications') ||
      _matchesRoute(path, '/restaurants/abonnements') ||
      isAdminRoute(path) ||
      isSellerRoute(path) ||
      isCourierRoute(path) ||
      _matchesRoute(path, '/provider');
}

/// Only accepts an internal application location.
///
/// This value comes from a URL query parameter and must never become an
/// external redirect or a redirect loop back to the login/status pages.
bool _hasUnsafePathSegment(String value) {
  final rawPath = value.split(RegExp(r'[?#]')).first;
  for (final rawSegment in rawPath.split('/')) {
    var decoded = rawSegment;
    try {
      // Decode repeatedly so double-encoded dot segments and separators are
      // rejected before Uri normalizes away the original traversal.
      for (var attempt = 0; attempt < 3; attempt++) {
        final next = Uri.decodeComponent(decoded);
        if (next == decoded) break;
        decoded = next;
      }
    } on FormatException {
      return true;
    }

    if (decoded == '.' ||
        decoded == '..' ||
        decoded.contains('/') ||
        decoded.contains('\\')) {
      return true;
    }
  }
  return false;
}

String? sanitizeInternalLocation(String? value) {
  if (value == null || value.isEmpty || _hasUnsafePathSegment(value)) {
    return null;
  }

  // Uri.parse normalise « /a/../b » en « /b » : on refuse donc les segments
  // « . » / « .. » (y compris encodés) sur la chaîne brute, avant l'analyse.
  final rawPath = value.split(RegExp(r'[?#]')).first;
  final hasDotSegment = rawPath.split('/').any((segment) {
    final decoded = segment.toLowerCase().replaceAll('%2e', '.');
    return decoded == '..' || decoded == '.';
  });
  if (hasDotSegment) return null;

  final rawPath = value.split('?').first.split('#').first;
  final hasParentTraversal = rawPath.split('/').any((segment) {
    try {
      return Uri.decodeComponent(segment) == '..';
    } on FormatException {
      return true;
    }
  });

  final uri = Uri.tryParse(value);
  if (uri == null ||
      hasParentTraversal ||
      uri.hasScheme ||
      uri.hasAuthority ||
      !uri.path.startsWith('/') ||
      uri.path.startsWith('//') ||
      uri.path == '/auth' ||
      uri.path == '/access-status' ||
      uri.pathSegments.any((segment) => segment == '..')) {
    return null;
  }

  return uri.toString();
}

/// Destination interne d'une notification (`data.route`), ou `null`.
///
/// Les routes d'authentification sont refusées en plus des règles de
/// [sanitizeInternalLocation].
String? notificationTargetLocation(dynamic data) {
  if (data is! Map) return null;
  final location = sanitizeInternalLocation(data['route']?.toString());
  if (location == null) return null;
  final path = Uri.parse(location).path;
  if (path == '/auth' || path.startsWith('/auth/') || path == '/recovery') {
    return null;
  }
  return location;
}
