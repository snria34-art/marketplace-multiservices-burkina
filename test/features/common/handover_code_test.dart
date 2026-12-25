import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/common/presentation/handover_code.dart';
import 'package:marketplace_multiservices_burkina/features/delivery_company/company_labels.dart';
import 'package:marketplace_multiservices_burkina/features/market_agents/market_agent_labels.dart';
import 'package:marketplace_multiservices_burkina/features/transport_agents/transport_agent_labels.dart';

void main() {
  test('le code de remise a exactement 4 chiffres', () {
    expect(isHandoverCode('0427'), isTrue);
    expect(isHandoverCode(' 0427 '), isTrue);
    expect(isHandoverCode('427'), isFalse);
    expect(isHandoverCode('04271'), isFalse);
    expect(isHandoverCode('04a7'), isFalse);
    expect(isHandoverCode(null), isFalse);
  });

  test('code faux ou bloqué : message clair partout', () {
    final wrong = StateError('handover_code_wrong');
    expect(transportErrorMessage(wrong), contains('Code incorrect'));
    expect(marketErrorMessage(wrong), contains('Code incorrect'));
    expect(companyError(wrong), contains('Code incorrect'));
    expect(transportErrorMessage(Exception('code_attempts_locked')), contains('30 minutes'));
    expect(marketErrorMessage(Exception('code_attempts_locked')), contains('30 minutes'));
    expect(companyError(Exception('code_attempts_locked')), contains('30 minutes'));
  });
}
