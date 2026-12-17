// Description des annonces qu'un prestataire peut publier : champs du
// formulaire, résumé affiché dans la liste et règles de validation.
// Les codes de module sont ceux de public.provider_save_listing.

import 'package:flutter/material.dart';

import '../../../core/format/fcfa_text.dart';

enum ProviderFieldKind { text, multiline, money, integer, dateTime, choice, reference }

class ProviderField {
  const ProviderField(
    this.key,
    this.label, {
    this.kind = ProviderFieldKind.text,
    this.required = false,
    this.hint,
    this.maxLength = 160,
    this.choices = const {},
    this.refModule,
    this.createOnly = false,
  });

  final String key;
  final String label;
  final ProviderFieldKind kind;
  final bool required;
  final String? hint;
  final int maxLength;

  /// Valeur envoyée au serveur → libellé affiché.
  final Map<String, String> choices;

  /// Module dont on choisit une annonce existante (gare, trajet, car…).
  final String? refModule;

  /// Champ qu'on ne peut plus changer après la création.
  final bool createOnly;
}

class ProviderModule {
  const ProviderModule({
    required this.code,
    required this.label,
    required this.itemLabel,
    required this.icon,
    required this.fields,
    required this.title,
    required this.subtitle,
    this.reviewed = false,
    this.canPause = true,
    this.single = false,
    this.help,
  });

  final String code;
  final String label;

  /// « un service », « une annonce »… pour les boutons.
  final String itemLabel;
  final IconData icon;
  final List<ProviderField> fields;
  final String Function(Map<String, dynamic>) title;
  final String Function(Map<String, dynamic>) subtitle;

  /// L'annonce est relue par l'équipe avant d'être visible.
  final bool reviewed;
  final bool canPause;

  /// Une seule fiche par prestataire (profil professionnel).
  final bool single;
  final String? help;
}

String _s(Map<String, dynamic> row, String key) => row[key]?.toString().trim() ?? '';

String _join(List<String> parts) =>
    parts.where((p) => p.trim().isNotEmpty).join(' · ');

String _price(Map<String, dynamic> row, String key, [String suffix = '']) {
  final value = row[key];
  if (value == null || '$value'.isEmpty) return '';
  return '${fcfaText(value)}$suffix';
}

String providerDateText(Object? value) {
  final date = DateTime.tryParse('${value ?? ''}')?.toLocal();
  if (date == null) return '';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(date.day)}/${two(date.month)}/${date.year} à ${two(date.hour)}h${two(date.minute)}';
}

const _realEstateTypes = {
  'RENT': 'Location',
  'SALE': 'Vente',
  'LAND': 'Terrain',
  'COMMERCIAL': 'Local commercial',
};

const _accommodationTypes = {
  'HOTEL': 'Hôtel',
  'GUESTHOUSE': 'Maison d’hôtes',
  'APARTMENT': 'Appartement meublé',
  'ROOM': 'Chambre',
  'HOSTEL': 'Auberge',
};

const _mechanicVehicles = {
  'CAR': 'Voiture',
  'MOTORCYCLE': 'Moto',
  'BICYCLE': 'Vélo',
};

const _description = ProviderField(
  'description',
  'Description',
  kind: ProviderFieldKind.multiline,
  maxLength: 2000,
);

