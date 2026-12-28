import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/transport_agents/transport_agent_labels.dart';

void main() {
  test('inscription : seulement les types dont le module est ouvert', () {
    final kinds = signupTransportKinds({'transport', 'freight', 'parcels', 'mechanics'});
    expect(kinds.keys, containsAll(['BUS', 'FREIGHT', 'PARCEL', 'MECHANIC']));
    expect(kinds.containsKey('TAXI'), isFalse);
    expect(kinds.containsKey('RENTAL'), isFalse);
    expect(signupTransportKinds(null).length, transportAgentKinds.length);
  });
}
