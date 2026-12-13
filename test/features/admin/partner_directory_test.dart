import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/admin/presentation/partner_directory.dart';

void main() {
  test('une boutique validée est reconnue, une demande ne l’est pas', () {
    expect(isApprovedSeller({'kind': 'SELLER', 'status': 'VERIFIED'}), isTrue);
    expect(isApprovedSeller({'kind': 'SELLER', 'status': 'PENDING'}), isFalse);
    expect(isApprovedSeller({'kind': 'COURIER', 'status': 'VERIFIED'}), isFalse);
  });

  test('une boutique avec une pièce manquante est listée à part', () {
    const missing = <String, dynamic>{
      'kind': 'SELLER',
      'status': 'VERIFIED',
      'missing': ['pièce d’identité'],
    };
    const complete = <String, dynamic>{
      'kind': 'SELLER',
      'status': 'VERIFIED',
      'missing': <String>[],
    };
    expect(isSellerMissingDocs(missing), isTrue);
    expect(isSellerMissingDocs(complete), isFalse);
    expect(isSellerMissingDocs({'kind': 'SELLER', 'status': 'VERIFIED'}), isFalse);
  });

  test('livreurs validés et livreurs sans pièce d’identité', () {
    expect(isApprovedCourier({'kind': 'COURIER', 'status': 'APPROVED'}), isTrue);
    expect(isApprovedCourier({'kind': 'COURIER', 'status': 'PENDING'}), isFalse);
    expect(
      isCourierMissingDocs({
        'kind': 'COURIER',
        'status': 'APPROVED',
        'missing': ['pièce d’identité'],
      }),
      isTrue,
    );
    expect(
      isCourierMissingDocs({
        'kind': 'SELLER',
        'status': 'VERIFIED',
        'missing': ['pièce d’identité'],
      }),
      isFalse,
    );
  });

  test('demandes refusées, boutiques comme livreurs', () {
    expect(isRejectedSeller({'kind': 'SELLER', 'status': 'REJECTED'}), isTrue);
    expect(isRejectedSeller({'kind': 'SELLER', 'status': 'VERIFIED'}), isFalse);
    expect(isRejectedCourier({'kind': 'COURIER', 'status': 'REJECTED'}), isTrue);
    expect(isRejectedCourier({'kind': 'SELLER', 'status': 'REJECTED'}), isFalse);
  });

  test('libellés de statut en français', () {
    expect(verificationLabel('VERIFIED'), 'Validé');
    expect(verificationLabel('APPROVED'), 'Validé');
    expect(verificationLabel('REJECTED'), 'Refusé');
    expect(shopStatusLabel('PENDING_REVIEW'), 'en attente');
    expect(shopStatusLabel('ACTIVE'), 'active');
  });
}
