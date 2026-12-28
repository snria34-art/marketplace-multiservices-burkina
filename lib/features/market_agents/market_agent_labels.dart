import '../../core/format/error_text.dart';

// Textes et règles simples des courses au marché (client, agent d'achat,
// livreur). Sans dépendance à Flutter pour être testés facilement.

/// Jours de la semaine, comme la base : 1 = lundi … 7 = dimanche.
const marketDayLabels = <int, String>{
  1: 'Lundi',
  2: 'Mardi',
  3: 'Mercredi',
  4: 'Jeudi',
  5: 'Vendredi',
  6: 'Samedi',
  7: 'Dimanche',
};

/// « Lundi, jeudi, samedi ».
String marketDaysText(Object? days) {
  final list =
      (days is List ? days : const [])
          .map((d) => int.tryParse('$d'))
          .whereType<int>()
          .where(marketDayLabels.containsKey)
          .toSet()
          .toList()
        ..sort();
  if (list.isEmpty) return 'Aucun jour choisi';
  if (list.length == 7) return 'Tous les jours';
  final text = list.map((d) => marketDayLabels[d]!.toLowerCase()).join(', ');
  return text[0].toUpperCase() + text.substring(1);
}

/// Raisons proposées à l'agent quand il refuse une liste.
const marketRefuseReasons = <String, String>{
  'INSUFFICIENT_AMOUNT': 'Montant insuffisant',
  'PRICES_UP': 'Les prix des produits ont augmenté',
  'NOT_FOUND': 'Certains produits sont introuvables au marché',
  'NOT_AT_MARKET': 'Je ne serai pas au marché ce jour-là',
  'TOO_FAR': 'L’adresse de livraison est trop loin',
  'OTHER': 'Autre raison',
};

/// Raisons pour lesquelles l'agent peut proposer un autre montant.
bool marketReasonAllowsAmount(String? reason) => reason == 'INSUFFICIENT_AMOUNT' || reason == 'PRICES_UP';

const _statusLabels = <String, String>{
  'SENT': 'En attente de l’agent',
  'ACCEPTED': 'Acceptée, achats à faire',
  'REFUSED': 'Refusée',
  'CANCELLED': 'Annulée',
  'BOUGHT': 'Achats faits',
  'PICKED_UP': 'En route vers le client',
  'DELIVERED': 'Livrée',
};

String marketStatusLabel(String? status) => _statusLabels[status] ?? (status ?? '');

const _courierLabels = <String, String>{
  'REQUESTED': 'Livreur appelé, en attente de sa réponse',
  'ACCEPTED': 'Livreur trouvé',
  'DECLINED': 'Le livreur a refusé, choisissez-en un autre',
};

String marketCourierLabel(String? status) => _courierLabels[status] ?? '';

/// Ce que l'agent peut faire sur une liste.
enum MarketAgentAction { accept, refuse, markBought, pickCourier, changeCourier, giveUp }

List<MarketAgentAction> marketAgentActions(String? status, String? courierStatus) {
  final courierFree = courierStatus == null || courierStatus == 'DECLINED';
  // Livreur appelé ou trouvé mais pas encore passé : l'agent peut en changer
  // (il ne répond pas, il ne vient pas).
  final courierChosen = courierStatus == 'REQUESTED' || courierStatus == 'ACCEPTED';
  switch (status) {
    case 'SENT':
      return const [MarketAgentAction.accept, MarketAgentAction.refuse];
    case 'ACCEPTED':
      return [
        MarketAgentAction.markBought,
        if (courierFree) MarketAgentAction.pickCourier,
        if (courierChosen) MarketAgentAction.changeCourier,
        MarketAgentAction.giveUp,
      ];
    case 'BOUGHT':
      return [
        if (courierFree) MarketAgentAction.pickCourier,
        if (courierChosen) MarketAgentAction.changeCourier,
      ];
  }
  return const [];
}

/// Étapes du livreur : (état envoyé à la base, texte du bouton).
List<(String, String)> marketCourierSteps(String? status, String? courierStatus) {
  if (courierStatus != 'ACCEPTED') return const [];
  switch (status) {
    case 'BOUGHT':
      return const [('PICKED_UP', 'Achats récupérés')];
    case 'PICKED_UP':
      return const [('DELIVERED', 'Achats livrés')];
  }
  return const [];
}

bool marketCustomerCanCancel(String? status) => status == 'SENT' || status == 'REFUSED';

/// Le client peut renvoyer une liste refusée tant que le jour de marché
/// n'est pas passé (la base refuse ensuite).
bool marketCustomerCanResend(String? status, {Object? marketDate, DateTime? today}) {
  if (status != 'REFUSED') return false;
  final day = DateTime.tryParse('${marketDate ?? ''}');
  if (day == null) return true;
  final now = today ?? DateTime.now();
  return !DateTime(day.year, day.month, day.day).isBefore(DateTime(now.year, now.month, now.day));
}

