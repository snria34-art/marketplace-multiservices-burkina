import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/core/format/display_name.dart';

void main() {
  test('le nom présenté est le prénom suivi du nom', () {
    expect(
      nomPresentable(
        firstName: 'Karidia',
        lastName: 'Sanou',
        displayName: 'adjasanou052@gmail.com',
      ),
      'Karidia Sanou',
    );
  });

  test('sans prénom ni nom, le nom affiché sert', () {
    expect(nomPresentable(displayName: 'Awa Boutique'), 'Awa Boutique');
  });

  test('une adresse e-mail n’est jamais présentée comme un nom', () {
    expect(nomPresentable(displayName: 'adjasanou052@gmail.com'), isNull);
    expect(nomPresentable(firstName: '  ', lastName: null), isNull);
    expect(nomPresentable(), isNull);
  });

  test('le champ « Nom affiché » reste vide quand il contient un e-mail', () {
    expect(champNomAffiche('adjasanou052@gmail.com'), '');
    expect(champNomAffiche('  Awa  '), 'Awa');
    expect(champNomAffiche(null), '');
  });
}
