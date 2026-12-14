import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/seller/domain/seller_documents.dart';

void main() {
  test('les types de documents correspondent à submit_seller_document', () {
    expect(
      sellerDocumentTypes.keys,
      containsAll(<String>['CNIB', 'PASSEPORT', 'RCCM', 'IFU', 'AUTRE']),
    );
    expect(sellerDocumentTypeLabel('RCCM'), 'Registre du commerce (RCCM)');
    expect(sellerDocumentTypeLabel('INCONNU'), 'INCONNU');
  });

  test('statuts de vérification réels : PENDING, VERIFIED, REJECTED', () {
    expect(sellerDocumentStatusLabel('VERIFIED'), 'Validé');
    expect(sellerDocumentStatusLabel('PENDING'), 'En cours de vérification');
    expect(sellerDocumentStatusLabel('REJECTED'), startsWith('Refusé'));
    expect(sellerDocumentStatusLabel(null), 'En attente');
  });

  test('chemin de document : dossier sellers/<id du vendeur> exigé par la politique', () {
    expect(
      sellerDocumentPath(
        sellerId: 'abc-123',
        documentType: 'RCCM',
        stamp: 42,
        extension: 'jpg',
      ),
      'sellers/abc-123/42-rccm.jpg',
    );
  });

  test('chemin de logo : dossier shops/<id de boutique>', () {
    expect(
      shopLogoPath(shopId: 'shop-9', stamp: 7, extension: 'png'),
      'shops/shop-9/logo-7.png',
    );
  });

  test('extension et type MIME des photos', () {
    expect(imageExtension('/tmp/Photo.PNG'), 'png');
    expect(imageExtension('/tmp/photo.jpeg'), 'jpg');
    expect(imageMimeType('png'), 'image/png');
    expect(imageMimeType('jpg'), 'image/jpeg');
  });

  test('libellés de sanctions réels', () {
    expect(sellerSanctionLevelLabel('WARNING'), 'Avertissement');
    expect(sellerSanctionLevelLabel('SUSPENSION_7D'), 'Suspension de 7 jours');
    expect(sellerSanctionLevelLabel('SUSPENSION_30D'), 'Suspension de 30 jours');
    expect(sellerSanctionLevelLabel('BAN'), 'Fermeture du compte');
  });

  test('date courte en français, tiret si la date est invalide', () {
    expect(sellerDateLabel('2026-12-14T10:00:00Z').length, 10);
    expect(sellerDateLabel(null), '-');
    expect(sellerDateLabel('pas une date'), '-');
  });
}
