/// Partage du lien de paiement d'une commande en attente avec un ami.
///
/// Le lien est celui du fournisseur de paiement déjà utilisé par la commande :
/// aucun nouveau moyen de paiement. L'app ne demande ni ne stocke le numéro de
/// l'ami : c'est l'acheteur qui choisit le contact dans son application.

library;

/// Renvoie l'adresse de paiement si c'est une URL HTTPS sans identifiants, sinon null.
Uri? safePaymentUri(String? raw) {
  final url = raw?.trim();
  if (url == null || url.isEmpty) return null;
  final uri = Uri.tryParse(url);
  if (uri == null ||
      uri.scheme.toLowerCase() != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  return uri;
}

/// Message en français, prêt à être copié ou envoyé à l'ami.
String friendPaymentMessage({
  required String orderRef,
  required Uri paymentUri,
}) {
  return 'Peux-tu payer ma commande $orderRef sur Marketplace Multiservices Burkina ? '
      'Lien sécurisé : $paymentUri';
}

/// Lien WhatsApp qui ouvre le message dans la discussion choisie par l'acheteur.
Uri whatsappShareUri(String message) {
  return Uri.parse('https://wa.me/?text=${Uri.encodeComponent(message)}');
}

/// Phrase claire pour une erreur de paiement en ligne, sans détail technique.
/// `cinetpay_not_configured`, `wave_not_configured` ou un 503 veulent dire que
/// le paiement mobile n'est pas encore ouvert sur la plateforme.
String paymentErrorText(Object error, {required String action}) {
  final raw = error.toString().toLowerCase();
  if (raw.contains('not_configured') || raw.contains('status: 503')) {
    return 'Le paiement mobile n’est pas encore ouvert. '
        'Pour l’instant, vous pouvez payer à la livraison.';
  }
  if (raw.contains('socketexception') || raw.contains('failed host lookup')) {
    return '$action impossible : vérifiez votre connexion internet.';
  }
  return '$action impossible pour le moment. Réessayez dans quelques minutes.';
}
