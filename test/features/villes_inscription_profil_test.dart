import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/account/presentation/account_page.dart'
    show profileDisplayName;
import 'package:marketplace_multiservices_burkina/features/account/presentation/profile_page.dart'
    show editableDisplayName;
import 'package:marketplace_multiservices_burkina/features/auth/presentation/customer_details.dart';
import 'package:marketplace_multiservices_burkina/features/geo/geo_picker.dart'
    show selectionFromCity;
import 'package:marketplace_multiservices_burkina/features/geo/geo_repository.dart';
import 'package:marketplace_multiservices_burkina/features/geo/villes_page.dart';

Map<String, dynamic> _row(int id, String name, String kind, String province,
        String region) =>
    {
      'id': id,
      'name': name,
      'kind': kind,
      'province_id': id * 10,
      'bf_provinces': {
        'name': province,
        'bf_regions': {'name': region},
      },
    };

void main() {
  group('Liste unique des villes', () {
    // Reçues dans le désordre (comme la base les renvoyait : de Z à A).
    final cities = parseCityRows([
      _row(1, 'Ziniaré', 'URBAINE', 'Oubritenga', 'Plateau-Central'),
      _row(2, 'Dandé', 'RURALE', 'Houet', 'Hauts-Bassins'),
      _row(3, 'Bobo-Dioulasso', 'URBAINE_STATUT_PARTICULIER', 'Houet',
          'Hauts-Bassins'),
      _row(4, 'Bama', 'RURALE', 'Houet', 'Hauts-Bassins'),
      _row(5, 'Éguéma', 'RURALE', 'Test', 'Test'),
      _row(6, 'Ouagadougou', 'URBAINE_STATUT_PARTICULIER', 'Kadiogo',
          'Centre'),
    ]);

    test('toutes les villes de A à Z, accents ignorés', () {
      expect(cities.map((c) => c.commune.name).toList(), [
        'Bama',
        'Bobo-Dioulasso',
        'Dandé',
        'Éguéma',
        'Ouagadougou',
        'Ziniaré',
      ]);
    });

    test('une lettre par groupe, « É » rangé avec « E »', () {
      final entries = buildCityEntries(cities);
      expect(
        [
          for (final e in entries)
            if (e.letter != null) e.letter,
        ],
        ['B', 'D', 'E', 'O', 'Z'],
      );
      expect(entries.length, 11); // 5 lettres + 6 villes
    });

    test('l\'alphabet saute à la bonne lettre', () {
      final entries = buildCityEntries(cities);
      expect(offsetOfLetter(entries, 'B'), 0);
      // B + Bama + Bobo-Dioulasso
      expect(offsetOfLetter(entries, 'D'),
          kCityHeaderHeight + 2 * kCityRowHeight);
      expect(offsetOfLetter(entries, 'X'), -1);
    });

    test('recherche par ville, province ou région, sans accents', () {
      expect(filterCities(cities, 'bobo').map((c) => c.commune.name),
          ['Bobo-Dioulasso']);
      expect(filterCities(cities, 'eguema').map((c) => c.commune.name),
          ['Éguéma']);
      expect(filterCities(cities, 'houet').length, 3);
      expect(filterCities(cities, '').length, 6);
    });

    test('Ouagadougou et Bobo-Dioulasso sont les grandes villes', () {
      expect(
        cities.where((c) => c.isBigCity).map((c) => c.commune.name),
        ['Bobo-Dioulasso', 'Ouagadougou'],
      );
      final bobo = cities[1];
      expect(bobo.where, 'Province Houet · Hauts-Bassins');
    });

    test('la ville choisie garde sa province et sa région', () {
      final g = selectionFromCity(cities[1]);
      expect(g.commune.name, 'Bobo-Dioulasso');
      expect(g.province.name, 'Houet');
      expect(g.region.name, 'Hauts-Bassins');
    });
  });

  group('Secteurs de 1 à N', () {
    test('rangés de 1 à 33 même reçus de 33 à 1', () {
      final sectors = [
        for (var n = 33; n >= 1; n--)
          GeoItem(id: n, name: 'Secteur $n', number: n),
      ];
      expect(sortSectors(sectors).map((s) => s.number).take(3), [1, 2, 3]);
      expect(sortSectors(sectors).last.number, 33);
    });

    test('la base est lue dans l\'ordre croissant (A à Z, 1 à N)', () {
      final source =
          File('lib/features/geo/geo_repository.dart').readAsStringSync();
      final orders = RegExp(r"\.order\('[a-z_]+'([^)]*)\)").allMatches(source);
      expect(orders, isNotEmpty);
      for (final m in orders) {
        expect(m.group(1), contains('ascending: true'),
            reason: 'Sans ascending: true, la base renvoie de Z à A.');
      }
    });
  });

  group('Messages avec bouton', () {
    test('ne restent pas affichés sur tous les écrans', () {
      final files = Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'));
      for (final f in files) {
        final lines = f.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          if (!lines[i].contains('SnackBarAction(')) continue;
          final before = lines.sublist(i - 8 < 0 ? 0 : i - 8, i + 1).join('\n');
          expect(before, contains('persist: false'),
              reason: '${f.path}:${i + 1} : message avec bouton sans persist: false');
        }
      }
    });
  });

  group('Inscription : nom et adresse', () {
    final bobo = parseCityRows([
      _row(3, 'Bobo-Dioulasso', 'URBAINE_STATUT_PARTICULIER', 'Houet',
          'Hauts-Bassins'),
    ]).single;

    CustomerDetails details({
      String first = 'Awa',
      String last = 'Ouédraogo',
      String phone = '70 12 34 56',
      String line = 'Derrière le marché',
      bool withCity = true,
    }) =>
        CustomerDetails(
          firstName: first,
          lastName: last,
          phone: phone,
          addressLine: line,
          geo: withCity
              ? selectionFromCity(bobo,
                  sector: const GeoItem(id: 12, name: 'Secteur 12', number: 12))
              : null,
        );

    test('prénom, nom, ville, adresse et téléphone obligatoires', () {
      expect(customerDetailsError(details()), isNull);
      expect(customerDetailsError(details(first: '')),
          'Indiquez votre prénom et votre nom.');
      expect(customerDetailsError(details(withCity: false)),
          'Choisissez votre ville.');
      expect(customerDetailsError(details(line: '')),
          'Indiquez votre adresse (quartier, rue, repère).');
      expect(customerDetailsError(details(phone: '12')), isNotNull);
      // Adresse déjà enregistrée : seul le nom est demandé.
      expect(
          customerDetailsError(details(withCity: false, line: ''),
              withAddress: false),
          isNull);
    });

    test('envoyés au serveur à la création du compte', () {
      final meta = signUpDetailsMetadata(details(first: ' Awa '));
      expect(meta['first_name'], 'Awa');
      expect(meta['last_name'], 'Ouédraogo');
      expect(meta['address_city'], 'Bobo-Dioulasso');
      expect(meta['address_province'], 'Houet');
      expect(meta['address_region'], 'Hauts-Bassins');
      expect(meta['address_sector'], 'Secteur 12');
      expect(meta['address_line'], 'Derrière le marché');
      expect(meta['address_phone'], '+22670123456');
      expect(meta.containsKey('display_name'), isFalse);
    });

    test('« Complétez votre profil » seulement si nom ou adresse manquent', () {
      expect(
          needsProfileCompletion(
              firstName: 'Awa', lastName: 'O', addressCount: 1),
          isFalse);
      expect(
          needsProfileCompletion(
              firstName: '', lastName: 'O', addressCount: 1),
          isTrue);
      expect(
          needsProfileCompletion(
              firstName: 'Awa', lastName: 'O', addressCount: 0),
          isTrue);
    });
  });

  group('Mon profil', () {
    test('l\'e-mail n\'est plus proposé comme nom affiché', () {
      expect(editableDisplayName('awa@gmail.com', 'awa@gmail.com'), '');
      expect(editableDisplayName('AWA@gmail.com ', 'awa@gmail.com'), '');
      expect(editableDisplayName('Boutique Awa', 'awa@gmail.com'),
          'Boutique Awa');
      expect(editableDisplayName(null, 'awa@gmail.com'), '');
    });

    test('prénom et nom passent avant un e-mail', () {
      expect(
          profileDisplayName({
            'display_name': 'awa@gmail.com',
            'first_name': 'Awa',
            'last_name': 'Ouédraogo',
          }),
          'Awa Ouédraogo');
      expect(profileDisplayName({'display_name': 'awa@gmail.com'}),
          'awa@gmail.com');
    });
  });

  group('Vérification après la connexion', () {
    test('une base qui ne répond pas ne bloque pas : on laisse passer', () async {
      final never = Completer<bool>().future;
      final result = await boundedProfileCheck(() => never,
          timeout: const Duration(milliseconds: 50));
      expect(result, isFalse);
    });

    test('une erreur de lecture laisse passer', () async {
      expect(await boundedProfileCheck(() async => throw Exception('réseau')),
          isFalse);
    });

    test('la réponse de la base est gardée quand elle arrive à temps', () async {
      expect(await boundedProfileCheck(() async => true), isTrue);
      expect(await boundedProfileCheck(() async => false), isFalse);
    });
  });
}
