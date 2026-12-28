import '../security/security_messages.dart';

/// Phrase claire à montrer à l'écran pour une erreur.
///
/// Les textes techniques (codes de la base, noms de fonctions, messages en
/// anglais) ne sont jamais affichés : ils ne disent rien au client et
/// dévoilent le fonctionnement interne de l'App.
String friendlyError(Object? error) {
  if (error == null) return _generic;
  final security = securityErrorMessage(error);
  if (security != null) return security;

  final raw = error.toString();
  final lower = raw.toLowerCase();

  if (_networkHints.any(lower.contains)) {
    return 'Pas de connexion internet. Vérifiez la connexion et réessayez.';
  }
  if (lower.contains('jwt expired') ||
      lower.contains('invalid jwt') ||
      lower.contains('refresh_token') ||
      lower.contains('not_authenticated') ||
      lower.contains('session_not_found')) {
    return 'Votre session a expiré. Reconnectez-vous puis réessayez.';
  }

  final message = _serverMessage(raw);
  // Certains codes du serveur sont en majuscules (TIME_SLOT_UNAVAILABLE…) :
  // la recherche ne tient pas compte des majuscules.
  final lowerMessage = message.toLowerCase();
  final known = _codes[message] ?? _codes[lowerMessage];
  if (known != null) return known;
  // Erreurs de connexion (Supabase Auth) : le code dit mieux que le message.
  final code = RegExp(r'code: ([a-z_]+)').firstMatch(raw)?.group(1);
  final knownCode = code == null ? null : _codes[code];
  if (knownCode != null) return knownCode;
  for (final entry in _codes.entries) {
    if (message.contains(entry.key) ||
        lowerMessage.contains(entry.key.toLowerCase())) {
      return entry.value;
    }
  }
  if (lower.contains('42501') || lower.contains('permission denied')) {
    return 'Cette action n’est pas autorisée pour votre compte.';
  }
  // Message déjà rédigé en français par le serveur : on peut le montrer.
  if (_looksFrench(message)) return message;
  return _generic;
}

/// Même chose, précédée d'une courte phrase (« Envoi impossible. … »).
String friendlyErrorWith(String lead, Object? error) => '$lead. ${friendlyError(error)}';

const _generic = 'Une erreur est survenue. Réessayez dans un instant.';

const _networkHints = [
  'socketexception',
  'clientexception',
  'timeoutexception',
  'failed host lookup',
  'connection refused',
  'connection reset',
  'connection closed',
  'network is unreachable',
  'xmlhttprequest',
  'failed to fetch',
];

/// Garde seulement le message d'une PostgrestException ou autre exception.
String _serverMessage(String raw) {
  final m = RegExp(r'message: ([^,)]*)').firstMatch(raw);
  final text = (m?.group(1) ?? raw).trim();
  return text.replaceFirst(RegExp(r'^(Exception|StateError|Bad state): ?'), '').trim();
}

bool _looksFrench(String text) {
  if (text.isEmpty || text.length > 220) return false;
  if (RegExp(r'[a-z]_[a-z]').hasMatch(text)) return false;
  return RegExp(r'[éèêàâçôûî’]').hasMatch(text);
}

