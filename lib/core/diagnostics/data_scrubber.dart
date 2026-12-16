/// Retire du texte envoyé au journal d'erreurs ce qui identifie une personne
/// ou donne accès à un compte : e-mails, téléphones, jetons, codes de retrait
/// ou de livraison, identifiants et paramètres sensibles des adresses web.
String scrubSensitiveText(String text) {
  var out = text;
  for (final rule in _scrubRules.entries) {
    out = out.replaceAll(rule.key, rule.value);
  }
  return out;
}

/// Motifs appliqués dans l'ordre : les plus précis d'abord.
final Map<RegExp, String> _scrubRules = {
  // Jetons JWT (session, liens de réinitialisation).
  RegExp(r'eyJ[A-Za-z0-9_-]{5,}\.[A-Za-z0-9_-]{5,}\.[A-Za-z0-9_-]*'):
      '[jeton]',
  // En-têtes d'autorisation.
  RegExp(r'Bearer\s+[A-Za-z0-9._~+/=-]+', caseSensitive: false):
      'Bearer [jeton]',
  // Paramètres sensibles dans les adresses web (?token=..., &apikey=...).
  RegExp(
    r'(access_token|refresh_token|apikey|api_key|password|mot_de_passe|token|secret)=[^&\s]+',
    caseSensitive: false,
  ): '[parametre-masque]',
  // Adresses e-mail.
  RegExp(r'[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}'): '[email]',
  // Code de livraison (6 chiffres) transmis dans le QR « LIVRAISON: ».
  RegExp(r'LIVRAISON:\d{6}'): 'LIVRAISON:[code]',
  // Code annoncé en clair, par exemple « code : 4821 ».
  RegExp(r'\b(code|pin|otp)\b\D{0,12}\d{4,8}', caseSensitive: false):
      '[code-masque]',
  // Numéros de téléphone : 8 chiffres, indicatif +226 facultatif.
  RegExp(r'(\+?226[\s.-]?)?\b\d{2}[\s.-]?\d{2}[\s.-]?\d{2}[\s.-]?\d{2}\b'):
      '[telephone]',
  // Identifiants UUID (comptes, commandes, boutiques).
  RegExp(
    '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}',
  ): '[id]',
};