final Map<String, ProviderModule> providerModules = {
  for (final m in <ProviderModule>[
    ProviderModule(
      code: 'BEAUTY',
      label: 'Beauté et bien-être',
      itemLabel: 'un service',
      icon: Icons.content_cut,
      fields: const [
        ProviderField('name', 'Nom du service', required: true, hint: 'Ex. Tresses, manucure…'),
        ProviderField('price', 'Prix', kind: ProviderFieldKind.money),
        ProviderField('duration_minutes', 'Durée (minutes)', kind: ProviderFieldKind.integer),
        _description,
      ],
      title: (r) => _s(r, 'name'),
      subtitle: (r) => _join([
        _price(r, 'price'),
        if (r['duration_minutes'] != null) '${r['duration_minutes']} min',
      ]),
    ),
    ProviderModule(
      code: 'HOME_SERVICE',
      label: 'Services à domicile',
      itemLabel: 'un service',
      icon: Icons.home_repair_service_outlined,
      fields: const [
        ProviderField('service_type', 'Métier', required: true, maxLength: 60,
            hint: 'Ex. Plomberie, électricité, ménage…'),
        ProviderField('name', 'Nom du service', required: true),
        ProviderField('starting_price', 'Prix à partir de', kind: ProviderFieldKind.money),
        _description,
      ],
      title: (r) => _s(r, 'name'),
      subtitle: (r) => _join([_s(r, 'service_type'), _price(r, 'starting_price')]),
    ),
    ProviderModule(
      code: 'DIGITAL',
      label: 'Services numériques',
      itemLabel: 'un service',
      icon: Icons.computer_outlined,
      fields: const [
        ProviderField('category', 'Catégorie', required: true, maxLength: 60,
            hint: 'Ex. Site web, graphisme, réseaux sociaux…'),
        ProviderField('name', 'Nom du service', required: true),
        ProviderField('price', 'Prix', kind: ProviderFieldKind.money),
        _description,
      ],
      title: (r) => _s(r, 'name'),
      subtitle: (r) => _join([_s(r, 'category'), _price(r, 'price')]),
    ),
    ProviderModule(
      code: 'CREATIVE',
      label: 'Création et événements',
      itemLabel: 'une prestation',
      icon: Icons.camera_alt_outlined,
      fields: const [
        ProviderField('category', 'Catégorie', required: true, maxLength: 60,
            hint: 'Ex. Photo, vidéo, DJ, décoration…'),
        ProviderField('name', 'Nom de la prestation', required: true),
        ProviderField('starting_price', 'Prix à partir de', kind: ProviderFieldKind.money),
        _description,
      ],
      title: (r) => _s(r, 'name'),
      subtitle: (r) => _join([_s(r, 'category'), _price(r, 'starting_price')]),
    ),
    ProviderModule(
      code: 'TRAINING',
      label: 'Formations',
      itemLabel: 'une formation',
      icon: Icons.school_outlined,
      fields: const [
        ProviderField('title', 'Titre de la formation', required: true),
        ProviderField('price', 'Prix', kind: ProviderFieldKind.money),
        _description,
      ],
      title: (r) => _s(r, 'title'),
      subtitle: (r) => _price(r, 'price'),
    ),
    ProviderModule(
      code: 'JOB',
      label: 'Offres d’emploi',
      itemLabel: 'une offre',
      icon: Icons.work_outline,
      fields: const [
        ProviderField('title', 'Poste', required: true),
        ProviderField('location', 'Lieu', hint: 'Ex. Ouagadougou'),
        _description,
      ],
      title: (r) => _s(r, 'title'),
      subtitle: (r) => _s(r, 'location'),
    ),
    ProviderModule(
      code: 'EVENT',
      label: 'Événements',
      itemLabel: 'un événement',
      icon: Icons.event_outlined,
      fields: const [
        ProviderField('title', 'Nom de l’événement', required: true),
        ProviderField('venue', 'Lieu', maxLength: 240),
        ProviderField('starts_at', 'Début', kind: ProviderFieldKind.dateTime, required: true),
        ProviderField('ends_at', 'Fin', kind: ProviderFieldKind.dateTime),
        ProviderField('ticket_price', 'Prix du billet (0 si gratuit)', kind: ProviderFieldKind.money),
        ProviderField('capacity', 'Nombre de places', kind: ProviderFieldKind.integer),
        _description,
      ],
      title: (r) => _s(r, 'title'),
      subtitle: (r) => _join([providerDateText(r['starts_at']), _s(r, 'venue'), _price(r, 'ticket_price')]),
    ),
    ProviderModule(
      code: 'PROFESSIONAL',
      label: 'Profil professionnel',
      itemLabel: 'mon profil',
      icon: Icons.badge_outlined,
      single: true,
      fields: const [
        ProviderField('profession', 'Profession', required: true, maxLength: 120,
            hint: 'Ex. Avocat, comptable, architecte…'),
        ProviderField('experience_years', 'Années d’expérience', kind: ProviderFieldKind.integer),
        ProviderField('service_area', 'Zone d’intervention'),
        ProviderField('hourly_rate', 'Tarif horaire', kind: ProviderFieldKind.money),
        ProviderField('bio', 'Présentation', kind: ProviderFieldKind.multiline, maxLength: 2000),
      ],
      title: (r) => _s(r, 'profession'),
      subtitle: (r) => _join([_s(r, 'service_area'), _price(r, 'hourly_rate', ' / heure')]),
    ),
    ProviderModule(
      code: 'REAL_ESTATE',
      label: 'Immobilier',
      itemLabel: 'un bien',
      icon: Icons.apartment_outlined,
      reviewed: true,
      fields: const [
        ProviderField('listing_type', 'Type d’annonce', kind: ProviderFieldKind.choice,
            required: true, choices: _realEstateTypes),
        ProviderField('title', 'Titre', required: true, hint: 'Ex. Villa F4 à Ouaga 2000'),
        ProviderField('price', 'Prix (loyer mensuel pour une location)', kind: ProviderFieldKind.money, required: true),
        ProviderField('city', 'Ville', maxLength: 80),
        ProviderField('address', 'Quartier ou adresse', maxLength: 240),
        ProviderField('bedrooms', 'Chambres', kind: ProviderFieldKind.integer),
        ProviderField('bathrooms', 'Salles d’eau', kind: ProviderFieldKind.integer),
        ProviderField('area_m2', 'Surface (m²)', kind: ProviderFieldKind.integer),
        _description,
      ],
      title: (r) => _s(r, 'title'),
      subtitle: (r) => _join([_realEstateTypes[_s(r, 'listing_type')] ?? '', _s(r, 'city'), _price(r, 'price')]),
    ),
    ProviderModule(
      code: 'ACCOMMODATION',
      label: 'Hébergement',
      itemLabel: 'un établissement',
      icon: Icons.hotel_outlined,
      reviewed: true,
      help: 'Ajoutez ensuite vos chambres dans « Chambres et logements ».',
      fields: const [
        ProviderField('name', 'Nom de l’établissement', required: true),
        ProviderField('accommodation_type', 'Type', kind: ProviderFieldKind.choice,
            required: true, choices: _accommodationTypes),
        ProviderField('address', 'Adresse', maxLength: 240),
        _description,
      ],
      title: (r) => _s(r, 'name'),
      subtitle: (r) => _join([_accommodationTypes[_s(r, 'accommodation_type')] ?? '', _s(r, 'address')]),
    ),
    ProviderModule(
      code: 'ACCOMMODATION_UNIT',
      label: 'Chambres et logements',
      itemLabel: 'une chambre',
      icon: Icons.bed_outlined,
      fields: const [
        ProviderField('accommodation_id', 'Établissement', kind: ProviderFieldKind.reference,
            required: true, refModule: 'ACCOMMODATION', createOnly: true),
        ProviderField('name', 'Nom de la chambre', required: true, maxLength: 120,
            hint: 'Ex. Chambre double climatisée'),
        ProviderField('capacity', 'Personnes', kind: ProviderFieldKind.integer, required: true),
        ProviderField('price_per_night', 'Prix par nuit', kind: ProviderFieldKind.money, required: true),
        ProviderField('quantity', 'Nombre de chambres de ce type', kind: ProviderFieldKind.integer),
      ],
      title: (r) => _s(r, 'name'),
      subtitle: (r) => _join([
        _s(r, 'accommodation_name'),
        '${r['capacity'] ?? '-'} pers.',
        _price(r, 'price_per_night', ' / nuit'),
      ]),
    ),
    ProviderModule(
      code: 'RENTAL',
      label: 'Location de véhicules',
      itemLabel: 'un véhicule',
      icon: Icons.car_rental,
      reviewed: true,
      fields: const [
        ProviderField('vehicle_type', 'Type de véhicule', required: true, maxLength: 40,
            hint: 'Ex. Berline, 4x4, minibus, moto…'),
        ProviderField('brand', 'Marque', maxLength: 60),
        ProviderField('model', 'Modèle', maxLength: 60),
        ProviderField('registration', 'Immatriculation', maxLength: 30),
        ProviderField('daily_price', 'Prix par jour', kind: ProviderFieldKind.money, required: true),
        ProviderField('deposit_amount', 'Caution', kind: ProviderFieldKind.money),
      ],
      title: (r) => _join([_s(r, 'brand'), _s(r, 'model')]).isEmpty
          ? _s(r, 'vehicle_type')
          : '${_s(r, 'vehicle_type')} ${_s(r, 'brand')} ${_s(r, 'model')}'.trim(),
      subtitle: (r) => _join([_s(r, 'registration'), _price(r, 'daily_price', ' / jour')]),
    ),
    ProviderModule(
      code: 'RIDE_VEHICLE',
      label: 'Mes véhicules (courses)',
      itemLabel: 'un véhicule',
      icon: Icons.local_taxi_outlined,
      help: 'Un véhicule en service est nécessaire pour accepter des courses.',
      fields: const [
        ProviderField('vehicle_type', 'Type', required: true, maxLength: 40, hint: 'Ex. Taxi, moto, voiture'),
        ProviderField('registration', 'Immatriculation', required: true, maxLength: 30),
        ProviderField('brand', 'Marque', maxLength: 60),
        ProviderField('model', 'Modèle', maxLength: 60),
      ],
      title: (r) => '${_s(r, 'vehicle_type')} ${_s(r, 'registration')}'.trim(),
      subtitle: (r) => _join([_s(r, 'brand'), _s(r, 'model')]),
    ),
    ProviderModule(
      code: 'TRANSPORT_STATION',
      label: 'Gares',
      itemLabel: 'une gare',
      icon: Icons.place_outlined,
      canPause: false,
      fields: const [
        ProviderField('name', 'Nom de la gare', required: true, maxLength: 120, hint: 'Ex. Gare de Ouagadougou'),
        ProviderField('address', 'Adresse', maxLength: 240),
      ],
      title: (r) => _s(r, 'name'),
      subtitle: (r) => _s(r, 'address'),
    ),
    ProviderModule(
      code: 'TRANSPORT_ROUTE',
      label: 'Lignes',
      itemLabel: 'une ligne',
      icon: Icons.alt_route,
      fields: const [
        ProviderField('departure_station_id', 'Gare de départ', kind: ProviderFieldKind.reference,
            required: true, refModule: 'TRANSPORT_STATION'),
        ProviderField('arrival_station_id', 'Gare d’arrivée', kind: ProviderFieldKind.reference,
            required: true, refModule: 'TRANSPORT_STATION'),
        ProviderField('base_price', 'Prix du billet', kind: ProviderFieldKind.money, required: true),
        ProviderField('duration_minutes', 'Durée (minutes)', kind: ProviderFieldKind.integer),
      ],
      title: (r) => '${_s(r, 'departure_name')} → ${_s(r, 'arrival_name')}',
      subtitle: (r) => _join([
        _price(r, 'base_price'),
        if (r['duration_minutes'] != null) '${r['duration_minutes']} min',
      ]),
    ),
    ProviderModule(
      code: 'TRANSPORT_VEHICLE',
      label: 'Cars et bus',
      itemLabel: 'un car',
      icon: Icons.directions_bus_outlined,
      fields: const [
        ProviderField('registration', 'Immatriculation', required: true, maxLength: 30),
        ProviderField('seat_count', 'Nombre de places', kind: ProviderFieldKind.integer,
            required: true, createOnly: true),
      ],
      title: (r) => _s(r, 'registration'),
      subtitle: (r) => '${r['seat_count'] ?? '-'} places',
    ),
    ProviderModule(
      code: 'TRANSPORT_DRIVER',
      label: 'Chauffeurs',
      itemLabel: 'un chauffeur',
      icon: Icons.person_pin_outlined,
      fields: const [
        ProviderField('first_name', 'Prénom', required: true, maxLength: 80),
        ProviderField('last_name', 'Nom', maxLength: 80),
        ProviderField('phone', 'Téléphone', maxLength: 30),
        ProviderField('license_number', 'Numéro de permis', maxLength: 40),
      ],
      title: (r) => '${_s(r, 'first_name')} ${_s(r, 'last_name')}'.trim(),
      subtitle: (r) => _s(r, 'phone'),
    ),
    ProviderModule(
      code: 'TRANSPORT_TRIP',
      label: 'Départs',
      itemLabel: 'un départ',
      icon: Icons.schedule,
      canPause: false,
      help: 'Un départ avec des réservations ne peut plus être modifié.',
      fields: const [
        ProviderField('route_id', 'Ligne', kind: ProviderFieldKind.reference,
            required: true, refModule: 'TRANSPORT_ROUTE'),
        ProviderField('vehicle_id', 'Car', kind: ProviderFieldKind.reference,
            required: true, refModule: 'TRANSPORT_VEHICLE'),
        ProviderField('departure_at', 'Départ', kind: ProviderFieldKind.dateTime, required: true),
        ProviderField('arrival_at', 'Arrivée prévue', kind: ProviderFieldKind.dateTime),
        ProviderField('price', 'Prix du billet', kind: ProviderFieldKind.money, required: true),
      ],
      title: (r) => '${_s(r, 'departure_name')} → ${_s(r, 'arrival_name')}',
      subtitle: (r) => _join([
        providerDateText(r['departure_at']),
        _price(r, 'price'),
        '${r['booked_seats'] ?? 0}/${r['seat_count'] ?? '-'} places réservées',
        if (_s(r, 'status') == 'CANCELLED') 'Annulé',
      ]),
    ),
    ProviderModule(
      code: 'MECHANIC_SERVICE',
      label: 'Mes services de mécanique',
      itemLabel: 'un service',
      icon: Icons.build_outlined,
      fields: const [
        ProviderField('service_type', 'Service', required: true, maxLength: 80,
            hint: 'Ex. Vidange, freins, diagnostic…'),
        ProviderField('vehicle_type', 'Véhicule', kind: ProviderFieldKind.choice,
            required: true, choices: _mechanicVehicles),
        ProviderField('base_price', 'Prix à partir de', kind: ProviderFieldKind.money),
      ],
      title: (r) => _s(r, 'service_type'),
      subtitle: (r) => _join([_mechanicVehicles[_s(r, 'vehicle_type')] ?? '', _price(r, 'base_price')]),
    ),
  ])
    m.code: m,
};

