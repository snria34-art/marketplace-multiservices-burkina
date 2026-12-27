/// Libellés français de l'entreprise de livraison (Chef des livreurs).
String companyOrderStatusLabel(String? status) => switch (status) {
      'CREATED' => 'À affecter',
      'ASSIGNED' => 'Affectée : en attente du livreur',
      'ACCEPTED' => 'Acceptée par le livreur',
      'PICKED_UP' => 'Colis récupéré',
      'RETURNING' => 'Livraison impossible : colis en retour',
      'DELIVERED' => 'Livrée',
      'CANCELLED' => 'Annulée',
      _ => status ?? '',
    };

String companyStatusLabel(String? status) => switch (status) {
      'PENDING' => 'En attente de validation par l’administrateur',
      'APPROVED' => 'Validée',
      'REJECTED' => 'Refusée',
      'SUSPENDED' => 'Suspendue',
      _ => status ?? '',
    };

String companyCourierStatusLabel(String? status) => switch (status) {
      'INVITED' => 'Invitation envoyée',
      'ACTIVE' => 'Dans l’entreprise',
      'REFUSED' => 'A refusé',
      _ => status ?? '',
    };

/// « Rue 1, Secteur 30, Ouagadougou » depuis une adresse JSON.
String companyAddressText(Object? raw) {
  if (raw is! Map) return '';
  final seen = <String>{};
  return [raw['address_line'], raw['sector'], raw['city']]
      .map((v) => v?.toString().trim() ?? '')
      .where((v) => v.isNotEmpty && seen.add(v.toLowerCase()))
      .join(', ');
}

/// Le prix n'est jamais calculé automatiquement : il est fixé par le livreur.
String companyFeeLabel(Object? fee) {
  final value = num.tryParse('$fee');
  if (value == null) return 'Prix à fixer par le livreur';
  final t = value.round().toString();
  final buf = StringBuffer();
  for (var i = 0; i < t.length; i++) {
    if (i > 0 && (t.length - i) % 3 == 0) buf.write(' ');
    buf.write(t[i]);
  }
  return '$buf FCFA';
}

String companyError(Object error) {
  final text = error.toString();
  const known = {
    'handover_code_wrong': 'Code incorrect. Demandez à nouveau le code à 4 chiffres.',
    'code_attempts_locked': 'Trop de codes faux : réessayez dans 30 minutes.',
    'company_not_approved': 'Votre entreprise n’est pas encore validée.',
    'company_already_registered': 'Vous avez déjà une entreprise.',
    'courier_code_invalid': 'Le code livreur doit avoir 8 caractères.',
    'courier_not_found': 'Aucun livreur avec ce code.',
    'courier_code_ambiguous': 'Code ambigu : demandez au livreur de vous le renvoyer.',
    'courier_not_in_company': 'Ce livreur n’a pas encore accepté votre invitation.',
    'courier_has_active_orders': 'Ce livreur a encore des courses en cours.',
    'order_not_assignable': 'Cette commande ne peut plus être affectée.',
    'order_not_editable': 'Cette commande ne peut plus être modifiée.',
    'order_not_cancellable': 'Cette commande ne peut plus être annulée.',
    'order_not_found': 'Commande introuvable.',
    'invalid_step': 'Cette étape n’est pas possible maintenant.',
    'invalid_fee': 'Prix invalide.',
    'address_required': 'Indiquez l’adresse de retrait et de livraison.',
    'invitation_not_found': 'Invitation introuvable.',
  };
  for (final e in known.entries) {
    if (text.contains(e.key)) return e.value;
  }
  return 'Action impossible. Réessayez.';
}
