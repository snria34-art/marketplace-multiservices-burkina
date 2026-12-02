/// Catalogue fictif de démonstration pour prévisualiser chaque catégorie.
/// Ces articles ne sont pas des offres réelles et ne doivent jamais être commandés.
class DemoCatalog {
  DemoCatalog._();

  static const Map<String, String> _typeNames = {
    'a-la-une': 'À la une',
    'mode-accessoires': 'Mode',
    'electronique': 'Électronique',
    'maison-cuisine': 'Maison',
    'alimentation': 'Alimentation',
    'beaute-soins': 'Beauté',
    'agriculture': 'Agriculture',
    'auto-moto': 'Auto & moto',
    'sports-loisirs': 'Sports & loisirs',
    'livres-bureau': 'Livres & bureau',
    'services-proximite': 'Services de proximité',
    'mobilite-transport': 'Mobilité & transport',
  };

  static const Map<String, Map<String, String>> _taxonomy = {
    'a-la-une': {
      'nouveautes': 'Nouveautés',
      'bonnes-affaires': 'Bonnes affaires',
      'ventes-flash': 'Ventes flash',
      'achats-groupes': 'Achats groupés',
    },
    'mode-accessoires': {
      'vetements': 'Vêtements',
      'chaussures': 'Chaussures',
      'sacs-accessoires': 'Sacs & accessoires',
      'bijoux-montres': 'Bijoux & montres',
    },
    'electronique': {
      'telephones': 'Téléphones',
      'informatique': 'Informatique',
      'television-audio': 'Télévision & audio',
      'accessoires-electroniques': 'Accessoires électroniques',
    },
    'maison-cuisine': {
      'meubles': 'Meubles',
      'cuisine': 'Cuisine',
      'decoration': 'Décoration',
      'electromenager': 'Électroménager',
    },
    'alimentation': {
      'epicerie': 'Épicerie',
      'fruits-legumes': 'Fruits & légumes',
      'boissons': 'Boissons',
      'produits-frais': 'Produits frais',
      'produits-date-courte': 'Dates courtes / anti-gaspillage',
    },
    'beaute-soins': {
      'cosmetiques': 'Cosmétiques',
      'soins-corps': 'Soins du corps',
      'parfums': 'Parfums',
      'coiffure': 'Coiffure',
    },
    'agriculture': {
      'cereales': 'Céréales',
      'semences': 'Semences',
      'elevage': 'Élevage',
      'materiel-agricole': 'Matériel agricole',
    },
    'auto-moto': {
      'pieces-auto': 'Pièces auto',
      'pieces-moto': 'Pièces moto',
      'pneus': 'Pneus',
      'accessoires-auto-moto': 'Accessoires auto-moto',
    },
    'sports-loisirs': {
      'fitness': 'Fitness',
      'sports': 'Sports',
      'jouets': 'Jouets',
      'loisirs': 'Loisirs',
    },
    'livres-bureau': {
      'livres': 'Livres',
      'fournitures-scolaires': 'Fournitures scolaires',
      'papeterie': 'Papeterie',
      'materiel-bureau': 'Matériel de bureau',
    },
    'services-proximite': {
      'depannage-mecanique': 'Mécanique & dépannage',
      'services-a-domicile': 'Services à domicile',
      'beaute-bien-etre': 'Beauté & bien-être',
      'cours-formation': 'Cours & formations',
    },
    'mobilite-transport': {
      'moto-taxi': 'Moto-taxi',
      'taxi-urbain': 'Taxi urbain',
      'location-mobilite': 'Location moto & véhicule',
      'transport-interurbain': 'Transport interurbain',
    },
  };

  static final List<Map<String, dynamic>> categoryTypes = [
    for (final entry in _typeNames.entries)
      {
        'id': 'demo-type-${entry.key}',
        'name': entry.value,
        'slug': entry.key,
        'is_active': true,
        'sort_order': _typeNames.keys.toList().indexOf(entry.key) * 10,
      },
  ];

  static final List<Map<String, dynamic>> categories = [
    for (final type in _taxonomy.entries)
      for (final category in type.value.entries)
        {
          'id': 'demo-category-${category.key}',
          'category_type_id': 'demo-type-${type.key}',
          'parent_id': null,
          'name': category.value,
          'slug': category.key,
          'is_active': true,
          'sort_order': type.value.keys.toList().indexOf(category.key) * 10,
        },
  ];

