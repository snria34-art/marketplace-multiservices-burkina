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
