/// Code QR d'un article : le fournisseur l'affiche ou l'imprime, le client le
/// scanne (appareil photo du téléphone ou bouton « Scanner » de l'App) et
/// arrive sur la fiche de l'article. Fonctions pures, testées.
library;

/// Adresse publique du site (GitHub Pages). Une autre adresse peut être
/// donnée à la construction : `--dart-define=PUBLIC_SITE_URL=https://…/`.
const publicSiteUrl = String.fromEnvironment(
  'PUBLIC_SITE_URL',
  defaultValue: 'https://snria34-art.github.io/marketplace-multiservices-burkina/',
);

final _uuid = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);

String _base(String base) => base.endsWith('/') ? base : '$base/';

/// Contenu du code QR : un lien web ordinaire vers la fiche, pour que
/// l'appareil photo de n'importe quel téléphone l'ouvre, App installée ou non.
String productQrLink(String productId, {String base = publicSiteUrl}) =>
    '${_base(base)}#/product/$productId';

/// Affiche imprimable de l'article (code QR, nom, prix), sur le site.
String productQrPosterLink(String productId, {String base = publicSiteUrl}) =>
    '${_base(base)}#/affiche/$productId';

/// Numéro de l'article lu dans un code scanné, ou null si ce n'est pas un
/// code d'article de l'App. Seuls le site de l'App et le lien
/// `marketplaceburkina://product/…` sont acceptés : un code qui mène
/// ailleurs n'est jamais ouvert.
String? productIdFromScan(String raw, {String base = publicSiteUrl}) {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null) return null;

  String? path;
  if (uri.scheme == 'marketplaceburkina') {
    if (uri.host != 'product') return null;
    path = '/product${uri.path}';
  } else if (uri.scheme == 'https') {
    final site = Uri.parse(_base(base));
    if (uri.host.toLowerCase() != site.host.toLowerCase() ||
        (uri.hasPort && uri.port != site.port)) {
      return null;
    }
    final sitePath = site.path;
    final uriPath = uri.path.endsWith('/') ? uri.path : '${uri.path}/';
    if (uriPath == sitePath && uri.fragment.isNotEmpty) {
      // Lien du site : …/#/product/<id>
      path = Uri.tryParse(uri.fragment)?.path ?? '';
    } else if (uri.path.startsWith(sitePath)) {
      // Même lien sans « # » : …/product/<id>
      path = '/${uri.path.substring(sitePath.length)}';
    } else {
      return null;
    }
  } else {
    return null;
  }

  final segments = path.split('/').where((s) => s.isNotEmpty).toList();
  if (segments.length != 2 || segments.first != 'product') return null;
  final id = segments[1];
  return _uuid.hasMatch(id) ? id.toLowerCase() : null;
}

/// Nom du fichier image de l'affiche, sans caractères gênants.
String productQrFileName(String name) {
  final clean = name
      .toLowerCase()
      .replaceAll(RegExp(r'[àâä]'), 'a')
      .replaceAll(RegExp(r'[éèêë]'), 'e')
      .replaceAll(RegExp(r'[îï]'), 'i')
      .replaceAll(RegExp(r'[ôö]'), 'o')
      .replaceAll(RegExp(r'[ùûü]'), 'u')
      .replaceAll('ç', 'c')
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  final short = clean.length > 40 ? clean.substring(0, 40) : clean;
  return 'qr-${short.isEmpty ? 'article' : short}.png';
}