  static final List<Map<String, dynamic>> products = [
    _p('nouveautes','Sac Faso Élégance',18500,22000,'Mode Kady','Sac urbain inspiré des tissus du Burkina.'),
    _p('bonnes-affaires','Ventilateur rechargeable 16 pouces',22500,28000,'Électro Wendpanga','Ventilateur rechargeable pour les périodes de chaleur.'),
    _p('ventes-flash','Mixeur multifonction 2 bols',16500,21000,'Maison pratique BF','Mixeur de cuisine compact à deux bols.'),
    _p('achats-groupes','Pack familial de draps 6 pièces',12000,15000,'Déco Yennenga','Ensemble de literie fictif pour achat groupé.'),

    _p('vetements','Ensemble Faso homme',12500,15000,'Mode Kady','Ensemble deux pièces pour homme.'),
    _p('chaussures','Baskets urbaines Koudougou',18000,22000,'Chaussures du Centre','Baskets de ville confortables.'),
    _p('sacs-accessoires','Sac à main bogolan',14500,18000,'Atelier Sira','Sac à main avec motif inspiré du bogolan.'),
    _p('bijoux-montres','Montre classique Sahel',9500,12000,'Bijoux du Faso','Montre fantaisie à bracelet réglable.'),

    _p('telephones','Smartphone démo 128 Go',78500,85000,'Tech Ouaga','Téléphone fictif de démonstration, 128 Go.'),
    _p('informatique','Ordinateur portable bureautique',185000,210000,'Digital BF','Ordinateur fictif pour bureautique et études.'),
    _p('television-audio','Téléviseur LED 43 pouces',115000,130000,'Tech Ouaga','Téléviseur LED fictif avec HDMI.'),
    _p('accessoires-electroniques','Écouteurs Bluetooth',8500,10500,'Accessoires Faso','Écouteurs sans fil de démonstration.'),

    _p('meubles','Canapé 3 places contemporain',165000,185000,'Meubles du Faso','Canapé fictif trois places.'),
    _p('cuisine','Service de table 24 pièces',18500,22000,'Maison pratique BF','Service de table pour six personnes.'),
    _p('decoration','Lampe décorative solaire',7500,9500,'Déco Yennenga','Lampe décorative à énergie solaire.'),
    _p('electromenager','Réfrigérateur 180 litres',145000,160000,'Électro Wendpanga','Réfrigérateur fictif pour présentation.'),

    _p('epicerie','Riz local 25 kg',11500,13000,'Épicerie du Marché','Sac de riz local, prix de démonstration.'),
    _p('fruits-legumes','Panier de fruits de saison',6500,7500,'Le Panier Vert','Panier fictif de fruits de saison.'),
    _p('boissons','Jus de bissap 1 litre',1500,1800,'Saveurs du Faso','Boisson fictive au bissap.'),
    _p('produits-frais','Yaourt nature 500 ml',900,1100,'Fraîcheur BF','Produit frais fictif, non destiné à la vente.'),
    _p('produits-date-courte','Panier anti-gaspillage du jour',2500,4500,'Marché Démo','Lot alimentaire fictif à date courte, exemple de réduction anti-gaspillage.', isExpirable: true, expiryInDays: 2),

    _p('cosmetiques','Beurre de karité 250 g',2500,3000,'Beauté Sahel','Beurre de karité de démonstration.'),
    _p('soins-corps','Lait hydratant karité',4500,5500,'Beauté Sahel','Lait corporel fictif au karité.'),
    _p('parfums','Eau de parfum Oud',8500,10000,'Parfums Yennenga','Parfum fictif pour présentation du catalogue.'),
    _p('coiffure','Kit accessoires coiffure',6000,7500,'Salon Élégance','Kit de coiffure et accessoires.'),

    _p('cereales','Maïs blanc 50 kg',14000,15500,'Agri Faso','Sac de maïs blanc, prix fictif.'),
    _p('semences','Semences de niébé 5 kg',5500,6500,'Semences du Centre','Lot fictif de semences de niébé.'),
    _p('elevage','Aliment volaille 25 kg',12500,14000,'Agri Faso','Aliment fictif pour élevage de volailles.'),
    _p('materiel-agricole','Pulvérisateur agricole 16 L',18500,22000,'Équipement Rural','Pulvérisateur manuel de démonstration.'),

    _p('pieces-auto','Batterie automobile 60 Ah',48000,55000,'Auto Pièces BF','Batterie automobile fictive.'),
    _p('pieces-moto','Casque moto homologué',16500,19000,'Moto Accessoires','Casque de démonstration, vérifier les normes avant achat réel.'),
    _p('pneus','Pneu moto 17 pouces',12500,14500,'Moto Accessoires','Pneu moto fictif de présentation.'),
    _p('accessoires-auto-moto','Kit entretien moto',7500,9000,'Auto Pièces BF','Kit fictif d’entretien courant.'),

    _p('fitness','Tapis de fitness',9500,11500,'Sport Sahel','Tapis de sport antidérapant.'),
    _p('sports','Ballon de football taille 5',8500,10000,'Sport Sahel','Ballon de football de démonstration.'),
    _p('jouets','Jeu de construction éducatif',6500,8000,'Jouets du Faso','Jeu éducatif fictif pour enfants.'),
    _p('loisirs','Hamac de jardin',12000,14500,'Loisirs BF','Hamac de détente pour extérieur.'),

    _p('livres','Livre de contes du Burkina',4500,5500,'Librairie Wendpanga','Livre fictif de contes et récits.'),
    _p('fournitures-scolaires','Pack rentrée scolaire',7500,9000,'Papeterie du Centre','Pack fictif de fournitures scolaires.'),
    _p('papeterie','Carnet premium A5',1800,2200,'Papeterie du Centre','Carnet A5 pour notes et organisation.'),
    _p('materiel-bureau','Chaise de bureau réglable',45000,52000,'Bureau Confort','Chaise de bureau de démonstration.'),

    _p('depannage-mecanique','Diagnostic moto 125 cc',5000,6500,'Garage Démo','Prestation fictive de diagnostic mécanique pour une moto.'),
    _p('services-a-domicile','Dépannage plomberie à domicile',7500,9500,'Maison Services Démo','Prestation fictive de dépannage plomberie à domicile.'),
    _p('beaute-bien-etre','Coiffure protectrice',8000,10000,'Salon Démo','Prestation fictive de coiffure et mise en beauté.'),
    _p('cours-formation','Initiation informatique',10000,12000,'Formation Démo','Séance fictive d’initiation à l’informatique.'),
    _p('moto-taxi','Course moto-taxi de quartier',1500,2000,'Mobilité Démo','Course fictive de moto-taxi, trajet court en ville.'),
    _p('taxi-urbain','Course taxi urbain',2500,3500,'Taxi Démo','Trajet fictif en taxi urbain.'),
    _p('location-mobilite','Location moto 24 heures',10000,12000,'Location Démo','Exemple fictif de location de moto pour 24 heures.'),
    _p('transport-interurbain','Billet Ouaga – Bobo',5000,6000,'Transport Démo','Billet fictif de transport interurbain, sans valeur de voyage.'),
  ];

