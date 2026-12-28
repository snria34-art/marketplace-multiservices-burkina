import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/seller/presentation/seller_orders_page.dart' show sellerCodLine;
import 'package:marketplace_multiservices_burkina/features/checkout/presentation/orders_page.dart' show OrderBucket, orderStatusLabel;
import 'package:marketplace_multiservices_burkina/features/checkout/presentation/cod_confirm_card.dart';
import 'package:marketplace_multiservices_burkina/features/catalog/data/price_filter.dart';
import 'package:marketplace_multiservices_burkina/features/seller/presentation/seller_plan_page.dart';
import 'package:marketplace_multiservices_burkina/features/checkout/presentation/order_details_page.dart' show returnErrorLabel;
import 'package:marketplace_multiservices_burkina/features/samples/presentation/sample_pages.dart';
import 'package:marketplace_multiservices_burkina/features/resellers/presentation/reseller_pages.dart';
import 'package:marketplace_multiservices_burkina/features/marketing/presentation/seller_marketing_hub_page.dart';
import 'package:marketplace_multiservices_burkina/features/legal/legal_texts.dart';
import 'package:marketplace_multiservices_burkina/features/marketing/presentation/sponsored_feed.dart';
import 'package:marketplace_multiservices_burkina/features/admin/presentation/owner_delivery_page.dart';
import 'package:marketplace_multiservices_burkina/features/loyalty/presentation/rewards_hub_page.dart';
import 'package:marketplace_multiservices_burkina/core/status/feature_flags.dart';
import 'package:marketplace_multiservices_burkina/features/disputes/presentation/dispute_pages.dart' show disputeDeadlineLabel;
import 'package:marketplace_multiservices_burkina/features/admin/presentation/owner_space_page.dart';
import 'package:marketplace_multiservices_burkina/features/relay/presentation/relay_pages.dart';
import 'package:marketplace_multiservices_burkina/features/support/presentation/support_pages.dart';
import 'package:marketplace_multiservices_burkina/features/admin/presentation/owner_terms_page.dart';
import 'package:marketplace_multiservices_burkina/features/shop_chat/presentation/shop_chat_pages.dart';
import 'package:marketplace_multiservices_burkina/features/ai/presentation/shop_agents_page.dart';
import 'package:marketplace_multiservices_burkina/features/shop/presentation/shop_page.dart';
import 'package:marketplace_multiservices_burkina/features/catalog/presentation/widgets/category_visuals.dart';
import 'package:marketplace_multiservices_burkina/features/catalog/presentation/widgets/home_special_tabs.dart';
import 'package:marketplace_multiservices_burkina/features/catalog/presentation/home_page.dart';
import 'package:marketplace_multiservices_burkina/features/account/presentation/profile_page.dart';
import 'package:marketplace_multiservices_burkina/core/diagnostics/error_reporter.dart';
import 'package:marketplace_multiservices_burkina/core/status/app_status.dart';
import 'package:marketplace_multiservices_burkina/features/admin/presentation/admin_app_status_page.dart';
import 'package:marketplace_multiservices_burkina/features/checkout/presentation/cancel_reason_banner.dart';

import 'package:marketplace_multiservices_burkina/features/checkout/presentation/unpaid_countdown.dart';
import 'package:marketplace_multiservices_burkina/features/account/presentation/addresses_page.dart';
import 'package:marketplace_multiservices_burkina/features/admin/presentation/admin_agents_page.dart';
import 'package:latlong2/latlong.dart';
import 'package:marketplace_multiservices_burkina/features/admin/presentation/admin_delivery_incidents_page.dart';
import 'package:marketplace_multiservices_burkina/features/account/presentation/wallet_page.dart';
import 'package:marketplace_multiservices_burkina/features/courier/presentation/courier_labels.dart';
import 'package:marketplace_multiservices_burkina/features/delivery/presentation/delivery_tracking_page.dart';
import 'package:marketplace_multiservices_burkina/features/delivery_company/company_labels.dart';
import 'package:marketplace_multiservices_burkina/features/geo/geo_repository.dart';

