// Règles pures des forfaits mensuels : aucune dépendance Flutter ni réseau.
// Les mêmes calculs que la base (fin d'abonnement, fenêtre de début) y sont repris.

final RegExp _slotPattern = RegExp(r'^([01][0-9]|2[0-3]):[0-5][0-9]$');

/// Vrai pour une heure de service « HH:MM » (00:00 à 23:59).
bool isValidMealSlot(String value) => _slotPattern.hasMatch(value);

/// Affichage d’un créneau : « 12:00 » devient « 12h00 ».
String mealSlotLabel(String value) {
  if (!isValidMealSlot(value)) return value;
  return '${value.substring(0, 2)}h${value.substring(3)}';
}

/// Date sans heure, en heure locale.
DateTime mealDay(DateTime value) =>
    DateTime(value.year, value.month, value.day);

/// Dernier jour couvert par un abonnement d’un mois commençant le [start] (inclus) :
/// même quantième au mois suivant, ramené au dernier jour du mois si besoin, moins un
/// jour. Par exemple du 15 janvier au 14 février, et du 31 janvier au 27 février.
DateTime mealSubscriptionEnd(DateTime start) {
  final first = mealDay(start);
  final nextMonth = DateTime(first.year, first.month + 1, 1);
  final lastDayOfNextMonth =
      DateTime(nextMonth.year, nextMonth.month + 1, 0).day;
  final anniversaryDay =
      first.day > lastDayOfNextMonth ? lastDayOfNextMonth : first.day;
  final anniversary = DateTime(nextMonth.year, nextMonth.month, anniversaryDay);
  return anniversary.subtract(const Duration(days: 1));
}

/// Chaque jour de [start] à [end], inclus : une livraison par jour.
List<DateTime> mealDeliveryDays(DateTime start, DateTime end) {
  final last = mealDay(end);
  final days = <DateTime>[];
  var day = mealDay(start);
  while (!day.isAfter(last)) {
    days.add(day);
    day = DateTime(day.year, day.month, day.day + 1);
  }
  return days;
}

/// Premier et dernier jour de début acceptés à partir de [today] : de demain à dans
/// 31 jours, comme la base.
({DateTime first, DateTime last}) mealStartWindow(DateTime today) {
  final base = mealDay(today);
  return (
    first: DateTime(base.year, base.month, base.day + 1),
    last: DateTime(base.year, base.month, base.day + 31),
  );
}

/// Montant d’un abonnement : le forfait mensuel, plus les frais de livraison par jour
/// si la livraison est choisie. Ces frais sont fixés par le restaurant, jamais calculés.
int mealSubscriptionTotal({
  required int pricePerMonth,
  required int deliveryFeePerDay,
  required bool delivery,
  required int days,
}) {
  return pricePerMonth + (delivery ? deliveryFeePerDay * days : 0);
}

/// Date au format de la base : « 2026-12-14 ».
String mealDateKey(DateTime value) {
  final day = mealDay(value);
  return '${day.year}-${_two(day.month)}-${_two(day.day)}';
}

/// Date courte pour l’affichage : « 14/12/2026 », « - » si absente.
String mealDateLabel(DateTime? value) {
  if (value == null) return '-';
  final day = mealDay(value);
  return '${_two(day.day)}/${_two(day.month)}/${day.year}';
}

/// Date issue de la base (« 2026-12-14 ») en date locale, ou null si invalide.
DateTime? parseMealDate(Object? value) {
  final parsed = DateTime.tryParse('$value');
  return parsed == null ? null : mealDay(parsed);
}

/// Entier issu d’une valeur de la base ; 0 si absente.
int mealInt(Object? value) => num.tryParse('$value')?.round() ?? 0;

/// Libellé d’un statut d’abonnement.
String mealSubscriptionStatusLabel(Object? status) => switch ('$status') {
      'EN_ATTENTE_PAIEMENT' => 'En attente de paiement',
      'ACTIF' => 'Actif',
      'ANNULE' => 'Annulé',
      _ => 'Inconnu',
    };

/// Libellé du mode de service choisi.
String mealDeliveryModeLabel(Object? mode) =>
    '$mode' == 'DELIVERY' ? 'Livraison' : 'À emporter';

/// Libellé de l’action « fait » : livré pour une livraison, retiré à emporter.
String mealDoneLabel(Object? mode) =>
    '$mode' == 'DELIVERY' ? 'Livré' : 'Retiré';

/// Libellé de la livraison d’un jour, côté restaurant.
String mealMarkLabel(Object? mark, Object? mode) => switch ('$mark') {
      'LIVRE' => mealDoneLabel(mode),
      'ABSENT' => 'Absent',
      _ => 'À faire',
    };

/// Créneaux valides d’un forfait, triés et sans doublon.
List<String> mealSlotsOf(Object? value) {
  if (value is! List) return const [];
  final slots = value
      .map((slot) => '$slot')
      .where(isValidMealSlot)
      .toSet()
      .toList()
    ..sort();
  return slots;
}

/// Messages en français pour les codes renvoyés par la base. L’ordre compte : le
/// premier code trouvé gagne, donc les codes précis sont avant « not_allowed ».
const Map<String, String> _mealErrorMessages = {
  'account_not_active': 'Connectez-vous avec un compte actif pour cette action.',
  'plan_unavailable': 'Ce forfait n’est plus disponible.',
  'slot_not_available': 'Ce créneau n’est pas proposé pour ce forfait.',
  'delivery_mode_invalid': 'Choisissez la livraison ou le retrait à emporter.',
  'delivery_not_available': 'La livraison n’est pas proposée pour ce forfait.',
  'address_required': 'Indiquez l’adresse de livraison (au moins 5 caractères).',
  'start_date_invalid':
      'La date de début doit être comprise entre demain et dans 31 jours.',
  'subscription_overlap': 'Vous avez déjà un abonnement à ce forfait sur ces dates.',
  'subscription_not_found_or_cancelled': 'Abonnement introuvable ou déjà annulé.',
  'subscription_not_pending_or_not_allowed':
      'Ce paiement ne peut pas être confirmé.',
  'delivery_status_invalid': 'Statut de livraison invalide.',
  'delivery_day_not_available':
      'Cette livraison ne peut pas être marquée pour ce jour.',
  'plan_name_invalid': 'Le nom du forfait doit comporter entre 2 et 60 caractères.',
  'plan_price_invalid': 'Le prix doit être compris entre 500 et 5 000 000 FCFA.',
  'plan_slots_invalid': 'Indiquez au moins un créneau au format HH:MM.',
  'plan_delivery_fee_invalid':
      'Les frais de livraison doivent être compris entre 0 et 100 000 FCFA.',
  'plan_not_found': 'Forfait introuvable.',
  'not_allowed': 'Action non autorisée.',
};

/// Message en français pour une erreur de la base ou du réseau.
String mealErrorMessage(Object error) {
  final text = error.toString();
  for (final entry in _mealErrorMessages.entries) {
    if (text.contains(entry.key)) return entry.value;
  }
  return 'Une erreur est survenue. Réessayez.';
}

String _two(int n) => n.toString().padLeft(2, '0');
