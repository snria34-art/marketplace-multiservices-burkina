import '../../core/format/error_text.dart';

// Textes et règles simples de l'espace des agents de transport
// (taxi, bus, fret, colis, location, mécanicien). Sans dépendance à Flutter
// pour être testés facilement.

const transportAgentKinds = <String, String>{
  'TAXI': 'Taxi',
  'BUS': 'Compagnie de bus',
  'FREIGHT': 'Fret',
  'PARCEL': 'Colis',
  'RENTAL': 'Location de véhicules',
  'MECHANIC': 'Mécanicien',
};

/// Module client qui montre chaque type d'agent (table marketplace_modules).
const transportKindModules = <String, String>{
  'TAXI': 'rides',
  'BUS': 'transport',
  'FREIGHT': 'freight',
  'PARCEL': 'parcels',
  'RENTAL': 'rentals',
  'MECHANIC': 'mechanics',
};

/// Types proposés à l'inscription : seulement ceux dont le module est ouvert
/// aux clients, sinon l'agent s'inscrit pour un service que personne ne voit.
/// Liste des modules inconnue (null) : tous les types.
Map<String, String> signupTransportKinds(Set<String>? enabledModules) {
  if (enabledModules == null) return transportAgentKinds;
  return {
    for (final e in transportAgentKinds.entries)
      if (enabledModules.contains(transportKindModules[e.key])) e.key: e.value,
  };
}

String transportKindLabel(String? kind) =>
    kind == 'MARKET' ? 'Agent d’achat au marché' : transportAgentKinds[kind] ?? 'Transport';

/// Moyens de transport proposés à l'inscription, selon le type d'agent.
Map<String, String> transportVehicleChoices(String kind) {
  switch (kind) {
    case 'TAXI':
      return const {'MOTO': 'Moto', 'TRICYCLE': 'Tricycle', 'VOITURE': 'Voiture'};
    case 'BUS':
      return const {'CAR': 'Car', 'MINIBUS': 'Minibus'};
    case 'FREIGHT':
      return const {'CAMION': 'Camion', 'CAMIONNETTE': 'Camionnette', 'TRICYCLE': 'Tricycle'};
    case 'PARCEL':
      return const {'MOTO': 'Moto', 'VELO': 'Vélo', 'TRICYCLE': 'Tricycle', 'VOITURE': 'Voiture', 'A_PIED': 'À pied'};
    case 'RENTAL':
      return const {'VOITURE': 'Voiture', 'MOTO': 'Moto', 'CAMIONNETTE': 'Camionnette'};
    default:
      return const {};
  }
}

/// Même règle que la base : un mécanicien, un vélo ou un agent à pied n'a pas de plaque.
bool transportAgentNeedsVehicle(String? kind, String? vehicleType) =>
    kind != 'MECHANIC' && !const {'VELO', 'A_PIED'}.contains(vehicleType?.toUpperCase());

const _statusLabels = <String, String>{
  'PENDING': 'En cours de vérification',
  'APPROVED': 'Validé',
  'REJECTED': 'Refusé',
  'REQUESTED': 'En attente',
  'MATCHING': 'En attente',
  'ASSIGNED': 'Acceptée',
  'DRIVER_ARRIVING': 'Chauffeur en route',
  'IN_RIDE': 'En course',
  'COMPLETED': 'Terminée',
  'CANCELLED': 'Annulée',
  'OPEN': 'En attente de devis',
  'QUOTED': 'Devis reçus',
  'IN_TRANSIT': 'En route',
  'DELIVERED': 'Livrée',
  'CREATED': 'En attente d’un transporteur',
  'READY': 'Transporteur trouvé',
  'PICKED_UP': 'Récupéré',
  'RETURNED': 'Rapporté',
  'CONFIRMED': 'Confirmée',
  'ACTIVE': 'En cours',
  'ACCEPTED': 'Acceptée',
  'ON_ROUTE': 'Mécanicien en route',
  'ARRIVED': 'Arrivé',
  'DIAGNOSING': 'Diagnostic',
  'REPAIRING': 'Réparation',
  'SCHEDULED': 'Prévu',
  'BOARDING': 'Embarquement',
  'DEPARTED': 'Parti',
  'RESERVED': 'Réservé, à payer au guichet',
  'PAID': 'Payé',
  'ISSUED': 'Billet prêt',
  'CHECKED_IN': 'Billet scanné',
  'BOARDED': 'À bord',
  'USED': 'Utilisé',
  'EXPIRED': 'Expiré',
};

String transportStatusLabel(String? status) => _statusLabels[status] ?? (status ?? '');

