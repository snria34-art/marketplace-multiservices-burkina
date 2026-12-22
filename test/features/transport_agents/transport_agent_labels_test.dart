import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/core/navigation/app_navigation.dart';
import 'package:marketplace_multiservices_burkina/features/transport_agents/presentation/bus_ticket_scan_page.dart';
import 'package:marketplace_multiservices_burkina/features/transport_agents/transport_agent_labels.dart';

void main() {
  test('vehicle rule matches the server: no plate for a mechanic, a bicycle or on foot', () {
    expect(transportAgentNeedsVehicle('TAXI', 'MOTO'), isTrue);
    expect(transportAgentNeedsVehicle('PARCEL', 'VELO'), isFalse);
    expect(transportAgentNeedsVehicle('PARCEL', 'A_PIED'), isFalse);
    expect(transportAgentNeedsVehicle('MECHANIC', null), isFalse);
    expect(transportAgentNeedsVehicle('BUS', 'CAR'), isTrue);
  });

  test('each kind offers its own vehicles', () {
    expect(transportVehicleChoices('TAXI').keys, containsAll(['MOTO', 'VOITURE']));
    expect(transportVehicleChoices('FREIGHT').keys, contains('CAMION'));
    expect(transportVehicleChoices('MECHANIC'), isEmpty);
  });

  test('a driver goes through the ride step by step', () {
    expect(transportAgentNextSteps('TAXI', 'ASSIGNED').map((e) => e.$1), contains('DRIVER_ARRIVING'));
    expect(transportAgentNextSteps('TAXI', 'IN_RIDE').single.$1, 'COMPLETED');
    expect(transportAgentNextSteps('TAXI', 'COMPLETED'), isEmpty);
    expect(transportAgentNextSteps('PARCEL', 'READY').map((e) => e.$1), contains('PICKED_UP'));
    expect(transportAgentNextSteps('MECHANIC', 'REPAIRING').single.$1, 'COMPLETED');
  });

  test('customers rate only finished services and cancel only before the start', () {
    expect(transportCanRate('TAXI', 'COMPLETED'), isTrue);
    expect(transportCanRate('TAXI', 'IN_RIDE'), isFalse);
    expect(transportCanRate('FREIGHT', 'DELIVERED'), isTrue);
    expect(transportCanCancel('TAXI', 'IN_RIDE'), isFalse);
    expect(transportCanCancel('PARCEL', 'CREATED'), isTrue);
  });

  test('server errors become plain French', () {
    expect(transportErrorMessage(Exception('ride_taken')), contains('autre chauffeur'));
    expect(transportErrorMessage(Exception('agent_not_approved')), contains('pas encore validé'));
  });

  test('a bus ticket code is read from the QR or typed', () {
    const id = '1b4e28ba-2fa1-11d2-883f-0016d3cca427';
    expect(busTicketIdFrom('$busTicketQrPrefix$id'), id);
    expect(busTicketIdFrom(' ${id.toUpperCase()} '), id);
    expect(busTicketIdFrom('LIVRAISON:abc'), isNull);
  });

  test('a map link is built only from real coordinates', () {
    expect(transportMapLink({'latitude': 12.37, 'longitude': -1.52}), contains('openstreetmap.org'));
    expect(transportMapLink({'latitude': 'x'}), isNull);
    expect(transportMapLink(null), isNull);
  });

  test('transport notifications open the right page', () {
    expect(notificationRoute({'type': 'transport_agent_new_request'}), '/agent-transport');
    expect(notificationRoute({'type': 'transport_agent_rejected'}), '/partenaire');
    expect(notificationRoute({'type': 'admin_transport_agent_request'}), '/admin/partenaires');
    expect(notificationRoute({'type': 'ride_update'}), '/mes-transports');
    expect(notificationRoute({'type': 'bus_ticket'}), '/transport');
  });
}
