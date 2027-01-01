import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/core/routing/route_access.dart';
import 'package:marketplace_multiservices_burkina/features/catalog/data/product_qr.dart';
import 'package:marketplace_multiservices_burkina/features/catalog/presentation/product_qr_card.dart';
import 'package:marketplace_multiservices_burkina/features/catalog/presentation/product_qr_sheet.dart';
import 'package:material_ui/material_ui.dart';

const _id = '3f1c2a4b-5d6e-4f70-8a9b-0c1d2e3f4a5b';
const _site = 'https://snria34-art.github.io/marketplace-multiservices-burkina/';

void main() {
  group('lien du code QR', () {
    test('mène à la fiche sur le site, lisible par tout appareil photo', () {
      expect(productQrLink(_id), '$_site#/product/$_id');
      expect(productQrPosterLink(_id), '$_site#/affiche/$_id');
      expect(
        productQrLink(_id, base: 'https://exemple.bf'),
        'https://exemple.bf/#/product/$_id',
      );
    });
  });

  group('lecture d’un code scanné', () {
    test('accepte le lien du site, avec ou sans #', () {
      expect(productIdFromScan(productQrLink(_id)), _id);
      expect(productIdFromScan('  $_site#/product/$_id  '), _id);
      expect(productIdFromScan('${_site}product/$_id'), _id);
      expect(
        productIdFromScan('$_site#/product/${_id.toUpperCase()}'),
        _id,
      );
    });

    test('accepte le lien de l’App', () {
      expect(productIdFromScan('marketplaceburkina://product/$_id'), _id);
    });

    test('refuse tout code qui mène ailleurs', () {
      for (final raw in [
        '',
        'bonjour',
        _id,
        'BILLET:$_id',
        'http://snria34-art.github.io/marketplace-multiservices-burkina/#/product/$_id',
        'https://pirate.example/#/product/$_id',
        'https://snria34-art.github.io.pirate.example/marketplace-multiservices-burkina/#/product/$_id',
        'https://snria34-art.github.io/autre-depot/#/product/$_id',
        '$_site#/orders/$_id',
        '$_site#/product/pas-un-numero',
        '$_site#/product/$_id/../../admin',
        '$_site#/product/$_id/extra',
        'marketplaceburkina://orders/$_id',
        'javascript:alert(1)',
      ]) {
        expect(productIdFromScan(raw), isNull, reason: raw);
      }
    });
  });

  test('nom du fichier de l’affiche', () {
    expect(productQrFileName('Riz parfumé 25 kg'), 'qr-riz-parfume-25-kg.png');
    expect(productQrFileName(''), 'qr-article.png');
  });

  test('le scanner et l’affiche s’ouvrent sans compte', () {
    expect(routeRequiresAuthentication('/scanner'), isFalse);
    expect(routeRequiresAuthentication('/affiche/$_id'), isFalse);
  });

  testWidgets('carte du code QR : boutique, nom, prix et consigne',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: ProductQrCard(
              productId: _id,
              name: 'Riz parfumé 25 kg',
              price: 18500,
              shopName: 'Boutique Awa',
            ),
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('product-qr-code')), findsOneWidget);
    expect(find.text('Boutique Awa'), findsOneWidget);
    expect(find.text('Riz parfumé 25 kg'), findsOneWidget);
    expect(find.text('18 500 FCFA'), findsOneWidget);
    expect(
      find.text('Scannez avec l’appareil photo pour voir l’article'),
      findsOneWidget,
    );
  });

  Future<void> openSheet(WidgetTester tester, String status) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showProductQrSheet(
                context,
                productId: _id,
                name: 'Pagne wax',
                price: 7000,
                shopName: 'Chez Fatou',
                status: status,
              ),
              child: const Text('ouvrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('ouvrir'));
    await tester.pumpAndSettle();
  }

  testWidgets('fenêtre du vendeur : code, affiche, lien et WhatsApp',
      (tester) async {
    await openSheet(tester, 'ACTIVE');
    expect(find.text('Code QR de l’article'), findsOneWidget);
    expect(find.byKey(const ValueKey('product-qr-code')), findsOneWidget);
    expect(find.text('Imprimer ou télécharger'), findsOneWidget);
    expect(find.text('Copier le lien'), findsOneWidget);
    expect(find.text('WhatsApp'), findsOneWidget);
    expect(find.byKey(const ValueKey('product-qr-not-on-sale')), findsNothing);
  });

  testWidgets('fenêtre du vendeur : avertit quand l’article n’est pas en vente',
      (tester) async {
    await openSheet(tester, 'PENDING_REVIEW');
    expect(find.byKey(const ValueKey('product-qr-not-on-sale')), findsOneWidget);
  });
}
