import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/core/media/safe_media_picker.dart';
import 'package:marketplace_multiservices_burkina/core/navigation/root_back_scope.dart';

void main() {
  group('shouldReturnHome', () {
    test('une page seule (onglet, lien) revient à l’accueil', () {
      expect(shouldReturnHome(location: '/moi', routeCanPop: false), isTrue);
      expect(shouldReturnHome(location: '/orders/42', routeCanPop: false), isTrue);
    });

    test('à l’accueil, le bouton retour ferme l’App', () {
      expect(shouldReturnHome(location: '/', routeCanPop: false), isFalse);
    });

    test('une page empilée revient simplement en arrière', () {
      expect(shouldReturnHome(location: '/moi', routeCanPop: true), isFalse);
    });
  });

  test('message clair quand l’appareil photo est refusé', () {
    expect(
      mediaPickErrorMessage('camera_access_denied'),
      'Autorisez l’appareil photo dans les paramètres du téléphone.',
    );
    expect(mediaPickErrorMessage('photo_access_denied'), contains('photos'));
    expect(mediaPickErrorMessage('autre'), contains('Réessayez'));
  });
}