bool marketCustomerCanRate(Map<String, dynamic> errand) => errand['status'] == 'DELIVERED' && errand['rated'] != true;

/// Lit la liste tapée par le client : une ligne par produit,
/// « Tomates : 2 tas » ou « Tomates - 2 tas » ou juste « Soumbala ».
List<Map<String, String>> parseMarketItems(String text) {
  final items = <Map<String, String>>[];
  for (final raw in text.split('\n')) {
    final line = raw.trim().replaceFirst(RegExp(r'^[-•*]\s*'), '');
    if (line.length < 2) continue;
    final match = RegExp(r'^(.+?)\s*[:\-–]\s*(.+)$').firstMatch(line);
    final name = (match?.group(1) ?? line).trim();
    final qty = match?.group(2)?.trim() ?? '';
    if (name.length < 2) continue;
    items.add({
      'name': name.length > 80 ? name.substring(0, 80) : name,
      if (qty.isNotEmpty) 'qty': qty.length > 40 ? qty.substring(0, 40) : qty,
    });
    if (items.length == 40) break;
  }
  return items;
}

/// « Tomates (2 tas) » pour chaque produit.
String marketItemLine(Object? item) {
  if (item is! Map) return '';
  final name = '${item['name'] ?? ''}'.trim();
  final qty = '${item['qty'] ?? ''}'.trim();
  return qty.isEmpty || qty == 'null' ? name : '$name ($qty)';
}

/// « 14/03 » pour une date de la base (AAAA-MM-JJ).
String marketDateText(Object? value) {
  final d = DateTime.tryParse('$value');
  if (d == null) return '';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${marketDayLabels[d.weekday]} ${two(d.day)}/${two(d.month)}';
}

/// Les prochains jours que le client peut choisir (aujourd'hui + 14 jours).
List<DateTime> marketNextDays(DateTime today, {int count = 15}) {
  final start = DateTime(today.year, today.month, today.day);
  return [for (var i = 0; i < count; i++) start.add(Duration(days: i))];
}

String marketDateParam(DateTime d) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)}';
}

const _errors = <String, String>{
  'handover_code_wrong': 'Code incorrect. Demandez à nouveau le code à 4 chiffres.',
  'code_attempts_locked': 'Trop de codes faux : réessayez dans 30 minutes.',
  'agent_not_approved': 'Votre compte d’agent d’achat n’est pas encore validé.',
  'courier_not_approved': 'Votre compte de livreur n’est pas encore validé.',
  'market_days_required': 'Choisissez au moins un jour de marché.',
  'display_name_invalid': 'Nom invalide (2 à 120 caractères).',
  'zone_required': 'Indiquez votre marché.',
  'phone_invalid': 'Numéro de téléphone invalide.',
  'application_not_found': 'Envoyez d’abord votre demande.',
  'market_date_invalid': 'Choisissez un jour entre aujourd’hui et les 30 prochains jours.',
  'budget_invalid': 'Montant invalide (500 à 1 000 000 FCFA).',
  'address_required': 'Indiquez l’adresse de livraison.',
  'items_invalid': 'Écrivez au moins un produit (40 au plus).',
  'agent_unavailable': 'Cet agent n’est plus disponible. Choisissez-en un autre.',
  'agent_not_at_market': 'Cet agent n’est pas au marché ce jour-là.',
  'too_many_open_lists': 'Vous avez déjà 5 listes en attente. Attendez une réponse ou annulez-en une.',
  'invalid_status': 'Cette étape n’est plus possible. Actualisez la page.',
  'reason_invalid': 'Choisissez une raison.',
  'reason_required': 'Expliquez la raison en quelques mots.',
  'proposed_amount_invalid': 'Le montant proposé doit être plus élevé que celui du client.',
  'spent_amount_invalid': 'La somme dépensée doit être entre 1 FCFA et le montant du client.',
  'courier_already_chosen': 'Un livreur est déjà appelé pour cette liste.',
  'courier_unavailable': 'Ce livreur n’est plus disponible.',
  'delivery_fee_invalid': 'Prix de livraison invalide.',
  'not_rateable': 'La note est possible une fois les achats livrés.',
  'rating_invalid': 'Choisissez une note de 1 à 5.',
  'kyc_missing': 'Impossible de valider : la pièce d’identité n’a pas encore été envoyée.',
  'amount_invalid': 'Montant invalide.',
  'owner_only': 'Réservé à la propriétaire.',
  'not_found': 'Liste introuvable.',
  'not_authorized': 'Action non autorisée.',
};

String marketErrorMessage(Object error) {
  final text = error.toString();
  for (final e in _errors.entries) {
    if (text.contains(e.key)) return e.value;
  }
  return friendlyErrorWith('Action impossible', error);
}
