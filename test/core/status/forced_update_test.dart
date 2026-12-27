import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/core/status/app_status.dart';
import 'package:marketplace_multiservices_burkina/core/status/forced_update.dart';

void main() {
  group('isUpdateRequired', () {
    test('bloque une version Android plus ancienne que le minimum', () {
      expect(
        isUpdateRequired(isAndroid: true, appBuild: 1005, minAndroidBuild: 1010),
        isTrue,
      );
    });

    test('laisse passer la version minimale et les plus récentes', () {
      expect(
        isUpdateRequired(isAndroid: true, appBuild: 1010, minAndroidBuild: 1010),
        isFalse,
      );
      expect(
        isUpdateRequired(isAndroid: true, appBuild: 1020, minAndroidBuild: 1010),
        isFalse,
      );
    });

    test('ne bloque jamais hors Android', () {
      expect(
        isUpdateRequired(isAndroid: false, appBuild: 1, minAndroidBuild: 1010),
        isFalse,
      );
    });

    test('ne bloque pas quand le build ou le minimum est inconnu (0)', () {
      expect(
        isUpdateRequired(isAndroid: true, appBuild: 0, minAndroidBuild: 1010),
        isFalse,
      );
      expect(
        isUpdateRequired(isAndroid: true, appBuild: 5, minAndroidBuild: 0),
        isFalse,
      );
    });
  });

  test('lit la version Android minimale renvoyée par le serveur', () {
    expect(AppStatus.fromJson(null).minAndroidBuild, 0);
    expect(AppStatus.fromJson({'min_android_build': 1012}).minAndroidBuild, 1012);
    expect(AppStatus.fromJson({'min_android_build': '1012'}).minAndroidBuild, 1012);
    expect(AppStatus.fromJson({'min_android_build': -3}).minAndroidBuild, 0);
  });
}