  static Map<String, dynamic> _p(
    String categorySlug,
    String name,
    int price,
    int compareAt,
    String shop,
    String description, {
    bool isExpirable = false,
    int? expiryInDays,
  }) => {
    'id': 'demo-$categorySlug',
    'category_slug': categorySlug,
    'name': name,
    'slug': 'demo-$categorySlug',
    'description': description,
    'price': price,
    'compare_at_price': compareAt,
    'status': 'DEMO',
    'is_demo': true,
    'is_expirable': isExpirable,
    'expiry_date': expiryInDays == null
        ? null
        : DateTime.now().add(Duration(days: expiryInDays)).toIso8601String(),
    'product_images': const <Map<String, dynamic>>[],
    'shops': {'name': shop, 'status': 'DEMO'},
  };

  static List<Map<String, dynamic>> filter({
    String? categorySlug,
    String? searchQuery,
    int offset = 0,
    int limit = 24,
  }) {
    final query = searchQuery?.trim().toLowerCase() ?? '';
    final filtered = products.where((product) {
      final categoryMatches = categorySlug == null ||
          categorySlug.isEmpty ||
          product['category_slug'] == categorySlug;
      final text = '${product['name']} ${product['description']} ${product['shops']['name']}'
          .toLowerCase();
      return categoryMatches && (query.isEmpty || text.contains(query));
    }).toList(growable: false);
    if (offset >= filtered.length) return const [];
    return filtered.skip(offset).take(limit).toList(growable: false);
  }
}
