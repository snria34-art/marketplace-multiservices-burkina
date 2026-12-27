/// Tailles ou options qu'on peut prendre en achat groupé : les variantes
/// actives (rendues par `product_buy_options`) au prix normal du produit.
/// Une variante plus chère ou moins chère n'a pas de prix groupé
/// (le serveur la refuse : group_buy_variant_not_eligible).
///
/// [regularPrice] : prix normal du produit (`regular_price` du devis) ;
/// null tant que le devis n'est pas connu : toutes les variantes sont gardées.
List<Map<String, dynamic>> groupBuyVariantChoices(
  Map<String, dynamic> options, {
  Object? regularPrice,
}) {
  final regular = num.tryParse('${regularPrice ?? ''}');
  final raw = options['variants'];
  if (raw is! List) return const [];
  return [
    for (final v in raw.whereType<Map>())
      if (v['id'] != null &&
          (regular == null ||
              num.tryParse('${v['price'] ?? ''}') == null ||
              num.tryParse('${v['price']}') == regular))
        Map<String, dynamic>.from(v),
  ];
}

/// Message quand le client n'a pas choisi de taille ou d'option.
const groupBuyVariantRequired = 'Choisissez une taille ou une option.';