/// Rubriques principales selon l'activité choisie à l'inscription.
List<String> providerModulesForType(String? type) => switch (type) {
      'BEAUTY' => ['BEAUTY'],
      'HOME_SERVICES' => ['HOME_SERVICE'],
      'DIGITAL' => ['DIGITAL'],
      'CREATIVE' => ['CREATIVE'],
      'TRAINING' => ['TRAINING'],
      'EMPLOYER' => ['JOB'],
      'EVENTS' => ['EVENT'],
      'PROFESSIONAL' => ['PROFESSIONAL'],
      'REAL_ESTATE' => ['REAL_ESTATE'],
      'ACCOMMODATION' => ['ACCOMMODATION', 'ACCOMMODATION_UNIT'],
      'VEHICLE_RENTAL' => ['RENTAL'],
      'TAXI' || 'MOTO_TAXI' || 'VTC' => ['RIDE_VEHICLE'],
      _ => const [],
    };

/// Rubriques que tout prestataire validé peut aussi utiliser.
const providerGeneralModules = [
  'BEAUTY', 'HOME_SERVICE', 'DIGITAL', 'CREATIVE', 'TRAINING', 'JOB', 'EVENT',
  'PROFESSIONAL', 'REAL_ESTATE', 'ACCOMMODATION', 'ACCOMMODATION_UNIT', 'RENTAL',
];

