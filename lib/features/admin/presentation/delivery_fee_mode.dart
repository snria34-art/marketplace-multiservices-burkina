/// Qui paie la livraison : les trois réglages possibles, dans l'ordre affiché.
const deliveryFeeModes = <String>['RULES', 'SELLER', 'FREE'];

/// Nom court du réglage.
String deliveryFeeModeTitle(String mode) => switch (mode) {
      'RULES' => 'Le client paie',
      'SELLER' => 'Le fournisseur paie',
      _ => 'Gratuite : tu paies le livreur',
    };

/// Ce que le réglage veut dire pour le client, la boutique et le livreur.
String deliveryFeeModeDetail(String mode) => switch (mode) {
      'RULES' => 'Le client paie le prix des tarifs à la commande. Le livreur reçoit ce prix.',
      'SELLER' =>
        'Le client ne paie rien. Le prix des tarifs est retenu sur les ventes de la boutique, et le livreur le reçoit.',
      _ => 'Le client ne paie rien. Le livreur reçoit le prix des tarifs, et c’est toi qui le paies.',
    };
