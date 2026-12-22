/// Ce que la page « Devenir partenaire » propose selon l'état de la demande
/// fournisseur. L'espace fournisseur (`/seller/dashboard`) ne s'ouvre qu'après
/// validation : on n'y envoie donc jamais un fournisseur en attente ou refusé,
/// sinon il tombe sur « Accès restreint ».
enum SellerAction {
  /// Créer sa boutique (`/seller/shop`), possible avant la validation.
  createShop,

  /// Revoir sa boutique en attente (`/seller/shop`).
  prepareShop,

  /// Ouvrir l'espace fournisseur (`/seller/dashboard`) : validé seulement.
  openSpace,

  /// Ajouter ses vendeurs (`/seller/agents`) : validé seulement.
  addStaff,

  /// Renvoyer une demande refusée.
  resend,
}

class SellerRequestView {
  const SellerRequestView({required this.label, this.hint, required this.actions});

  final String label;
  final String? hint;
  final List<SellerAction> actions;
}

SellerRequestView sellerRequestView({required String? status, required int shops}) {
  switch ((status ?? '').toUpperCase()) {
    case 'VERIFIED':
    case 'APPROVED':
      return SellerRequestView(
        label: 'Validé',
        hint: shops == 0 ? 'Créez votre boutique pour publier vos articles.' : null,
        actions: shops == 0
            ? const [SellerAction.createShop]
            : const [SellerAction.openSpace, SellerAction.addStaff],
      );
    case 'REJECTED':
      return SellerRequestView(
        label: 'Refusé',
        hint: 'Votre demande a été refusée. Corrigez ce qui manque puis renvoyez-la : '
            'votre espace fournisseur s’ouvrira après validation.',
        actions: [
          SellerAction.resend,
          if (shops > 0) SellerAction.prepareShop,
        ],
      );
    default:
      return SellerRequestView(
        label: 'En cours de vérification',
        hint: shops == 0
            ? 'Préparez votre boutique en attendant : elle s’ouvrira après validation.'
            : 'Votre boutique attend la validation de l’administration. '
                'Vous pourrez ajouter vos articles ensuite.',
        actions: [shops == 0 ? SellerAction.createShop : SellerAction.prepareShop],
      );
  }
}