const transportModules = [
  'TRANSPORT_STATION', 'TRANSPORT_ROUTE', 'TRANSPORT_VEHICLE',
  'TRANSPORT_DRIVER', 'TRANSPORT_TRIP',
];

const providerTypeLabels = <String, String>{
  'BEAUTY': 'Beauté et bien-être',
  'HOME_SERVICES': 'Services à domicile (plomberie, ménage…)',
  'DIGITAL': 'Services numériques',
  'CREATIVE': 'Photo, vidéo, DJ, décoration',
  'TRAINING': 'Formation',
  'EMPLOYER': 'Employeur (offres d’emploi)',
  'EVENTS': 'Organisateur d’événements',
  'PROFESSIONAL': 'Profession libérale (avocat, comptable…)',
  'REAL_ESTATE': 'Immobilier',
  'ACCOMMODATION': 'Hôtel, maison d’hôtes, appartement',
  'VEHICLE_RENTAL': 'Location de véhicules',
  'TAXI': 'Taxi',
  'MOTO_TAXI': 'Moto-taxi',
  'VTC': 'VTC / Chauffeur privé',
  'TRANSPORT_COMPANY': 'Compagnie de transport / Bus',
  'MECHANIC': 'Mécanicien',
  'FREIGHT': 'Fret / Transport de marchandises',
  'COURIER': 'Coursier / Livraison',
};

