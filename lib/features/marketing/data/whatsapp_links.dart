/// Liens WhatsApp (et réseaux) : fonctions pures, testées.

/// Numéro au format international sans « + » pour wa.me.
/// Un numéro burkinabè à 8 chiffres reçoit l'indicatif 226.
String? waNumber(String? phone) {
  if (phone == null) return null;
  var digits = phone.replaceAll(RegExp(r'[^0-9]'), '');
  if (digits.startsWith('00')) digits = digits.substring(2);
  if (digits.length == 8) digits = '226$digits';
  if (digits.length < 8 || digits.length > 15) return null;
  return digits;
}

/// Discussion WhatsApp avec un numéro, message prérempli.
Uri? whatsappChatUri(String? phone, {String? text}) {
  final number = waNumber(phone);
  if (number == null) return null;
  return Uri.https('wa.me', '/$number',
      text == null || text.isEmpty ? null : {'text': text});
}

/// Partage d'un texte dans WhatsApp (l'utilisateur choisit le contact,
/// le groupe ou son statut).
Uri whatsappShareUri(String text) =>
    Uri.https('wa.me', '/', {'text': text});

/// Lien public d'un produit, à coller dans WhatsApp.
String productShareText(String name, String productId) =>
    '$name sur Marketplace Burkina 👉 marketplaceburkina://product/$productId';

/// Même règle que la base (private.valid_social_url) : seuls les liens
/// WhatsApp, Facebook, TikTok, Instagram et Telegram en https sont acceptés.
bool isValidSocialUrl(String url) => RegExp(
      r'^https://(whatsapp\.com/channel/|chat\.whatsapp\.com/|wa\.me/|(www\.|m\.)?facebook\.com/|(www\.)?tiktok\.com/|(www\.)?instagram\.com/|t\.me/)[A-Za-z0-9_@./?=&%-]+$',
    ).hasMatch(url.trim());

/// Libellés des liens de la communauté, dans l'ordre d'affichage.
const communityLinkLabels = <String, String>{
  'whatsapp_channel': 'Chaîne WhatsApp',
  'whatsapp_group': 'Groupe WhatsApp',
  'whatsapp_support': 'Support WhatsApp',
  'facebook': 'Page Facebook',
  'tiktok': 'TikTok',
  'instagram': 'Instagram',
  'telegram': 'Telegram',
};
