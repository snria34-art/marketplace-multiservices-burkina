/// Liens WhatsApp (et réseaux) : fonctions pures, testées.
///
/// Règle : pas de contact WhatsApp direct entre vendeurs et acheteurs ;
/// le numéro des acheteurs n'est jamais transmis aux vendeurs.
library;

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
  'whatsapp_group': 'Groupe WhatsApp (pub)',
  'whatsapp_support': 'Support WhatsApp',
  'facebook': 'Page Facebook',
  'tiktok': 'TikTok',
  'instagram': 'Instagram',
  'telegram': 'Telegram',
};
