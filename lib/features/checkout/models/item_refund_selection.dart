/// Sélection d'articles pour une demande de remboursement client (AUD-02).
///
/// Le montant affiché n'est qu'une estimation : le serveur
/// (`request_item_refund`) recalcule le montant à partir du prix payé et des
/// demandes déjà en cours, et c'est ce montant qui fait foi.
library;

class RefundableItem {
  const RefundableItem({
    required this.orderItemId,
    required this.name,
    required this.quantity,
    required this.lineTotal,
    this.shopName,
  });

  final String orderItemId;
  final String name;
  final int quantity;
  final int lineTotal;
  final String? shopName;

  /// Construit les articles depuis les `order_groups` chargés par l'écran
  /// de commande (`order_items` imbriqués). Ignore les lignes invalides.
  static List<RefundableItem> fromGroups(List<Map<String, dynamic>> groups) {
    final items = <RefundableItem>[];
    for (final group in groups) {
      final shop = group['shops'];
      final shopName = shop is Map ? shop['name']?.toString() : null;
      final raw = group['order_items'];
      if (raw is! List) continue;
      for (final entry in raw) {
        if (entry is! Map) continue;
        final id = entry['id']?.toString() ?? '';
        final quantity = _toInt(entry['quantity']);
        final total = _toInt(entry['total_price']);
        if (id.isEmpty || quantity == null || quantity <= 0 || total == null || total <= 0) {
          continue;
        }
        items.add(RefundableItem(
          orderItemId: id,
          name: entry['product_name']?.toString() ?? 'Article',
          quantity: quantity,
          lineTotal: total,
          shopName: shopName,
        ));
      }
    }
    return items;
  }

  /// Estimation pour [selected] unités, au franc inférieur.
  int estimate(int selected) {
    if (selected <= 0) return 0;
    if (selected >= quantity) return lineTotal;
    return (lineTotal * selected) ~/ quantity;
  }
}

class ItemRefundSelection {
  ItemRefundSelection(this.items);

  final List<RefundableItem> items;
  final Map<String, int> _quantities = {};

  int quantityOf(String orderItemId) => _quantities[orderItemId] ?? 0;

  void setQuantity(String orderItemId, int quantity) {
    final item = items.where((i) => i.orderItemId == orderItemId).firstOrNull;
    if (item == null) return;
    final clamped = quantity.clamp(0, item.quantity);
    if (clamped == 0) {
      _quantities.remove(orderItemId);
    } else {
      _quantities[orderItemId] = clamped;
    }
  }

  bool get isEmpty => _quantities.isEmpty;

  int get estimatedTotal => items.fold(0, (sum, item) => sum + item.estimate(quantityOf(item.orderItemId)));

  /// Charge utile de `request_item_refund` : identifiants et quantités
  /// seulement, jamais de montant.
  List<Map<String, dynamic>> toPayload() => [
        for (final item in items)
          if (quantityOf(item.orderItemId) > 0)
            {'order_item_id': item.orderItemId, 'quantity': quantityOf(item.orderItemId)},
      ];
}

/// Message utilisateur pour les refus serveur connus.
String describeItemRefundError(Object error) {
  final text = error.toString();
  if (text.contains('refund_quantity_exceeds_remaining')) {
    return 'Une partie de ces articles fait déjà l\'objet d\'une demande.';
  }
  if (text.contains('refund_amount_exceeds_payment')) {
    return 'Le montant dépasse ce qui reste remboursable sur ce paiement.';
  }
  if (text.contains('no_successful_payment')) {
    return 'Aucun paiement confirmé pour cette commande.';
  }
  if (text.contains('refund_items_required')) {
    return 'Choisissez au moins un article.';
  }
  return 'Demande refusée. Réessayez ou contactez le support.';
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