const _codes = <String, String>{
  'admin_required': 'Réservé à l’équipe de l’App.',
  'admin_access_required': 'Réservé à l’équipe de l’App.',
  'owner_only': 'Réservé à la propriétaire de l’App.',
  'not_authorized': 'Cette action n’est pas autorisée pour votre compte.',
  'not_allowed': 'Cette action n’est pas autorisée pour votre compte.',
  'forbidden': 'Cette action n’est pas autorisée pour votre compte.',
  'courier_role_required': 'Réservé aux livreurs validés.',
  'seller_required': 'Réservé aux boutiques validées.',
  'seller_not_found': 'Boutique introuvable.',
  'shop_not_owned': 'Cette boutique n’est pas la vôtre.',
  'product_not_owned': 'Cet article n’est pas le vôtre.',
  'order_not_owned': 'Cette commande n’est pas la vôtre.',
  'order_not_found': 'Commande introuvable.',
  'order_group_not_found': 'Commande introuvable.',
  'product_not_found': 'Article introuvable.',
  'product_unavailable': 'Cet article n’est plus disponible.',
  'payment_not_found': 'Paiement introuvable.',
  'refund_not_found': 'Remboursement introuvable.',
  'request_not_found': 'Demande introuvable.',
  'application_not_found': 'Demande introuvable.',
  'ticket_not_found': 'Demande introuvable.',
  'cart_item_not_found': 'Cet article n’est plus dans votre panier. Actualisez la page.',
  'product_has_orders': 'Cet article a déjà été commandé : il ne peut pas être supprimé. Vous pouvez l’archiver.',
  'product_has_history': 'L’équipe a déjà pris une décision sur cet article : il ne peut pas être supprimé. Vous pouvez l’archiver.',
  'product_in_menu': 'Cet article est dans le menu de votre restaurant : retirez-le du menu avant de le supprimer.',
  'product_not_archived': 'Cet article n’est pas archivé.',
  'max_uses_below_used': 'Le nombre maximal d’utilisations ne peut pas être inférieur aux utilisations déjà faites.',
  'coupon_dates_invalid': 'La date de fin doit être après la date de début.',
  'coupon_not_owned': 'Ce coupon n’appartient pas à votre boutique.',
  'coupon_not_found': 'Coupon introuvable. Actualisez la page.',
  'pickup_point_position_invalid': 'Position GPS invalide.',
  'payout_reference_required': 'Indiquez la référence de la transaction.',
  'payout_reference_too_long': 'Référence trop longue (200 caractères au plus).',
  'payout_reason_required': 'Indiquez le motif de l’échec.',
  'payout_not_pending': 'Cette demande a déjà été traitée. Actualisez la page.',
  'payout_not_found': 'Demande de versement introuvable. Actualisez la page.',
  'insufficient_stock': 'Stock insuffisant pour cet article. Réduisez la quantité.',
  'insufficient_inventory': 'Stock insuffisant pour cet article. Réduisez la quantité.',
  'variant_required': 'Choisissez d’abord une taille ou un modèle.',
  'shop_on_vacation': 'Cette boutique est en congé pour le moment.',
  'dispute_already_open': 'Un litige est déjà ouvert pour cette commande.',
  'coupon_code_already_exists': 'Ce code promo existe déjà. Choisissez-en un autre.',
  'coupon_code_invalid': 'Code promo invalide : 3 à 32 lettres ou chiffres, sans espace.',
  'percent_too_high': 'Réduction trop forte : 90 % au plus.',
  'discount_value_invalid': 'Indiquez une réduction supérieure à 0.',
  'max_uses_invalid': 'Le nombre d’utilisations doit être supérieur à 0.',
  'min_order_invalid': 'Montant minimum de commande invalide.',
  'invalid_hours': 'Horaires ou durée invalides.',
  'invalid_start': 'Date de début invalide : 30 jours au plus à l’avance.',
  'product_not_allowed': 'Cet article n’est pas le vôtre.',
  'category_not_in_family': 'Cette catégorie n’est pas dans la famille de votre boutique.',
  'family_invalid': 'Famille de produits introuvable. Actualisez la page.',
  'category_in_use': 'Cette catégorie contient encore des articles : elle ne peut pas être supprimée.',
  'delivery_qr_expired': 'Ce code de livraison a expiré. Demandez-en un nouveau.',
  'delivery_already_done': 'Cette livraison est déjà faite.',
  'code_attempts_locked': 'Trop d’essais de code. Patientez quelques minutes puis réessayez.',
  'assignment_not_available': 'Cette course n’est plus disponible.',
  'package_not_in_courier_possession': 'Ce colis n’est pas entre vos mains.',
  'package_not_ready': 'Ce colis n’est pas encore prêt.',
  'courier_has_active_orders': 'Ce livreur a encore des livraisons en cours.',
  'company_already_registered': 'Cette société de livraison est déjà inscrite.',
  'not_found': 'Élément introuvable. Actualisez la page.',
  'status_invalid': 'Cette étape n’est plus possible. Actualisez la page.',
  'invalid_status': 'Cette étape n’est plus possible. Actualisez la page.',
  'invalid_group_transition': 'Cette étape n’est plus possible. Actualisez la page.',
  'order_not_cancellable': 'Cette commande ne peut plus être annulée.',
  'order_already_shipped': 'Le colis est déjà parti : la commande ne peut plus être annulée. Contactez le service client.',
  'group_cancellation_after_dispatch_not_allowed':
      'Le colis est déjà parti : la commande ne peut plus être annulée. Contactez le service client.',
  'group_inventory_already_consumed':
      'Le colis est déjà parti : la commande ne peut plus être annulée. Contactez le service client.',
  'unpaid_order_has_dispatched':
      'Le colis est déjà parti : la commande ne peut plus être annulée. Contactez le service client.',
  'unpaid_order_inventory_already_consumed':
      'Le colis est déjà parti : la commande ne peut plus être annulée. Contactez le service client.',
  'order_payment_already_settled': 'Cette commande est déjà payée : demandez plutôt un remboursement.',
  'only_cash_on_delivery_cancellable': 'Seules les commandes payées à la livraison peuvent être annulées ici.',
  'group_buy_order_not_cancellable': 'Une commande d’achat groupé ne peut pas être annulée ici.',
  'return_not_open': 'Ce retour est déjà clos. Actualisez la page.',
  'return_not_found': 'Demande de retour introuvable. Actualisez la page.',
  'return_already_decided': 'Cette demande de retour a déjà été traitée. Actualisez la page.',
  'return_note_required': 'Indiquez le motif : le client le verra.',
  'redeliver_not_available': 'Une nouvelle livraison n’est pas possible pour un colis rapporté.',
  'manual_completion_not_for_provider': 'Ce remboursement ne peut pas être clos à la main.',
  'refund_allocations_required_or_unbalanced':
      'Répartissez d’abord le remboursement entre les boutiques concernées.',
  'provider_reference_required': 'Indiquez une référence.',
  'invalid_variant': 'Choisissez une taille ou un modèle valable.',
  'invalid_quantity': 'Quantité invalide.',
  'quantity_must_be_positive': 'Quantité invalide.',
  'stock_below_reserved': 'Le stock ne peut pas être inférieur aux articles déjà réservés.',
  'variant_stock_not_configured': 'Le stock de cette variante n’est pas encore réglé.',
  'reason_required': 'Indiquez un motif.',
  'message_invalid': 'Écrivez un message (4 000 caractères au plus).',
  'phone_invalid': 'Numéro de téléphone invalide.',
  'price_invalid': 'Prix invalide.',
  'amount_invalid': 'Montant invalide.',
  'invalid_fee': 'Montant invalide.',
  'zone_required': 'Indiquez votre zone.',
  'shop_name_invalid': 'Nom de boutique invalide.',
  'shop_name_taken': 'Ce nom de boutique est déjà pris.',
  'restaurant_required': 'Réservé aux restaurants.',
  'agent_not_approved': 'Votre demande d’agent n’est pas encore validée.',
  'agent_day_not_open': 'Ouvrez d’abord votre journée.',
  'active_authentication_required': 'Reconnectez-vous puis réessayez.',
  'coupon_not_applicable': 'Ce code promo ne concerne aucun article de votre panier.',
  'coupon_invalid': 'Code promo inconnu ou désactivé.',
  'coupon_expired': 'Ce code promo a expiré.',
  'coupon_minimum_not_reached': 'Montant minimum du code promo non atteint.',
  'cod_amount_too_high': 'Montant trop élevé pour le paiement à la livraison.',
  'cod_too_many_open': 'Vous avez déjà des commandes à payer à la livraison en cours.',
  'cod_single_shop_only': 'Paiement à la livraison : une seule boutique par commande.',
  'cod_disabled': 'Le paiement à la livraison est momentanément indisponible.',
  'cod_identity_required':
      'Pour payer à la livraison, faites d’abord vérifier votre pièce d’identité (CNIB ou passeport).',
  'cod_blocked_failed_deliveries':
      'Le paiement à la livraison n’est plus proposé après plusieurs livraisons refusées ou manquées.',
  'cart_not_active_or_not_owned': 'Ce panier a déjà été commandé ou a changé : retournez au panier.',
  'duplicate key': 'Cet élément existe déjà.',
  // Connexion : changement d'e-mail ou de téléphone, codes reçus.
  'email_exists': 'Cette adresse e-mail est déjà utilisée par un autre compte.',
  'phone_exists': 'Ce numéro est déjà utilisé par un autre compte.',
  'email_address_invalid': 'Adresse e-mail invalide.',
  'email_address_not_authorized': 'Cette adresse ne peut pas recevoir nos e-mails pour le moment.',
  'over_email_send_rate_limit': 'Trop d’e-mails envoyés. Patientez quelques minutes puis réessayez.',
  'over_sms_send_rate_limit': 'Trop de SMS envoyés. Patientez quelques minutes puis réessayez.',
  'over_request_rate_limit': 'Trop d’essais. Patientez une minute puis réessayez.',
  'sms_send_failed': 'Le SMS n’a pas pu partir. Réessayez dans un instant.',
  'otp_expired': 'Code incorrect ou expiré. Demandez un nouveau code.',
  'invalid otp': 'Code incorrect ou expiré. Demandez un nouveau code.',
  'Token has expired or is invalid': 'Code incorrect ou expiré. Demandez un nouveau code.',
  'reauthentication_needed': 'Reconnectez-vous puis réessayez.',
  // Services (logement, beauté, location, événements…) et transport.
  'accommodation_not_available': 'Ce logement n’est plus proposé.',
  'accommodation_sold_out': 'Ce logement est complet pour ces dates. Choisissez d’autres dates.',
  'invalid_stay_period': 'Dates de séjour invalides : la date de départ doit être après la date d’arrivée.',
  'time_slot_unavailable': 'Ce créneau n’est plus libre. Choisissez une autre heure.',
  'invalid_schedule': 'Choisissez une date et une heure à venir.',
  'rental_already_booked': 'Déjà réservé sur cette période. Choisissez d’autres dates.',
  'rental_not_available': 'Cette location n’est plus proposée.',
  'invalid_rental_period': 'Période de location invalide : la fin doit être après le début.',
  'beauty_service_not_available': 'Cette prestation n’est plus proposée.',
  'home_service_not_available': 'Ce service n’est plus proposé.',
  'digital_service_not_available': 'Ce service n’est plus proposé.',
  'creative_service_not_available': 'Ce service n’est plus proposé.',
  'course_not_available': 'Cette formation n’est plus proposée.',
  'already_enrolled': 'Vous êtes déjà inscrit à cette formation.',
  'job_not_available': 'Cette offre d’emploi n’est plus ouverte.',
  'already_applied': 'Vous avez déjà postulé à cette offre.',
  'event_not_available': 'Cet événement n’est plus proposé.',
  'event_already_started': 'Cet événement a déjà commencé.',
  'event_capacity_reached': 'Il n’y a plus de places pour cet événement.',
  'capacity_exceeded': 'Il n’y a pas assez de places disponibles.',
  'invalid_guest_count': 'Nombre de personnes invalide.',
  'invalid_weight': 'Poids invalide.',
  'invalid_volume': 'Volume invalide.',
  'invalid_address': 'Adresse invalide. Vérifiez-la.',
  'invalid_location': 'Position invalide. Choisissez le lieu sur la carte.',
  'invalid_pickup_location': 'Lieu de départ invalide. Choisissez-le sur la carte.',
  'invalid_destination_location': 'Lieu d’arrivée invalide. Choisissez-le sur la carte.',
  'recipient_name_required': 'Indiquez le nom du destinataire.',
  'creative_booking_schedule_must_be_future': 'Choisissez une date à venir.',
  'quote_expired': 'Ce devis a expiré. Demandez un nouveau devis.',
  'ticket_cancelled': 'Billet annulé : il n’est plus valable.',
  'ticket_wrong_trip': 'Ce billet n’est pas pour ce départ.',
  'trip_not_boarding': 'Ce départ n’est plus ouvert à l’embarquement.',
  'trip_already_departed': 'Ce départ est déjà parti. Choisissez un autre horaire.',
};
