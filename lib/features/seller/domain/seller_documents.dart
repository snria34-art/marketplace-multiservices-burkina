// Règles partagées par les écrans vendeur : types et statuts de documents,
// niveaux de sanction, chemins de stockage et libellés. Aucune dépendance Flutter.

/// Types de documents acceptés par `submit_seller_document`.
const sellerDocumentTypes = <String, String>{
  'CNIB': 'Carte d’identité (CNIB)',
  'PASSEPORT': 'Passeport',
  'RCCM': 'Registre du commerce (RCCM)',
  'IFU': 'Identifiant fiscal (IFU)',
  'AUTRE': 'Autre document',
};

/// Libellé d’un type de document ; le code brut si le type est inconnu.
String sellerDocumentTypeLabel(Object? type) =>
    sellerDocumentTypes['$type'] ?? '$type';

/// Libellé d’un statut de vérification (`PENDING`, `VERIFIED`, `REJECTED`).
String sellerDocumentStatusLabel(Object? status) => switch ('$status') {
      'VERIFIED' => 'Validé',
      'REJECTED' => 'Refusé : envoyez un nouveau document',
      'PENDING' => 'En cours de vérification',
      _ => 'En attente',
    };

/// Libellé d’un niveau de sanction (`WARNING`, `SUSPENSION_7D`, `SUSPENSION_30D`, `BAN`).
String sellerSanctionLevelLabel(Object? level) => switch ('$level') {
      'WARNING' => 'Avertissement',
      'SUSPENSION_7D' => 'Suspension de 7 jours',
      'SUSPENSION_30D' => 'Suspension de 30 jours',
      'BAN' => 'Fermeture du compte',
      _ => 'Sanction',
    };

/// Date courte « 14/12/2026 » ; « - » si la date est absente ou invalide.
String sellerDateLabel(Object? value) {
  final date = DateTime.tryParse('$value')?.toLocal();
  if (date == null) return '-';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(date.day)}/${two(date.month)}/${date.year}';
}

/// Chemin d’un document dans le bucket « documents ». La politique d’écriture
/// exige exactement le modèle `sellers/<id du vendeur>/…`.
String sellerDocumentPath({
  required String sellerId,
  required String documentType,
  required int stamp,
  required String extension,
}) =>
    'sellers/$sellerId/$stamp-${documentType.toLowerCase()}.$extension';

/// Chemin d’un logo dans le bucket « shop-media » : `shops/<id de boutique>/…`.
String shopLogoPath({
  required String shopId,
  required int stamp,
  required String extension,
}) =>
    'shops/$shopId/logo-$stamp.$extension';

/// Extension d’une photo selon son chemin : png, sinon jpg.
String imageExtension(String path) =>
    path.toLowerCase().endsWith('.png') ? 'png' : 'jpg';

/// Type MIME d’une image envoyée (jpg ou png).
String imageMimeType(String extension) =>
    extension == 'png' ? 'image/png' : 'image/jpeg';
