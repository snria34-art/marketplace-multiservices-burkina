import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:marketplace_multiservices_burkina/features/catalog/data/review_tags.dart';
import 'package:marketplace_multiservices_burkina/features/catalog/presentation/widgets/rating_summary.dart';

void main() {
  group('note affichée', () {
    test('sans avis : « Pas encore d’avis », jamais de note', () {
      expect(ratingOrNull(null, 0), isNull);
      expect(ratingOrNull(5, 0), isNull, reason: 'une moyenne sans avis est ignorée');
      expect(ratingOrNull(null, 3), isNull);
      expect(ratingSummaryLabel(null, 0), 'Pas encore d’avis');
      expect(ratingSummaryLabel(5, null), 'Pas encore d’avis');
    });

    test('un seul avis : la vraie note et « 1 avis »', () {
      expect(ratingSummaryLabel(4, 1), '4,0 · 1 avis');
      expect(ratingSummaryLabel('5.00', 1), '5,0 · 1 avis');
    });

    test('plusieurs avis : moyenne à une décimale et nombre', () {
      expect(ratingSummaryLabel(4.26, 12), '4,3 · 12 avis');
      expect(ratingSummaryLabel(4.6, 1234), '4,6 · 1,2 k avis');
      expect(ratingSummaryLabel(4.6, 42900), '4,6 · 43 k avis');
    });

    test('étoiles au demi près', () {
      expect(starIconsFor(4.0), [
        Icons.star, Icons.star, Icons.star, Icons.star, Icons.star_border,
      ]);
      expect(starIconsFor(3.5), [
        Icons.star, Icons.star, Icons.star, Icons.star_half, Icons.star_border,
      ]);
      expect(starIconsFor(4.2), [
        Icons.star, Icons.star, Icons.star, Icons.star, Icons.star_border,
      ]);
      expect(starIconsFor(1.0).where((i) => i == Icons.star).length, 1);
    });
  });

  group('widget RatingSummary', () {
    testWidgets('aucune étoile quand il n’y a pas d’avis', (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: RatingSummary(rating: null, count: 0)),
      ));
      expect(find.text('Pas encore d’avis'), findsOneWidget);
      expect(find.byIcon(Icons.star), findsNothing);
      expect(find.byIcon(Icons.star_border), findsNothing);
    });

    testWidgets('un avis à 5 étoiles affiche aussi « 1 avis »', (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: RatingSummary(rating: 5, count: 1)),
      ));
      expect(find.byIcon(Icons.star), findsNWidgets(5));
      expect(find.text('5,0 · 1 avis'), findsOneWidget);
    });
  });

  testWidgets('écran étroit : la note passe à la ligne sans déborder', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 110,
            child: RatingSummary(rating: 4.3, count: 1234, size: 16),
          ),
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
    expect(find.text('4,3 · 1,2 k avis'), findsOneWidget);
  });

  group('choix de la note', () {
    testWidgets('aucune étoile choisie d’avance', (tester) async {
      int? picked;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => StarRatingPicker(
              value: picked,
              onChanged: (v) => setState(() => picked = v),
            ),
          ),
        ),
      ));
      expect(find.byIcon(Icons.star), findsNothing);
      expect(find.text('Touchez une étoile pour noter'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('star-3')));
      await tester.pump();
      expect(picked, 3);
      expect(find.byIcon(Icons.star), findsNWidgets(3));
      expect(find.text('3 sur 5 : correct'), findsOneWidget);
    });
  });

  test('messages de refus d’un avis', () {
    expect(
      reviewErrorMessage(Exception('cannot_review_own_shop')),
      'Vous ne pouvez pas noter votre propre boutique ni ses articles.',
    );
    expect(
      reviewErrorMessage('review_already_exists'),
      'Vous avez déjà donné votre avis sur cet article.',
    );
    expect(reviewErrorMessage('review_requires_delivered_purchase'),
        contains('Seuls les clients'));
  });
}