/// Message clair pour les refus du serveur.
String providerErrorMessage(Object error) {
  final text = error.toString();
  const known = <String, String>{
    'verified_provider_required': 'Votre profil prestataire doit d’abord être validé.',
    'verified_transport_company_required': 'Votre compagnie de transport doit d’abord être validée.',
    'verified_mechanic_required': 'Votre profil de mécanicien doit d’abord être validé.',
    'driver_profile_required': 'Seuls les chauffeurs (taxi, moto-taxi, VTC) prennent des courses.',
    'active_vehicle_required': 'Ajoutez un véhicule en service avant de prendre une course.',
    'driver_already_on_ride': 'Terminez votre course en cours avant d’en prendre une autre.',
    'ride_already_taken': 'Cette course vient d’être prise par un autre chauffeur.',
    'ride_step_invalid': 'Cette étape n’est pas possible maintenant.',
    'provider_application_already_exists': 'Vous avez déjà une demande prestataire.',
    'provider_kyc_documents_required': 'Ce prestataire n’a pas encore envoyé sa pièce d’identité.',
    'personal_code_required': 'Confirmez d’abord avec votre code personnel.',
    'admin_access_required': 'Réservé à l’administration.',
    'transport_company_name_taken': 'Une autre compagnie porte déjà ce nom.',
    'rejection_reason_required': 'Indiquez un motif d’au moins 5 caractères.',
    'trip_has_bookings': 'Ce départ a déjà des réservations.',
    'starts_at_in_past': 'La date de début est déjà passée.',
    'departure_at_in_past': 'L’heure de départ est déjà passée.',
    'ends_at_invalid': 'La fin doit être après le début.',
    'arrival_at_invalid': 'L’arrivée doit être après le départ.',
    'route_stations_identical': 'Choisissez deux gares différentes.',
    'listing_not_found': 'Annonce introuvable.',
    'account_not_active': 'Votre compte est suspendu. Contactez le service client.',
    'invalid_provider_name': 'Le nom doit faire entre 2 et 100 caractères.',
  };
  for (final entry in known.entries) {
    if (text.contains(entry.key)) return entry.value;
  }
  final field = RegExp(r'([a-z_]+)_(required|invalid|too_long)').firstMatch(text);
  if (field != null) {
    return switch (field.group(2)) {
      'required' => 'Un champ obligatoire est vide.',
      'too_long' => 'Un texte est trop long.',
      _ => 'Une valeur saisie n’est pas valable.',
    };
  }
  return 'L’opération n’a pas abouti. Réessayez.';
}
