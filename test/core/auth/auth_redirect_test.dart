import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/core/auth/auth_redirect.dart';

void main() {
  group('webAppBase', () {
    test('Vercel : base « / »', () {
      final base = webAppBase(
        Uri.parse('https://app.example.bf/auth/recovery?code=1#/auth'),
        'https://app.example.bf/',
      );
      expect(base.toString(), 'https://app.example.bf/');
      expect(base.resolve('auth/recovery').toString(),
          'https://app.example.bf/auth/recovery');
    });

    test('GitHub Pages : base du sous-dossier', () {
      final base = webAppBase(
        Uri.parse('https://user.github.io/marketplace-multiservices-burkina/#/auth'),
        'https://user.github.io/marketplace-multiservices-burkina/',
      );
      expect(base.toString(),
          'https://user.github.io/marketplace-multiservices-burkina/');
    });

    test('sans base ou base d’une autre origine : racine du site', () {
      final location = Uri.parse('http://localhost:8080/page?x=1');
      expect(webAppBase(location, null).toString(), 'http://localhost:8080/');
      expect(webAppBase(location, 'https://evil.example/').toString(),
          'http://localhost:8080/');
    });

    test('base sans « / » final : dossier parent, sans requête', () {
      final base = webAppBase(
        Uri.parse('https://app.example.bf/app/index.html'),
        'https://app.example.bf/app/index.html?v=2#x',
      );
      expect(base.toString(), 'https://app.example.bf/app/');
    });
  });
}
