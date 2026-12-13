import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/notifications/presentation/notifications_page.dart';
import 'package:marketplace_multiservices_burkina/features/tax/data/monthly_csv.dart';

void main() {
  test('IFU : 8 chiffres + 1 lettre, saisie nettoyée', () {
    expect(normalizeIfu(' ifu : 00012345-a '), '00012345A');
    expect(isValidIfu('00012345A'), isTrue);
    expect(isValidIfu('0001 2345 a'), isTrue);
    expect(isValidIfu('1234567'), isFalse);
    expect(isValidIfu('123456789'), isFalse);
    expect(isValidIfu(null), isFalse);
  });

  test('CSV du mois : séparateur ;, BOM, montants entiers, total', () {
    final csv = buildMonthlyCsv({
      'month': '2026-12',
      'vat_rate': 18,
      'deadline': '15/01/2027',
      'company': {'name': 'Marketplace; Burkina', 'ifu': '00099999Z'},
      'rows': [
        {
          'name': 'Épicerie Démo', 'ifu': '00012345A', 'ifu_status': 'VERIFIED', 'regime': 'RNI',
          'vat_registered': true, 'orders': 1, 'online_ttc': 55000, 'counter_ttc': 0, 'refunds': 0,
          'net_sales_ttc': 55000, 'ht': 46610.2, 'vat': 8389.8, 'commissions': 0, 'payouts': 0,
        },
      ],
      'totals': {'orders': 1, 'online_ttc': 55000, 'net_sales_ttc': 55000, 'vat': 8390},
      'payments': {'CINETPAY': 56000},
    });
    expect(csv.startsWith('﻿'), isTrue);
    expect(csv, contains('"Marketplace; Burkina"'));
    expect(csv, contains('Épicerie Démo;00012345A;Vérifié;;Réel normal (RNI);oui;1;55000;0;0;0;0;55000;46610;8390;0;0'));
    expect(csv, contains('TOTAL;'));
    expect(csv, contains('Encaissements CINETPAY;56000'));
  });

  test('notification IFU → informations fiscales', () {
    expect(notificationRouteFor({'type': 'ifu_rejected', 'data': {'seller': true}}), '/seller/fiscal');
  });
}