/// Les étapes qu'un agent peut valider pour une demande acceptée.
/// Chaque entrée : (nouvel état envoyé à la base, texte du bouton).
List<(String, String)> transportAgentNextSteps(String kind, String? status) {
  switch (kind) {
    case 'TAXI':
      switch (status) {
        case 'ASSIGNED':
          return const [('DRIVER_ARRIVING', 'Je pars chercher le client'), ('IN_RIDE', 'Client à bord'), ('RELEASE', 'Rendre la course')];
        case 'DRIVER_ARRIVING':
          return const [('IN_RIDE', 'Client à bord'), ('RELEASE', 'Rendre la course')];
        case 'IN_RIDE':
          return const [('COMPLETED', 'Course terminée')];
      }
    case 'FREIGHT':
      switch (status) {
        case 'ASSIGNED':
          return const [('IN_TRANSIT', 'Marchandise chargée')];
        case 'IN_TRANSIT':
          return const [('DELIVERED', 'Marchandise livrée')];
      }
    case 'PARCEL':
      switch (status) {
        case 'READY':
          return const [('PICKED_UP', 'Colis récupéré'), ('RELEASE', 'Rendre le colis')];
        case 'PICKED_UP':
          return const [('IN_TRANSIT', 'En route'), ('DELIVERED', 'Colis livré'), ('RETURNED', 'Rapporté à l’expéditeur')];
        case 'IN_TRANSIT':
          return const [('DELIVERED', 'Colis livré'), ('RETURNED', 'Rapporté à l’expéditeur')];
      }
    case 'RENTAL':
      switch (status) {
        case 'CONFIRMED':
          return const [('ACTIVE', 'Véhicule remis'), ('CANCELLED', 'Annuler')];
        case 'ACTIVE':
          return const [('COMPLETED', 'Véhicule rendu')];
      }
    case 'MECHANIC':
      switch (status) {
        case 'ACCEPTED':
          return const [('ON_ROUTE', 'Je pars'), ('ARRIVED', 'Je suis arrivé')];
        case 'ON_ROUTE':
          return const [('ARRIVED', 'Je suis arrivé')];
        case 'ARRIVED':
        case 'DIAGNOSING':
          return const [('REPAIRING', 'Réparation en cours'), ('COMPLETED', 'Réparation terminée')];
        case 'REPAIRING':
          return const [('COMPLETED', 'Réparation terminée')];
      }
  }
  return const [];
}

/// Un client peut noter l'agent une fois le service fini.
bool transportCanRate(String kind, String? status) {
  switch (kind) {
    case 'TAXI':
    case 'RENTAL':
      return status == 'COMPLETED';
    case 'FREIGHT':
    case 'PARCEL':
      return status == 'DELIVERED';
  }
  return false;
}

/// Un client peut encore annuler.
bool transportCanCancel(String kind, String? status) {
  switch (kind) {
    case 'TAXI':
      return const {'REQUESTED', 'MATCHING', 'ASSIGNED', 'DRIVER_ARRIVING'}.contains(status);
    case 'FREIGHT':
      return const {'OPEN', 'QUOTED', 'ASSIGNED'}.contains(status);
    case 'PARCEL':
      return const {'CREATED', 'READY'}.contains(status);
  }
  return false;
}

const _errors = <String, String>{
  'handover_code_wrong': 'Code incorrect. Demandez à nouveau le code à 4 chiffres.',
  'code_attempts_locked': 'Trop de codes faux : réessayez dans 30 minutes.',
  'agent_not_approved': 'Votre compte d’agent n’est pas encore validé.',
  'kind_invalid': 'Type d’agent inconnu.',
  'display_name_invalid': 'Nom invalide (2 à 120 caractères).',
  'zone_required': 'Indiquez votre zone (ville ou quartiers).',
  'phone_invalid': 'Numéro de téléphone invalide.',
  'seat_count_invalid': 'Nombre de places invalide (1 à 100).',
  'plate_invalid': 'Numéro de plaque invalide (4 à 20 caractères).',
  'vehicle_photo_missing': 'La photo du véhicule n’a pas été reçue. Réessayez.',
  'application_not_found': 'Envoyez d’abord votre demande.',
  'ride_taken': 'Un autre chauffeur a déjà pris cette course.',
  'parcel_taken': 'Un autre transporteur a déjà pris ce colis.',
  'status_invalid': 'Cette étape n’est plus possible. Actualisez la page.',
  'amount_invalid': 'Montant invalide.',
  'price_invalid': 'Prix invalide.',
  'request_closed': 'Cette demande est fermée.',
  'quote_not_available': 'Ce devis n’est plus disponible.',
  'not_rateable': 'La note est possible une fois le service fini.',
  'rating_invalid': 'Choisissez une note de 1 à 5.',
  'stations_invalid': 'Indiquez deux villes différentes.',
  'departure_invalid': 'Date de départ invalide.',
  'route_not_found': 'Choisissez un trajet.',
  'vehicle_not_found': 'Choisissez un véhicule.',
  'company_not_found': 'Compagnie introuvable. Contactez l’équipe.',
  'INVALID_LOCATION': 'Position invalide.',
  'kyc_missing': 'Impossible de valider : la pièce d’identité n’a pas encore été envoyée.',
  'vehicle_details_missing': 'Impossible de valider : la plaque et la photo du véhicule manquent.',
  'reason_required': 'Indiquez un motif (5 caractères au moins).',
  'fare_invalid': 'Tarif invalide.',
  'not_authorized': 'Action non autorisée.',
};

String transportErrorMessage(Object error) {
  final text = error.toString();
  for (final e in _errors.entries) {
    if (text.contains(e.key)) return e.value;
  }
  return friendlyErrorWith('Action impossible', error);
}

/// Lien vers une carte (OpenStreetMap) pour une position.
String? transportMapLink(Object? position) {
  if (position is! Map) return null;
  final lat = num.tryParse('${position['latitude']}');
  final lng = num.tryParse('${position['longitude']}');
  if (lat == null || lng == null) return null;
  return 'https://www.openstreetmap.org/?mlat=$lat&mlon=$lng#map=17/$lat/$lng';
}
