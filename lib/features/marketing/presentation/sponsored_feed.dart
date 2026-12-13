/// Insère des produits sponsorisés dans la liste, un toutes les [every] cases,
/// sans doublon avec les produits déjà présents. Retourne des paires
/// (produit, estSponsorisé).
List<(Map<String, dynamic>, bool)> weaveSponsored(
  List<Map<String, dynamic>> products,
  List<Map<String, dynamic>> ads, {
  int every = 9,
}) {
  final shown = {for (final p in products) '${p['id']}'};
  final pool = [
    for (final a in ads)
      if (!shown.contains('${a['id']}')) a,
  ];
  final out = <(Map<String, dynamic>, bool)>[];
  var next = 0;
  for (var i = 0; i < products.length; i++) {
    out.add((products[i], false));
    if ((i + 1) % (every - 1) == 0 && next < pool.length) {
      out.add((pool[next++], true));
    }
  }
  return out;
}