void main() {
  group('géographie', () {
    test('parseGeoRows lit régions et communes', () {
      final regions = parseGeoRows([
        {'id': 1, 'name': 'Centre'},
        {'id': 2, 'name': ''},
        {'name': 'sans id'},
      ]);
      expect(regions.length, 1);
      expect(regions.first.name, 'Centre');

      final communes = parseGeoRows([
        {'id': 5, 'name': 'Ouagadougou', 'kind': 'URBAINE_STATUT_PARTICULIER', 'province_id': 1},
        {'id': 6, 'name': 'Saaba', 'kind': 'RURALE', 'province_id': 1},
      ], parentKey: 'province_id');
      expect(communes.first.parentId, 1);
      expect(communes.first.isUrban, isTrue);
      expect(communes.last.isUrban, isFalse);
      expect(communes.last.kindLabel, 'Commune rurale');
    });

    test('GeoSelection.label ajoute le secteur', () {
      const region = GeoItem(id: 1, name: 'Centre');
      const province = GeoItem(id: 1, name: 'Kadiogo');
      const commune = GeoItem(id: 1, name: 'Ouagadougou');
      const sector = GeoItem(id: 9, name: 'Secteur 12', number: 12);
      expect(
        const GeoSelection(region: region, province: province, commune: commune).label,
        'Ouagadougou',
      );
      expect(
        const GeoSelection(region: region, province: province, commune: commune, sector: sector).label,
        'Secteur 12, Ouagadougou',
      );
    });

    test('deux zones de même id sont égales', () {
      expect(const GeoItem(id: 3, name: 'Kaya'), const GeoItem(id: 3, name: 'Kaya'));
    });
  });

  group('portefeuille', () {
    test('totaux des remboursements', () {
      final totals = refundTotals([
        {'amount': '5000', 'status': 'COMPLETED'},
        {'amount': 2500, 'status': 'PROCESSING'},
        {'amount': 1000, 'status': 'REJECTED'},
        {'amount': 'abc', 'status': 'COMPLETED'},
      ]);
      expect(totals.received, 5000);
      expect(totals.pending, 2500);
    });

    test('libellés français', () {
      expect(refundStatusLabel('COMPLETED'), 'Remboursé');
      expect(refundStatusLabel('FAILED'), 'Échec du versement');
      expect(refundStatusLabel(null), '-');
    });
  });

  group('livreur', () {
    test('libellés et code court', () {
      expect(courierStatusLabel('ASSIGNED'), 'À accepter');
      expect(courierStatusLabel('IN_TRANSIT'), 'En route vers le client');
      expect(shortPackageCode('abcdef12-3456'), 'ABCDEF12');
      expect(shortPackageCode(null), '');
      expect(courierDate('pas une date'), '');
      expect(courierDate('2026-12-09T16:44:00Z'), isNotEmpty);
    });

    test('estimation du trajet d’une mission', () {
      expect(missionTripLabel({'shop_latitude': 12.37, 'shop_longitude': -1.52}), isNull);
      final label = missionTripLabel({
        'shop_latitude': 12.3714,
        'shop_longitude': -1.5197,
        'delivery_latitude': '12.4000',
        'delivery_longitude': '-1.5197',
      });
      expect(label, matches(RegExp(r'^Trajet environ 3,[12] km · \d+ min$')));
      expect(label, contains('min'));
    });

    test('distance jusqu’à la boutique', () {
      final row = {'shop_latitude': 12.3714, 'shop_longitude': -1.5197};
      expect(distanceFromMeLabel(null, row), isNull);
      expect(distanceFromMeLabel(const LatLng(12.3714, -1.5197), {}), isNull);
      expect(distanceFromMeLabel(const LatLng(12.3714, -1.5197), row), 'Boutique à 0 m de vous');
      expect(distanceFromMeLabel(const LatLng(12.3814, -1.5197), row), startsWith('Boutique à 1,1 km'));
    });

    test('décisions de l’équipe', () {
      expect(incidentResolutions.keys, ['REDELIVER', 'RETURN_TO_SHOP', 'CUSTOMER_CONTACTED', 'CLOSED']);
    });

    test('messages d’erreur des actions', () {
      expect(courierActionError('code_attempts_locked'), contains('30 minutes'));
      expect(courierActionError('delivery_photo_required'), contains('photo'));
      expect(courierActionError('SocketException: Failed host lookup'), contains('Pas de connexion'));
      expect(courierActionError('active_courier_assignment_required'), contains('plus active'));
      expect(courierActionError('boom'), 'Action impossible pour le moment. Réessayez.');
    });

    test('messages de signalement', () {
      expect(deliveryIssueError('issue_already_reported'), contains('10 minutes'));
      expect(deliveryIssueError('active_courier_assignment_required'), contains('plus active'));
      expect(deliveryIssueError('autre'), contains('impossible'));
      expect(deliveryIssueReasons.length, 4);
    });
  });

  group('suivi de livraison', () {
    test('heure de chaque étape', () {
      final package = <String, dynamic>{
        'created_at': '2026-12-09T10:00:00Z',
        'picked_up_at': '2026-12-09T11:00:00Z',
        'delivered_at': null,
        'assignment': {'assigned_at': '2026-12-09T10:30:00Z'},
      };
      expect(deliveryStepTime(package, 'CREATED'), '2026-12-09T10:00:00Z');
      expect(deliveryStepTime(package, 'ASSIGNED'), '2026-12-09T10:30:00Z');
      expect(deliveryStepTime(package, 'PICKED_UP'), '2026-12-09T11:00:00Z');
      expect(deliveryStepTime(package, 'DELIVERED'), isNull);
      expect(deliveryStepTime(package, 'IN_TRANSIT'), isNull);
    });
  });

  group('lieux de mission', () {
    final row = {
      'shop_name': 'Boutique Alpha',
      'shop_address': 'Secteur 15, Ouagadougou',
      'delivery_sector': 'Secteur 30',
      'delivery_city': 'Ouagadougou',
      'delivery_province': 'Kadiogo',
      'delivery_address_line': 'Rue 12.34',
    };
    test('retrait et livraison', () {
      expect(pickupPlaceLabel(row), 'Boutique Alpha, Secteur 15, Ouagadougou');
      expect(deliveryPlaceLabel(row), 'Secteur 30, Ouagadougou, Kadiogo');
      expect(deliveryPlaceLabel(row, withLine: true),
          'Rue 12.34, Secteur 30, Ouagadougou, Kadiogo');
    });
    test('sans doublon ni donnée', () {
      expect(deliveryPlaceLabel({'city': 'Bobo', 'delivery_province': 'bobo'}),
          'Bobo');
      expect(deliveryPlaceLabel({}), 'adresse du client');
      expect(pickupPlaceLabel({}), 'Boutique');
    });
    test('résumé De / À', () {
      expect(missionRouteSummary(row), contains('De : Boutique Alpha'));
      expect(missionRouteSummary(row), contains('À : Rue 12.34'));
    });
    test('récapitulatif des courses, sans prix', () {
      final line = deliveriesSummaryLine({'today_count': 1, 'month_count': 14});
      expect(line, contains('1 course'));
      expect(line, contains('14 courses'));
      expect(line, isNot(contains('FCFA')));
    });
  });

  group('entreprise de livraison', () {
    test('statuts et prix jamais automatique', () {
      expect(companyOrderStatusLabel('ASSIGNED'), contains('en attente du livreur'));
      expect(companyFeeLabel(null), 'Prix à fixer par le livreur');
      expect(companyFeeLabel(1500), '1 500 FCFA');
    });
    test('adresse sans doublon', () {
      expect(
        companyAddressText({'address_line': 'Rue 1', 'sector': 'Secteur 30', 'city': 'Ouaga'}),
        'Rue 1, Secteur 30, Ouaga',
      );
      expect(companyAddressText({'sector': 'Bobo', 'city': 'bobo'}), 'Bobo');
      expect(companyAddressText(null), '');
    });
    test('messages d’erreur', () {
      expect(companyError('company_not_approved'), contains('pas encore validée'));
      expect(companyError('courier_not_in_company'), contains('accepté'));
      expect(companyError('autre'), 'Action impossible. Réessayez.');
    });
  });

  group('agents de surveillance', () {
    test('libellés', () {
      expect(agentStatusLabel('OK'), 'Rien à signaler');
      expect(agentStatusLabel('ALERT'), 'À vérifier');
      expect(agentStatusLabel(null), 'Jamais lancé');
      expect(agentFindingLine({'count': 3, 'title': 'Stocks incohérents'}),
          '3 · Stocks incohérents');
    });
  });

  group('adresses du client', () {
    test('résumé sans doublon', () {
      expect(
        addressSummary({'address_line': 'Rue 1', 'sector': 'Secteur 30', 'city': 'Ouaga'}),
        'Rue 1, Secteur 30, Ouaga',
      );
      expect(addressSummary({'sector': 'Bobo', 'city': 'bobo'}), 'Bobo');
    });
    test('photos d adresse', () {
      expect(addressPhotoPaths({'photo_paths': ['u/a.jpg', '']}), ['u/a.jpg']);
      expect(addressPhotoPaths({}), isEmpty);
      expect(addressPhotoStoragePath('u1', 'a1', 5, 'jpg'), 'u1/a1-5.jpg');
      expect(maxAddressPhotos, 3);
    });
  });

  group('commande non payee', () {
    final created = DateTime(2026, 12, 9, 10);
    test('temps restant 24 h', () {
      expect(unpaidTimeLeft(created, created), const Duration(hours: 24));
      expect(
        unpaidTimeLeft(created, created.add(const Duration(hours: 25))),
        Duration.zero,
      );
    });
    test('texte du compte a rebours', () {
      expect(
        unpaidCountdownText(const Duration(hours: 23, minutes: 5, seconds: 9)),
        'Annulée automatiquement dans 23 h 05 min 09 s',
      );
      expect(unpaidCountdownText(Duration.zero), 'Annulation en cours…');
      expect(
        unpaidCountdownText(const Duration(minutes: 36, seconds: 13)),
        'Annulée automatiquement dans 00 h 36 min 13 s',
      );
      expect(
        unpaidShortText(const Duration(hours: 3, minutes: 7)),
        '⏱ 03 h 07 min pour payer',
      );
    });
  });

  group('secours et detection', () {
    test('etat de l App', () {
      expect(AppStatus.fromJson(null).bannerText, isNull);
      expect(AppStatus.fromJson({'maintenance': false}).bannerText, isNull);
      expect(
        AppStatus.fromJson({'maintenance': true, 'message': 'Retour 18h'}).bannerText,
        contains('Retour 18h'),
      );
      expect(
        AppStatus.fromJson({'checkout_paused': true}).bannerText,
        contains('commandes'),
      );
    });
    test('limite des rapports d erreur', () {
      final t = ErrorThrottle();
      final now = DateTime(2026, 12, 9, 12);
      expect(t.allow('a', now), isTrue);
      expect(t.allow('a', now.add(const Duration(seconds: 10))), isFalse);
      expect(t.allow('a', now.add(const Duration(seconds: 61))), isTrue);
      final t2 = ErrorThrottle();
      var ok = 0;
      for (var i = 0; i < 20; i++) {
        if (t2.allow('e$i', now)) ok++;
      }
      expect(ok, 10);
    });
    test('bruit reseau ignore', () {
      expect(isNetworkNoise('SocketException: Failed host lookup'), isTrue);
      expect(isNetworkNoise(StateError('vrai bug')), isFalse);
      expect(errorSummary('a\n  b   c'), 'a b c');
    });
    test('raison d annulation', () {
      expect(cancelReasonText('EXPIRED'), contains('24 heures'));
      expect(cancelReasonText('CUSTOMER'), contains('Vous avez annulé'));
      expect(cancelReasonText(null), 'Cette commande a été annulée.');
    });
    test('erreurs de la page etat', () {
      expect(appStatusErrorLabel('owner_only'), 'Réservé au propriétaire.');
      expect(appStatusErrorLabel('admin_only'), contains('administrateurs'));
    });
  });

  group('profil client', () {
    test('telephone', () {
      expect(validateProfilePhone(''), isNull);
      expect(validateProfilePhone('70 12 34 56'), isNull);
      expect(validateProfilePhone('+226 70123456'), isNull);
      expect(validateProfilePhone('1234'), isNotNull);
    });
    test('mot de passe', () {
      expect(validateNewPassword('abc12', 'abc12'), isNotNull);
      expect(validateNewPassword('abcdefgh', 'abcdefgh'), isNotNull);
      expect(validateNewPassword('abcd1234', 'abcd12345'), isNotNull);
      expect(validateNewPassword('abcd1234', 'abcd1234'), isNull);
    });
  });

  group('grille de categories', () {
    test('lignes de la grille', () {
      expect(categoryGridRows(0), 0);
      expect(categoryGridRows(5), 1);
      expect(categoryGridRows(6), 2);
      expect(categoryGridRows(14), 3);
    });
  });

  group('suggestion de reponse', () {
    test('derniere question du client', () {
      expect(lastCustomerQuestion([]), isNull);
      expect(
        lastCustomerQuestion([
          {'mine': false, 'body': 'Bonjour, taille M ?'},
          {'mine': true, 'body': 'Oui'},
          {'mine': false, 'body': '  Livraison demain ? '},
          {'mine': true, 'body': 'Je vérifie'},
        ]),
        'Livraison demain ?',
      );
      expect(lastCustomerQuestion([{'mine': true, 'body': 'x'}]), isNull);
    });
  });

  group('agents de boutique', () {
    final now = DateTime(2026, 12, 10);
    Map<String, dynamic> p(String id, int q, {int res = 0, int low = 0, String? exp, String status = 'ACTIVE'}) => {
          'id': id, 'name': 'P$id', 'status': status, 'low_stock_threshold': low,
          'is_expirable': exp != null, 'expiry_date': exp,
          'inventory': {'quantity': q, 'reserved_quantity': res},
        };
    test('agent stock', () {
      final f = stockAgent([
        p('a', 0), p('b', 5, low: 10), p('c', 100, exp: '2026-12-15'),
        p('d', 100), p('e', 0, status: 'DRAFT'), p('f', 3, res: 3),
      ], now);
      expect(f.map((x) => x.productId), ['a', 'c', 'f', 'b']);
      expect(f.first.title, 'Rupture de stock');
    });
    test('agent promotions', () {
      final f = promoAgent([
        p('a', 0, exp: '2026-12-12'), p('b', 20, exp: '2026-12-12'),
        p('c', 80), p('d', 10),
      ], now);
      expect(f.map((x) => x.productId), ['b', 'c']);
      expect(suggestedDiscount(3), 30);
      expect(suggestedDiscount(10), 20);
      expect(suggestedDiscount(25), 15);
    });
  });

  group('vitrine boutique', () {
    final products = <Map<String, dynamic>>[
      {'id': 'a', 'price': 100, 'compare_at_price': 200,
       'product_sales_stats': {'sold_total': 10, 'reviews_count': 2, 'rating_avg': 5}},
      {'id': 'b', 'price': 90, 'compare_at_price': 100,
       'product_sales_stats': [{'sold_total': 5, 'reviews_count': 2, 'rating_avg': 3}]},
      {'id': 'c', 'price': 50},
    ];
    test('totaux et note', () {
      expect(shopSoldTotal(products), 15);
      expect(shopReviewCount(products), 4);
      expect(shopRating(products), 4.0);
      expect(shopRating([{'id': 'x'}]), isNull);
    });
    test('produits par onglet', () {
      final many = [
        for (var i = 0; i < 9; i++)
          {'id': '$i', 'price': 100, if (i == 7) 'compare_at_price': 200},
      ];
      expect(shopTabProducts(many, 0).length, 6);
      expect(shopTabProducts(many, 1).length, 9);
      expect(shopTabProducts(many, 3).map((p) => p['id']), ['7']);
    });
    test('offres et vacances', () {
      expect(shopOffers(products).map((p) => p['id']), ['a', 'b']);
      final now = DateTime(2026, 12, 10);
      expect(shopOnVacation('2026-12-20', now), isTrue);
      expect(shopOnVacation('2026-12-01', now), isFalse);
      expect(shopOnVacation(null, now), isFalse);
    });
  });

  group('bandeau bons plans', () {
    test('promotions puis moins chers', () {
      final deals = pickDeals([
        {'id': 'a', 'price': 500},
        {'id': 'b', 'price': 900, 'compare_at_price': 1500},
        {'id': 'c', 'price': 100},
        {'id': 'd', 'price': 0},
        {'id': 'e', 'price': 300},
        {'id': 'f', 'price': 200},
      ]);
      expect(deals.map((d) => d['id']), ['b', 'c', 'f', 'e']);
    });
  });

  group('visuels des nouveaux onglets', () {
    test('21 pages dans la barre', () {
      expect(homeStripSlugs.length + 3, 21);
      expect(homeStripSlugs.toSet().length, homeStripSlugs.length);
    });
    test('libelles et images', () {
      expect(shortTypeLabel('mode-femme', 'Mode femme'), 'Femme');
      expect(shortTypeLabel('linge-de-maison', 'Linge de maison'), 'Linge');
      expect(typeEmoji('chaussures-et-sacs'), '👟');
      expect(categoryEmoji('Beurre de karité'), '🧈');
      expect(categoryEmoji('Moustiquaires'), '🦟');
      expect(categoryEmoji('Gaz et réchauds'), '🔥');
      expect(categoryEmoji('Piles et torches'), '🔦');
      expect(categoryEmoji('Réseau'), isNot('🪣'));
    });
  });

  group('onglets bientot perimes et restaurants', () {
    test('jours avant peremption', () {
      final now = DateTime(2026, 12, 9, 15);
      expect(daysUntilExpiry('2026-12-09', now), 0);
      expect(daysUntilExpiry('2026-12-10', now), 1);
      expect(daysUntilExpiry('2027-01-08', now), 30);
      expect(daysUntilExpiry('2026-12-01', now), lessThan(0));
      expect(daysUntilExpiry(null, now), isNull);
      expect(expiryLabel(0), 'Expire aujourd’hui');
      expect(expiryLabel(1), 'Expire demain');
      expect(expiryLabel(12), 'Expire dans 12 jours');
    });

    test('plats disponibles en premier', () {
      final dishes = restaurantDishes({
        'restaurant_menus': [
          {
            'restaurant_menu_items': [
              {'name': 'A', 'active': false, 'sort_order': 0},
              {'name': 'B', 'active': true, 'sort_order': 2},
              {'name': 'C', 'active': true, 'sort_order': 1},
            ],
          },
        ],
      });
      expect(dishes.map((d) => d['name']), ['C', 'B', 'A']);
      expect(dishIsAvailable(dishes.last), isFalse);
      expect(restaurantDishes(const {}), isEmpty);
    });

    test('restaurant suspendu masque', () {
      expect(restaurantIsOpen({'shops': {'status': 'ACTIVE'}}), isTrue);
      expect(restaurantIsOpen({'shops': {'status': 'SUSPENDED'}}), isFalse);
    });
  });

  group('interrupteurs de fonctions', () {
    test('une fonction inconnue reste activée', () {
      expect(FeatureFlags.allOn.isOn('group_buy'), isTrue);
      expect(const FeatureFlags({'group_buy': false}).isOn('flash_sales'), isTrue);
    });

    test('lecture de la réponse du serveur', () {
      final f = FeatureFlags.fromJson({'group_buy': false, 'rfq': true});
      expect(f.isOn('group_buy'), isFalse);
      expect(f.isOn('rfq'), isTrue);
      expect(FeatureFlags.fromJson(null).isOn('rfq'), isTrue);
    });
  });

  group('délai de réponse aux litiges', () {
    final created = DateTime.utc(2026, 12, 1, 8);
    test('délai restant puis dépassé', () {
      expect(disputeDeadlineLabel('OPEN', created.toIso8601String(), DateTime.utc(2026, 12, 1, 20)),
          'Répondre sous 2 j 12 h');
      expect(disputeDeadlineLabel('OPEN', created.toIso8601String(), DateTime.utc(2026, 12, 4, 7, 30)),
          'Répondre sous 30 min');
      expect(disputeDeadlineLabel('UNDER_REVIEW', created.toIso8601String(), DateTime.utc(2026, 12, 5)),
          'Délai de réponse dépassé');
    });
    test('aucun délai pour un litige clos ou une date inconnue', () {
      expect(disputeDeadlineLabel('RESOLVED', created.toIso8601String(), DateTime.utc(2026, 12, 2)), isNull);
      expect(disputeDeadlineLabel('OPEN', null, DateTime.utc(2026, 12, 2)), isNull);
    });
  });

  group('espace propriétaire', () {
    test('liste seulement les vérifications en attente', () {
      final items = ownerTodoItems({'sellers_pending': 2, 'couriers_pending': 0, 'disputes_open': '1'});
      expect(items.length, 2);
      expect(items.first.$2, 2);
      expect(items.last.$3, '/admin/litiges');
      expect(ownerTodoItems(const {}), isEmpty);
    });

    test('chaque interrupteur a un nom lisible', () {
      expect(ownerFeatureLabels['group_buy']!.$1, 'Achat groupé');
      expect(ownerFeatureLabels.length, 23);
    });
  });

  group('points relais', () {
    test('groupe des colis du relais', () {
      expect(relayPackageGroup({'received_at': null, 'collected_at': null}), 'incoming');
      expect(relayPackageGroup({'received_at': '2026-12-10', 'collected_at': null}), 'ready');
      expect(relayPackageGroup({'dropped_at': '2026-12-10', 'received_at': null, 'collected_at': null}), 'to_confirm');
      expect(relayPackageGroup({'received_at': '2026-12-10', 'collected_at': '2026-12-11'}), 'done');
    });
    test('messages d’erreur clairs', () {
      expect(relayErrorLabel(Exception('not_relay_operator')), contains('responsable'));
      expect(relayErrorLabel(Exception('autre')), 'Action impossible. Réessayez.');
    });
  });

  group('confiance de la boutique', () {
    test('phrases affichées seulement quand les chiffres existent', () {
      expect(shopTrustLabels(null), isEmpty);
      expect(shopTrustLabels({'repeat_rate': null, 'reply_hours': null, 'dispute_rate': null}), isEmpty);
      final l = shopTrustLabels({'repeat_rate': 42, 'reply_hours': 0.4, 'dispute_rate': 2});
      expect(l, ['Clients qui reviennent : 42 %', 'Répond en moins d’1 h', 'Litiges : 2 %']);
      expect(shopTrustLabels({'reply_hours': 5.2}), ['Répond en 5 h environ']);
    });
  });

  group('centre d’aide', () {
    test('messages d’erreur et thèmes', () {
      expect(supportErrorLabel(Exception('too_many_open_tickets')), contains('5 demandes'));
      expect(supportErrorLabel(Exception('autre')), 'Action impossible. Réessayez.');
      expect(supportCategories.length, 6);
      expect(supportStatusLabels['ANSWERED'], 'Réponse reçue');
    });
    test('la FAQ ne promet ni retour ni remboursement', () {
      for (final q in supportFaq) {
        expect('${q.$1} ${q.$2}'.toLowerCase(), isNot(contains('rembours')));
        expect('${q.$1} ${q.$2}'.toLowerCase(), isNot(contains('garanti')));
      }
    });
  });

  group('termes interdits', () {
    test('normalisation identique au serveur', () {
      expect(normalizeProhibitedTerm('  Cocaïne '), 'cocaine');
      expect(normalizeProhibitedTerm('Arme à feu'), 'arme a feu');
    });
  });

  group('termes interdits', () {
    test('normalisation identique au serveur', () {
      expect(normalizeProhibitedTerm('  Cocaïne '), 'cocaine');
      expect(normalizeProhibitedTerm('Arme à feu'), 'arme a feu');
    });
  });

  group('hub avantages', () {
    test('regroupe coupons, parrainage et portefeuille', () {
      expect(rewardsHubEntries.map((e) => e.$3),
          ['/mes-coupons', '/parrainage', '/portefeuille']);
    });
  });

  group('prix de livraison propriétaire', () {
    test('résumé lisible', () {
      expect(
          deliveryRuleSummary({
            'min_distance_km': 0,
            'max_distance_km': 5,
            'base_fee': 1000,
            'per_km_fee': 0,
            'per_stop_fee': 0
          }),
          'de 0 à 5 km : 1 000 FCFA de base');
      expect(
          deliveryRuleSummary({
            'min_distance_km': 15,
            'max_distance_km': null,
            'base_fee': 2000,
            'per_km_fee': 100,
            'per_stop_fee': 0
          }),
          'à partir de 15 km : 2 000 FCFA de base + 100 FCFA/km');
    });
    test('messages d\'erreur', () {
      expect(deliveryErrorLabel('distance_invalid'), contains('Distances'));
    });
  });

  group('publicité dans la liste', () {
    test('un produit sponsorisé toutes les 9 cases, sans doublon', () {
      final products = [for (var i = 0; i < 16; i++) {'id': 'p$i'}];
      final ads = [
        {'id': 'p3'},
        {'id': 'a1'},
        {'id': 'a2'},
      ];
      final feed = weaveSponsored(products, ads);
      expect(feed.length, 18);
      expect(feed[8].$1['id'], 'a1');
      expect(feed[8].$2, isTrue);
      expect(feed[17].$1['id'], 'a2');
      expect(feed.where((e) => e.$2).length, 2);
      expect(weaveSponsored(products, const []).length, 16);
    });
  });

  group('conditions générales', () {
    test('ne promettent ni retour ni remboursement garanti', () {
      expect(kTermsText.contains('remboursé intégralement'), isFalse);
      expect(kTermsText.contains('l’acheteur est alors remboursé'), isFalse);
      expect(kTermsText.contains('dans les 7 jours'), isTrue);
      expect(kTermsText.contains('à la charge de l’acheteur'), isTrue);
    });
  });

  group('hub marketing vendeur', () {
    test('masque la publicité quand l\'interrupteur est éteint', () {
      final on = visibleMarketingEntries(const FeatureFlags());
      expect(on.any((e) => e.$3 == '/seller/publicite'), isTrue);
      final off = visibleMarketingEntries(
          const FeatureFlags({'sponsored_ads': false, 'flash_sales': false}));
      expect(off.any((e) => e.$3 == '/seller/publicite'), isFalse);
      expect(off.any((e) => e.$3 == '/seller/ventes-flash'), isFalse);
      expect(off.any((e) => e.$3 == '/seller/coupons'), isTrue);
    });
  });

  group('échantillons et revendeurs', () {
    test('prix de revente et messages', () {
      expect(resalePrice(27500, 1500), 29000);
      expect(sampleErrorLabel('sample_already_requested'), contains('déjà'));
      expect(resellerErrorLabel('margin_invalid'), contains('marge'));
      expect(sampleStatusLabels['ACCEPTED'], contains('boutique'));
    });
  });

  group('retour 7 jours', () {
    test('messages de refus lisibles', () {
      expect(returnErrorLabel('standard_return_window_expired'), contains('7 jours'));
      expect(returnErrorLabel('return_already_open'), contains('déjà'));
    });
  });

  group('forfait vendeur', () {
    test('libellés', () {
      expect(planLabel('MONTHLY'), 'Abonnement mensuel');
      expect(planLabel('PERCENT'), 'Commission en pourcentage');
      expect(planErrorLabel('plan_change_too_soon'), contains('30 jours'));
      expect(planErrorLabel('monthly_not_available'), contains('pas encore'));
    });
  });

  group('tri par prix et budget', () {
    final rows = [
      {'name': 'a', 'price': 5000},
      {'name': 'b', 'price': 1500},
      {'name': 'c', 'price': 27500},
    ];
    test('moins chers d\'abord', () {
      final r = applyPriceFilter(rows, const PriceFilter(sort: PriceSort.cheapest));
      expect(r.map((e) => e['name']), ['b', 'a', 'c']);
    });
    test('plus chers d\'abord', () {
      final r = applyPriceFilter(rows, const PriceFilter(sort: PriceSort.priciest));
      expect(r.first['name'], 'c');
    });
    test('budget min et max', () {
      final r = applyPriceFilter(rows, const PriceFilter(min: 2000, max: 10000));
      expect(r.map((e) => e['name']), ['a']);
    });
    test('noms envoyés à la base', () {
      expect(PriceSort.popular.apiName, 'popular');
      expect(PriceSort.cheapest.apiName, 'cheapest');
      expect(PriceSort.recent.apiName, 'recent');
    });
    test('par défaut rien ne change', () {
      const f = PriceFilter();
      expect(f.isDefault, isTrue);
      expect(applyPriceFilter(rows, f).length, 3);
      expect(f.copyWith(min: 1, max: 2).copyWith(clearBudget: true).hasBudget, isFalse);
    });
  });

  group('confirmation paiement à la livraison', () {
    test('messages d\'erreur', () {
      expect(codConfirmErrorLabel('order_not_owned'), contains('pas la vôtre'));
      expect(codConfirmErrorLabel('autre'), contains('Réessayez'));
    });
  });

  group('commande à payer à la livraison', () {
    test('à payer à la livraison tant que la boutique n\'a pas accepté', () {
      final o = {'status': 'PAID', 'awaiting_cash': true};
      expect(orderStatusLabel(o), 'À payer à la livraison');
      expect(OrderBucket.of(o), OrderBucket.pay);
    });
    test('livreur en route : « À recevoir », plus « en attente de paiement »', () {
      final o = {'status': 'IN_TRANSIT', 'awaiting_cash': true};
      expect(orderStatusLabel(o), 'En cours de livraison · à payer à la livraison');
      expect(OrderBucket.of(o), OrderBucket.receiving);
      final p = {'status': 'PREPARING', 'awaiting_cash': true};
      expect(OrderBucket.of(p), OrderBucket.preparing);
    });
    test('payée en ligne : inchangé', () {
      final o = {'status': 'PAID'};
      expect(orderStatusLabel(o), 'Payée');
      expect(OrderBucket.of(o), OrderBucket.preparing);
    });
  });

  group('règle vendeur paiement à la livraison', () {
    test('non confirmée : ne pas expédier', () {
      expect(sellerCodLine({'cod_confirmed': false}), contains('ne pas expédier'));
    });
    test('confirmée', () {
      expect(sellerCodLine({'cod_confirmed': true}), contains('confirmée'));
    });
    test('commande en ligne : rien', () {
      expect(sellerCodLine({}), isNull);
    });
  });

  group('offre de lancement vendeur', () {
    test('0 % : message de lancement', () {
      expect(launchOfferText(0), contains('0 % de commission'));
    });
    test('commission fixée : plus de message', () {
      expect(launchOfferText(5), isNull);
    });
  });
}
