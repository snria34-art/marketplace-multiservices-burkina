import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/catalog/presentation/widgets/catalog_photos.dart';

void main() {
  test('chaque photo listée existe et a sa licence', () {
    final credits =
        (jsonDecode(File('assets/catalog/credits.json').readAsStringSync())
                as List)
            .cast<Map<String, dynamic>>();
    expect(credits, isNotEmpty);
    for (final c in credits) {
      final path = catalogPhotoAsset(c['slug'] as String);
      expect(path, isNotNull, reason: c['slug'] as String);
      expect(File(path!).existsSync(), isTrue, reason: path);
      expect((c['licence'] as String).isNotEmpty, isTrue);
    }
  });

  test("chaque photo d'article d'exemple existe et a sa licence", () {
    final credits =
        (jsonDecode(
                  File(
                    'assets/catalog/credits_articles.json',
                  ).readAsStringSync(),
                )
                as List)
            .cast<Map<String, dynamic>>();
    expect(credits, isNotEmpty);
    for (final c in credits) {
      expect(
        File(c['image'] as String).existsSync(),
        isTrue,
        reason: c['image'] as String,
      );
      expect((c['file'] as String).isNotEmpty, isTrue);
      expect((c['licence'] as String).isNotEmpty, isTrue);
    }
  });

  test('pas de photo pour un rayon inconnu', () {
    expect(catalogPhotoAsset('inconnu'), isNull);
    expect(catalogPhotoAsset(null), isNull);
  });
}
