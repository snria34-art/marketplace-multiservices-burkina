import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/core/navigation/app_navigation.dart';
import 'package:marketplace_multiservices_burkina/features/market_agents/market_agent_labels.dart';
import 'package:marketplace_multiservices_burkina/features/notifications/presentation/notifications_page.dart';
import 'package:marketplace_multiservices_burkina/features/transport_agents/transport_agent_labels.dart';

void main() {
  test('la liste tapée par le client devient des produits', () {
    final items = parseMarketItems('Tomates : 2 tas\n- Oignons - 1 kg\n\n• Soumbala\nx\n');
    expect(items, [
      {'name': 'Tomates', 'qty': '2 tas'},
      {'name': 'Oignons', 'qty': '1 kg'},
      {'name': 'Soumbala'},
    ]);
    expect(parseMarketItems(List.filled(50, 'Piment').join('\n')).length, 40);
    expect(marketItemLine({'name': 'Tomates', 'qty': '2 tas'}), 'Tomates (2 tas)');
    expect(marketItemLine({'name': 'Soumbala', 'qty': null}), 'Soumbala');
  });

  test('jours de marché et dates', () {
    expect(marketDaysText([6, 1, 4, 9]), 'Lundi, jeudi, samedi');
    expect(marketDaysText(const []), 'Aucun jour choisi');
    expect(marketDaysText([1, 2, 3, 4, 5, 6, 7]), 'Tous les jours');
    expect(marketDateText('2026-12-26'), 'Samedi 26/12');
    expect(marketDateParam(DateTime(2027, 1, 5)), '2027-01-05');
    final days = marketNextDays(DateTime(2026, 12, 23, 22, 30));
    expect(days.first, DateTime(2026, 12, 23));
    expect(days.length, 15);
  });

  test('l’agent accepte ou refuse, puis achète et appelle un livreur', () {
    expect(marketAgentActions('SENT', null), [MarketAgentAction.accept, MarketAgentAction.refuse]);
    expect(marketAgentActions('ACCEPTED', null), [
      MarketAgentAction.markBought,
      MarketAgentAction.pickCourier,
      MarketAgentAction.giveUp,
    ]);
    expect(marketAgentActions('ACCEPTED', 'REQUESTED'), [
      MarketAgentAction.markBought,
      MarketAgentAction.changeCourier,
      MarketAgentAction.giveUp,
    ]);
    expect(marketAgentActions('BOUGHT', 'DECLINED'), [MarketAgentAction.pickCourier]);
    expect(marketAgentActions('BOUGHT', 'ACCEPTED'), [MarketAgentAction.changeCourier]);
    expect(marketAgentActions('BOUGHT', 'REQUESTED'), [MarketAgentAction.changeCourier]);
    expect(marketAgentActions('PICKED_UP', 'ACCEPTED'), isEmpty);
    expect(marketAgentActions('DELIVERED', 'ACCEPTED'), isEmpty);
  });

  test('raisons de refus proposées', () {
    expect(marketRefuseReasons['INSUFFICIENT_AMOUNT'], 'Montant insuffisant');
    expect(marketRefuseReasons['PRICES_UP'], 'Les prix des produits ont augmenté');
    expect(marketReasonAllowsAmount('INSUFFICIENT_AMOUNT'), isTrue);
    expect(marketReasonAllowsAmount('TOO_FAR'), isFalse);
  });

  test('étapes du livreur et du client', () {
    expect(marketCourierSteps('BOUGHT', 'REQUESTED'), isEmpty);
    expect(marketCourierSteps('BOUGHT', 'ACCEPTED').single.$1, 'PICKED_UP');
    expect(marketCourierSteps('PICKED_UP', 'ACCEPTED').single.$1, 'DELIVERED');
    expect(marketCustomerCanCancel('SENT'), isTrue);
    expect(marketCustomerCanCancel('ACCEPTED'), isFalse);
    expect(marketCustomerCanResend('REFUSED'), isTrue);
    final today = DateTime(2026, 12, 25, 15);
    expect(marketCustomerCanResend('REFUSED', marketDate: '2026-12-25', today: today), isTrue);
    expect(marketCustomerCanResend('REFUSED', marketDate: '2026-12-24', today: today), isFalse);
    expect(marketCustomerCanResend('SENT', marketDate: '2026-12-30', today: today), isFalse);
    expect(marketCustomerCanRate({'status': 'DELIVERED', 'rated': false}), isTrue);
    expect(marketCustomerCanRate({'status': 'DELIVERED', 'rated': true}), isFalse);
  });

  test('messages d’erreur en français', () {
    expect(
      marketErrorMessage(Exception('P0001: spent_amount_invalid')),
      'La somme dépensée doit être entre 1 FCFA et le montant du client.',
    );
    expect(marketErrorMessage(Exception('agent_not_at_market')), 'Cet agent n’est pas au marché ce jour-là.');
  });

  test('les alertes ouvrent le bon écran', () {
    expect(notificationRoute({'type': 'market_agent_new_list'}), '/agent-marche');
    expect(notificationRoute({'type': 'market_agent_approved'}), '/agent-marche');
    expect(notificationRoute({'type': 'market_list_update'}), '/marche');
    expect(notificationRoute({'type': 'courier_market_request'}), '/courier');
    expect(notificationRouteFor({'type': 'market_list_update', 'data': <String, dynamic>{}}), '/marche');
    expect(notificationRouteFor({'type': 'courier_market_request', 'data': <String, dynamic>{}}), '/courier');
  });

  test('l’agent d’achat n’a pas de véhicule à faire vérifier', () {
    expect(transportKindLabel('MARKET'), 'Agent d’achat au marché');
    expect(transportAgentKinds.containsKey('MARKET'), isFalse);
  });
}
