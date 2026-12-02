/// Ventilation d'un remboursement (AUD-02).
///
/// Le serveur (`set_refund_allocations`) reste l'autorité : il revérifie
/// propriété, quantités, plafonds et commissions. Ce modèle reproduit les
/// mêmes règles côté client pour guider l'administrateur avant l'envoi.
library;

/// Ligne de commande remboursable renvoyée par
/// `get_refund_allocation_candidates`.
class RefundAllocationCandidate {
  const RefundAllocationCandidate({
    required this.orderItemId,
    required this.orderGroupId,
    required this.sellerId,
    required this.orderedQuantity,
    required this.lineTotal,
    this.productName,
  });

  final String orderItemId;
  final String orderGroupId;
  final String sellerId;
  final int orderedQuantity;
  final int lineTotal;
  final String? productName;

  factory RefundAllocationCandidate.fromRow(Map<String, dynamic> row) {
    final itemId = row['order_item_id']?.toString() ?? '';
    final groupId = row['order_group_id']?.toString() ?? '';
    final sellerId = row['seller_id']?.toString() ?? '';
    final quantity = _toInt(row['ordered_quantity']);
    final total = _toInt(row['line_total']);
    if (itemId.isEmpty || groupId.isEmpty || quantity == null || quantity <= 0 || total == null || total < 0) {
      throw const FormatException('Ligne de commande remboursable invalide.');
    }
    return RefundAllocationCandidate(
      orderItemId: itemId,
      orderGroupId: groupId,
      sellerId: sellerId,
      orderedQuantity: quantity,
      lineTotal: total,
      productName: row['product_name']?.toString(),
    );
  }

  RefundAllocationCandidate withProductName(String? name) => RefundAllocationCandidate(
        orderItemId: orderItemId,
        orderGroupId: orderGroupId,
        sellerId: sellerId,
        orderedQuantity: orderedQuantity,
        lineTotal: lineTotal,
        productName: name,
      );

  /// Montant proposé pour [quantity] unités, arrondi à l'inférieur au franc
  /// pour ne jamais dépasser le total de la ligne.
  int suggestedAmount(int quantity) {
    if (quantity <= 0) return 0;
    if (quantity >= orderedQuantity) return lineTotal;
    return (lineTotal * quantity) ~/ orderedQuantity;
  }
}

/// Qui supporte la charge d'une allocation article.
enum RefundFunding { seller, platform }

/// Allocation saisie par l'administrateur.
class RefundAllocationDraft {
  const RefundAllocationDraft._({
    required this.type,
    required this.customerAmount,
    required this.sellerNetDebit,
    required this.commissionReversalAmount,
    required this.platformFundedAmount,
    this.orderItemId,
    this.quantity,
  });

  /// Article retourné. Par défaut, le vendeur supporte le montant ; une part
  /// de commission reversée réduit son débit net du même montant.
  factory RefundAllocationDraft.item({
    required String orderItemId,
    required int quantity,
    required int customerAmount,
    RefundFunding funding = RefundFunding.seller,
    int commissionReversalAmount = 0,
  }) {
    final platform = funding == RefundFunding.platform ? customerAmount : 0;
    final commission = funding == RefundFunding.seller ? commissionReversalAmount : 0;
    final seller = funding == RefundFunding.seller ? customerAmount - commission : 0;
    return RefundAllocationDraft._(
      type: 'ITEM',
      orderItemId: orderItemId,
      quantity: quantity,
      customerAmount: customerAmount,
      sellerNetDebit: seller,
      commissionReversalAmount: commission,
      platformFundedAmount: platform,
    );
  }

  /// Geste commercial ou frais (livraison…) entièrement à la charge de la
  /// plateforme : aucun vendeur n'est débité.
  factory RefundAllocationDraft.platformAdjustment(int amount) => RefundAllocationDraft._(
        type: 'PLATFORM_ADJUSTMENT',
        customerAmount: amount,
        sellerNetDebit: 0,
        commissionReversalAmount: 0,
        platformFundedAmount: amount,
      );

  final String type;
  final String? orderItemId;
  final int? quantity;
  final int customerAmount;
  final int sellerNetDebit;
  final int commissionReversalAmount;
  final int platformFundedAmount;

  Map<String, dynamic> toJson() => {
        'allocation_type': type,
        if (orderItemId != null) 'order_item_id': orderItemId,
        if (quantity != null) 'quantity': quantity,
        'customer_amount': customerAmount,
        'seller_net_debit': sellerNetDebit,
        'commission_reversal_amount': commissionReversalAmount,
        'platform_funded_amount': platformFundedAmount,
      };
}

/// Vérifie une ventilation avant envoi. Retourne la liste des erreurs
/// (vide si la ventilation est cohérente).
List<String> validateRefundAllocations({
  required int refundAmount,
  required List<RefundAllocationDraft> drafts,
  required List<RefundAllocationCandidate> candidates,
}) {
  final errors = <String>[];
  if (drafts.isEmpty) {
    errors.add('Ajoutez au moins une allocation.');
    return errors;
  }

  final byItem = {for (final c in candidates) c.orderItemId: c};
  final seenItems = <String>{};
  var total = 0;

  for (final draft in drafts) {
    if (draft.customerAmount <= 0) {
      errors.add('Chaque allocation doit avoir un montant positif.');
    }
    if (draft.sellerNetDebit < 0 || draft.commissionReversalAmount < 0 || draft.platformFundedAmount < 0) {
      errors.add('Les montants de ventilation ne peuvent pas être négatifs.');
    }
    if (draft.sellerNetDebit + draft.commissionReversalAmount + draft.platformFundedAmount != draft.customerAmount) {
      errors.add('Débit vendeur + commission + plateforme doit égaler le montant client.');
    }

    if (draft.type == 'ITEM') {
      final candidate = byItem[draft.orderItemId];
      if (candidate == null) {
        errors.add('Article inconnu pour cette commande.');
      } else {
        if (!seenItems.add(candidate.orderItemId)) {
          errors.add('Un même article ne peut apparaître qu\'une fois.');
        }
        final qty = draft.quantity ?? 0;
        if (qty <= 0 || qty > candidate.orderedQuantity) {
          errors.add('Quantité invalide pour ${candidate.productName ?? 'un article'}.');
        }
        if (draft.customerAmount > candidate.lineTotal) {
          errors.add('Montant supérieur au total de la ligne pour ${candidate.productName ?? 'un article'}.');
        }
      }
    }
    total += draft.customerAmount;
  }

  if (total != refundAmount) {
    errors.add('Total ventilé ($total F) différent du remboursement ($refundAmount F).');
  }
  return errors;
}

int? _toInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value == value.truncate() ? value.toInt() : null;
  if (value is String) {
    final parsed = num.tryParse(value);
    if (parsed == null || parsed != parsed.truncate()) return null;
    return parsed.toInt();
  }
  return null;
}

/// Convertit le montant d'un remboursement (numeric Postgres) en francs entiers.
int? parseXofAmount(dynamic value) => _toInt(value);
