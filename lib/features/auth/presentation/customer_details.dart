import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show SupabaseClient;

import '../../../core/format/input_parse.dart';
import '../../geo/geo_picker.dart';
import '../../geo/geo_repository.dart';

/// Ce que le client donne à l'inscription : prénom, nom et adresse.
class CustomerDetails {
  const CustomerDetails({
    required this.firstName,
    required this.lastName,
    required this.phone,
    required this.addressLine,
    required this.geo,
  });

  final String firstName;
  final String lastName;

  /// Téléphone de livraison, tel que saisi.
  final String phone;

  /// Quartier, rue, repère.
  final String addressLine;
  final GeoSelection? geo;

  String get fullName => '${firstName.trim()} ${lastName.trim()}'.trim();

  /// Numéro au format +226…, ou null s'il est invalide.
  String? get normalizedPhone => normalizeBurkinaPhone(phone);
}

/// Message à montrer si un champ manque, sinon null.
/// [withAddress] : faux quand le client a déjà une adresse enregistrée.
String? customerDetailsError(CustomerDetails d, {bool withAddress = true}) {
  if (d.firstName.trim().length < 2 || d.lastName.trim().length < 2) {
    return 'Indiquez votre prénom et votre nom.';
  }
  if (!withAddress) return null;
  if (d.geo == null) return 'Choisissez votre ville.';
  if (d.addressLine.trim().length < 3) {
    return 'Indiquez votre adresse (quartier, rue, repère).';
  }
  if (d.normalizedPhone == null) return phoneHelpText;
  return null;
}

/// Données envoyées à la création du compte : le serveur les range dans le
/// profil et en fait l'adresse par défaut.
Map<String, dynamic> signUpDetailsMetadata(CustomerDetails d) {
  final geo = d.geo;
  return {
    'first_name': d.firstName.trim(),
    'last_name': d.lastName.trim(),
    if (geo != null) ...{
      'address_city': geo.commune.name,
      'address_region': geo.region.name,
      'address_province': geo.province.name,
      if (geo.sector != null) 'address_sector': geo.sector!.name,
    },
    'address_line': d.addressLine.trim(),
    if (d.normalizedPhone != null) 'address_phone': d.normalizedPhone,
  };
}

/// Après la connexion : faut-il demander le nom ou l'adresse ?
bool needsProfileCompletion({
  String? firstName,
  String? lastName,
  required int addressCount,
}) {
  final hasName = (firstName ?? '').trim().isNotEmpty &&
      (lastName ?? '').trim().isNotEmpty;
  return !hasName || addressCount == 0;
}

/// Délai maximal de la vérification du profil juste après la connexion.
const profileCheckTimeout = Duration(seconds: 5);

/// Vérification bornée dans le temps : si la base tarde ou répond une
/// erreur, on laisse passer (jamais bloqué après la connexion).
Future<bool> boundedProfileCheck(
  Future<bool> Function() check, {
  Duration timeout = profileCheckTimeout,
}) async {
  try {
    return await check().timeout(timeout);
  } catch (_) {
    return false;
  }
}

/// Prénom, nom ou adresse manquants, d'après la base (sans délai : à
/// appeler à travers [boundedProfileCheck]).
Future<bool> fetchProfileIncomplete(SupabaseClient client, String userId) async {
  final row = await client
      .from('profiles')
      .select('first_name,last_name')
      .eq('id', userId)
      .maybeSingle();
  final addresses = await client
      .from('delivery_addresses')
      .select('id')
      .eq('customer_id', userId)
      .limit(1);
  return needsProfileCompletion(
    firstName: row?['first_name']?.toString(),
    lastName: row?['last_name']?.toString(),
    addressCount: (addresses as List).length,
  );
}

/// Champs prénom, nom, ville, adresse et téléphone (inscription et
/// « Complétez votre profil »).
class CustomerDetailsFields extends StatelessWidget {
  const CustomerDetailsFields({
    super.key,
    required this.firstName,
    required this.lastName,
    required this.phone,
    required this.addressLine,
    required this.onGeoChanged,
    this.withAddress = true,
  });

  final TextEditingController firstName;
  final TextEditingController lastName;
  final TextEditingController phone;
  final TextEditingController addressLine;
  final ValueChanged<GeoSelection?> onGeoChanged;
  final bool withAddress;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: firstName,
          textCapitalization: TextCapitalization.words,
          autofillHints: const [AutofillHints.givenName],
          decoration: const InputDecoration(
            labelText: 'Prénom',
            prefixIcon: Icon(Icons.person_outline),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: lastName,
          textCapitalization: TextCapitalization.words,
          autofillHints: const [AutofillHints.familyName],
          decoration: const InputDecoration(
            labelText: 'Nom',
            prefixIcon: Icon(Icons.badge_outlined),
          ),
        ),
        if (withAddress) ...[
          const SizedBox(height: 20),
          Text('Votre adresse de livraison',
              style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 4),
          GeoPicker(onChanged: onGeoChanged),
          const SizedBox(height: 12),
          TextField(
            controller: addressLine,
            textCapitalization: TextCapitalization.sentences,
            autofillHints: const [AutofillHints.fullStreetAddress],
            decoration: const InputDecoration(
              labelText: 'Adresse (quartier, rue, repère)',
              hintText: 'Ex. : derrière la pharmacie du marché',
              prefixIcon: Icon(Icons.home_outlined),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: phone,
            keyboardType: TextInputType.phone,
            autofillHints: const [AutofillHints.telephoneNumber],
            decoration: const InputDecoration(
              labelText: 'Téléphone pour la livraison',
              prefixText: '+226 ',
              hintText: '70 12 34 56',
              prefixIcon: Icon(Icons.phone_android),
            ),
          ),
        ],
      ],
    );
  }
}
