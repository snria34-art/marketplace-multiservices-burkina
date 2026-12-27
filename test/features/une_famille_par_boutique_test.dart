import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:marketplace_multiservices_burkina/features/seller/presentation/widgets/shop_family_picker.dart';

final _families = [
  {'id': 'beaute', 'name': 'Beauté, hygiène et soins', 'slug': 'beaute-hygiene-et-soins'},
  {'id': 'cheveux', 'name': 'Cheveux, mèches et perruques', 'slug': 'cheveux-meches-et-perruques'},
  {'id': 'femme', 'name': 'Mode femme', 'slug': 'mode-femme'},
  {'id': 'homme', 'name': 'Mode homme', 'slug': 'mode-homme'},
  {'id': 'sacs', 'name': 'Chaussures et sacs', 'slug': 'chaussures-et-sacs'},
];

Map<String, dynamic> _cat(String id, String name, String family) =>
    {'id': id, 'name': name, 'family_id': family};

final _categories = [
  _cat('creme', 'Cosmétiques', 'beaute'),
  _cat('parfum', 'Parfums', 'beaute'),
  _cat('meche', 'Mèches et perruques', 'cheveux'),
  _cat('robe', 'Robes', 'femme'),
  _cat('chemise', 'Chemises et t-shirts', 'homme'),
  _cat('sac', 'Sacs', 'sacs'),
];

final _mixes = {
  'femme': {'homme'},
  'homme': {'femme'},
};

void main() {
  group('catalogue d’une famille', () {
    test('cosmétiques : pas de mèches, pas de famille proche', () {
      final c = buildFamilyCatalogue(
          familyId: 'beaute', families: _families, categories: _categories, mixes: _mixes);
      expect(c.main.map((e) => e['id']), ['creme', 'parfum']);
      expect(c.companions, isEmpty);
      expect(c.allowedIds.contains('meche'), isFalse);
    });

    test('vêtements : femme et homme ensemble, jamais les sacs', () {
      final c = buildFamilyCatalogue(
          familyId: 'femme', families: _families, categories: _categories, mixes: _mixes);
      expect(c.main.map((e) => e['id']), ['robe']);
      expect(c.companions.single.$1['id'], 'homme');
      expect(c.allowedIds, {'robe', 'chemise'});
      expect(c.allowedIds.contains('sac'), isFalse);
    });

    test('anciennes catégories hors famille restent cochées', () {
      final c = buildFamilyCatalogue(
          familyId: 'femme',
          families: _families,
          categories: _categories,
          mixes: _mixes,
          initial: {'robe', 'sac'});
      expect(c.legacy.map((e) => e['id']), ['sac']);
      expect(defaultFamilySelection(catalogue: c, isCurrentFamily: true, initial: {'robe', 'sac'}),
          {'robe', 'sac'});
    });

    test('nouvelle famille : tout son catalogue coché', () {
      final c = buildFamilyCatalogue(
          familyId: 'beaute', families: _families, categories: _categories, mixes: _mixes);
      expect(defaultFamilySelection(catalogue: c, isCurrentFamily: false), {'creme', 'parfum'});
    });
  });

  testWidgets('choisir une famille puis enregistrer son catalogue', (tester) async {
    ShopFamilyChoice? result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              result = await showShopFamilyPicker(context,
                  families: _families, categories: _categories, mixes: _mixes, firstTime: true);
            },
            child: const Text('ouvrir'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('ouvrir'));
    await tester.pumpAndSettle();

    expect(find.text('Famille de la boutique'), findsOneWidget);
    await tester.tap(find.text('Beauté, hygiène et soins'));
    await tester.pumpAndSettle();

    expect(find.text('Cosmétiques'), findsOneWidget);
    expect(find.text('Parfums'), findsOneWidget);
    expect(find.text('Mèches et perruques'), findsNothing);

    await tester.tap(find.text('Parfums'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enregistrer (1)'));
    await tester.pumpAndSettle();

    expect(result?.familyId, 'beaute');
    expect(result?.categoryIds, {'creme'});
  });
}
