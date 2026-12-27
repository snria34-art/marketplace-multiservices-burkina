import 'package:flutter/foundation.dart' show kIsWeb;

import 'document_base_stub.dart'
    if (dart.library.js_interop) 'document_base_web.dart' as document_base;

/// Lien de confirmation (inscription, nouvel e-mail) : rouvre l'App.
String authCallbackRedirect() => kIsWeb
    ? webAppBase(Uri.base, document_base.documentBaseUri()).toString()
    : 'marketplaceburkina://auth/callback';

/// Lien « mot de passe oublié ». Sur le web, l'App rouvre sa page d'accueil
/// (une adresse /auth/recovery n'existe pas sur GitHub Pages) et l'événement
/// « récupération du mot de passe » ouvre le formulaire.
String authRecoveryRedirect() => kIsWeb
    ? webAppBase(Uri.base, document_base.documentBaseUri()).toString()
    : 'marketplaceburkina://auth/recovery';

/// Adresse de base de l'App sur le web : l'origine de la page plus le
/// `<base href>` du document (« / » sur Vercel,
/// « /marketplace-multiservices-burkina/ » sur GitHub Pages), toujours
/// terminée par « / », sans requête ni fragment.
///
/// [documentBaseUri] est `document.baseURI` ; s'il manque ou vient d'une
/// autre origine, on garde la racine de [location].
Uri webAppBase(Uri location, String? documentBaseUri) {
  final origin = Uri(
    scheme: location.scheme,
    host: location.host,
    port: location.hasPort ? location.port : null,
  );
  final base = documentBaseUri == null ? null : Uri.tryParse(documentBaseUri);
  if (base == null ||
      base.scheme != location.scheme ||
      base.host != location.host ||
      base.port != location.port) {
    return origin.replace(path: '/');
  }
  var path = base.path.isEmpty ? '/' : base.path;
  if (!path.endsWith('/')) {
    path = path.substring(0, path.lastIndexOf('/') + 1);
  }
  if (!path.startsWith('/')) path = '/$path';
  return origin.replace(path: path);
}
