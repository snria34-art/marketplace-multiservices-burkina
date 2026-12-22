import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/core/security/security_messages.dart';
import 'package:marketplace_multiservices_burkina/features/admin/presentation/admin_security_page.dart';

void main() {
  test('refus anti-fraude traduits', () {
    expect(securityErrorMessage(Exception('P0001: self_purchase_forbidden')),
        contains('propre boutique'));
    expect(securityErrorMessage('too_many_unpaid_orders'), contains('impayées'));
    expect(securityErrorMessage('kyc_id_already_used'), contains('autre compte'));
    expect(securityErrorMessage('rate_limited'), contains('Patientez'));
    expect(securityErrorMessage('owner_account_protected'), contains('propriétaire'));
    expect(securityErrorMessage('personal_code_required'), contains('code personnel'));
    expect(securityErrorMessage('booking_status_locked'), contains('prestataire'));
    expect(securityErrorMessage('insufficient_inventory'), isNull);
  });

  test('niveaux et détails des alertes', () {
    expect(fraudSeverityLabel('HIGH'), 'Élevé');
    expect(fraudSeverityLabel(null), 'Faible');
    expect(fraudDetails({'unpaid_24h': 4}), '4 commandes impayées sur 24 h');
    expect(fraudDetails(null), '');
  });
}
