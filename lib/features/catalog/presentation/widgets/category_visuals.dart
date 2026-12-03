/// Libellés courts des onglets (comme 食品 · 百货 · 美妆 sur Pinduoduo) et
/// images de catégories (emoji en couleur, affichés tant qu'aucune photo
/// n'est fournie pour la catégorie).
library;

const _shortTypeLabels = {
  'epicerie-et-alimentation': 'Alimentation',
  'mode-et-habillement': 'Mode',
  'beaute-hygiene-et-soins': 'Beauté',
  'electronique-et-informatique': 'High-tech',
  'electromenager': 'Électroménager',
  'maison-meubles-et-decoration': 'Maison',
  'energie-solaire-et-electricite': 'Solaire',
  'bebe-enfants-et-maternite': 'Bébé',
  'sante-et-parapharmacie': 'Santé',
  'agriculture-elevage-et-peche': 'Agriculture',
  'construction-et-bricolage': 'Bricolage',
  'auto-moto-et-mobilite': 'Auto-moto',
  'sports-loisirs-et-plein-air': 'Sport',
  'livres-papeterie-et-bureau': 'Papeterie',
  'animaux-et-accessoires': 'Animaux',
  'artisanat-et-produits-locaux': 'Artisanat',
  'equipements-professionnels': 'Pro',
  'telecoms-et-objets-connectes': 'Télécoms',
  'produits-numeriques': 'Numérique',
  'emballage-et-commerce': 'Emballage',
  'securite-et-protection': 'Sécurité',
  'hotels-restaurants-et-cafes': 'Cuisine pro',
  'seconde-main-et-reconditionne': 'Occasion',
  'cadeaux-fetes-et-evenements': 'Fêtes',
};

const _typeEmoji = {
  'epicerie-et-alimentation': '🍚',
  'mode-et-habillement': '👗',
  'beaute-hygiene-et-soins': '💄',
  'electronique-et-informatique': '📱',
  'electromenager': '🧊',
  'maison-meubles-et-decoration': '🛋️',
  'energie-solaire-et-electricite': '☀️',
  'bebe-enfants-et-maternite': '🍼',
  'sante-et-parapharmacie': '🩺',
  'agriculture-elevage-et-peche': '🌾',
  'construction-et-bricolage': '🧱',
  'auto-moto-et-mobilite': '🏍️',
  'sports-loisirs-et-plein-air': '⚽',
  'livres-papeterie-et-bureau': '📚',
  'animaux-et-accessoires': '🐾',
  'artisanat-et-produits-locaux': '🧺',
  'equipements-professionnels': '🏪',
  'telecoms-et-objets-connectes': '📡',
  'produits-numeriques': '💾',
  'emballage-et-commerce': '📦',
  'securite-et-protection': '🧯',
  'hotels-restaurants-et-cafes': '🍽️',
  'seconde-main-et-reconditionne': '♻️',
  'cadeaux-fetes-et-evenements': '🎁',
};

/// Mots-clés (sans accents, minuscules) → image de la sous-catégorie.
const _keywordEmoji = <(String, String)>[
  ('sachet', '🛍️'), ('chauffe-eau', '🚿'), ('tablette', '📲'),
  ('litiere', '🐈'), ('oeuf', '🥚'),
  ('riz', '🍚'), ('mais', '🌽'), ('mil', '🌾'), ('farine', '🥖'),
  ('pate', '🍝'), ('huile', '🫗'), ('condiment', '🧂'), ('epice', '🌶️'),
  ('conserve', '🥫'), ('lait', '🥛'), ('oeuf', '🥚'), ('viande', '🥩'),
  ('poisson', '🐟'), ('fruit', '🥭'), ('legume', '🥬'), ('pain', '🍞'),
  ('patisserie', '🍰'), ('eau et', '💧'), ('jus', '🧃'),
  ('femme', '👗'), ('homme', '👔'), ('enfant', '🧒'), ('traditionnel', '👘'),
  ('faso dan fani', '🧵'), ('pagne', '🧵'), ('tissu', '🧵'), ('uniforme', '🥼'),
  ('chaussure', '👟'), ('sac', '👜'), ('ceinture', '🪢'), ('bijou', '💍'),
  ('montre', '⌚'), ('lunette', '🕶️'),
  ('cosmetique', '🧴'), ('maquillage', '💄'), ('parfum', '🌸'),
  ('capillaire', '💇'), ('meche', '💇‍♀️'), ('perruque', '💇‍♀️'),
  ('coiffure', '💈'), ('savon', '🧼'), ('lotion', '🧴'), ('peau', '🧴'),
  ('rasage', '🪒'), ('dentaire', '🪥'), ('accessoires beaute', '💅'),
  ('smartphone', '📱'), ('telephone', '📱'), ('tablette', '📲'),
  ('ordinateur', '💻'), ('ecran', '🖥️'), ('imprimante', '🖨️'),
  ('routeur', '📶'), ('modem', '📶'), ('composant', '💽'), ('stockage', '💾'),
  ('cable', '🔌'), ('chargeur', '🔌'), ('batterie', '🔋'), ('ecouteur', '🎧'),
  ('casque', '🎧'), ('enceinte', '🔊'), ('photo', '📷'), ('camera', '📹'),
  ('console', '🎮'), ('jeu', '🎮'),
  ('refrigerateur', '🧊'), ('congelateur', '🧊'), ('climatiseur', '❄️'),
  ('ventilateur', '🌀'), ('televiseur', '📺'), ('decodeur', '📺'),
  ('cuisiniere', '🍳'), ('four', '🍳'), ('micro-onde', '♨️'), ('mixeur', '🥤'),
  ('machine a laver', '🫧'), ('fer a repasser', '👕'), ('aspirateur', '🧹'),
  ('chauffe-eau', '🚿'), ('piece', '⚙️'),
  ('lit', '🛏️'), ('matelas', '🛏️'), ('salon', '🛋️'), ('fauteuil', '🛋️'),
  ('table', '🪑'), ('chaise', '🪑'), ('armoire', '🗄️'), ('rangement', '🗄️'),
  ('rideau', '🪟'), ('tapis', '🧶'), ('luminaire', '💡'), ('vaisselle', '🍽️'),
  ('ustensile', '🍴'), ('linge', '🧺'), ('nettoyage', '🧽'),
  ('panneau', '☀️'), ('kit solaire', '🔆'), ('onduleur', '🔋'),
  ('groupe', '⚡'), ('lampe', '🔦'), ('ampoule', '💡'), ('rallonge', '🔌'),
  ('protection electrique', '⚡'),
  ('bebe', '👶'), ('couche', '🧷'), ('poussette', '🛒'), ('berceau', '🛏️'),
  ('biberon', '🍼'), ('jouet', '🧸'), ('scolaire', '🎒'), ('maternite', '🤰'),
  ('secours', '⛑️'), ('thermometre', '🌡️'), ('tensiometre', '🩺'),
  ('balance', '⚖️'), ('mobilite', '🦽'), ('consommable', '🩹'),
  ('hygiene', '🧴'),
  ('semence', '🌱'), ('plant', '🌱'), ('engrais', '🪴'), ('outil', '🛠️'),
  ('motopompe', '💦'), ('irrigation', '💦'), ('pulverisateur', '💨'),
  ('bache', '⛺'), ('filet', '🥅'), ('aliment', '🐄'), ('elevage', '🐓'),
  ('apiculture', '🐝'), ('peche', '🎣'),
  ('ciment', '🧱'), ('fer', '🔩'), ('tole', '🏚️'), ('brique', '🧱'),
  ('pave', '🧱'), ('peinture', '🎨'), ('plomberie', '🚰'),
  ('carrelage', '🚽'), ('menuiserie', '🚪'), ('serrurerie', '🔐'),
  ('quincaillerie', '🔩'), ('outillage', '🧰'),
  ('moto', '🏍️'), ('velo', '🚲'), ('tricycle', '🛺'), ('voiture', '🚗'),
  ('pneu', '🛞'), ('moteur', '⚙️'), ('frein', '🛑'), ('gilet', '🦺'),
  ('antivol', '🔒'), ('garage', '🔧'),
  ('football', '⚽'), ('basketball', '🏀'), ('fitness', '🏋️'),
  ('martiaux', '🥋'), ('camping', '🏕️'), ('instrument', '🎸'),
  ('loisirs', '🎨'), ('livre', '📖'), ('manuel', '📘'), ('cahier', '📓'),
  ('stylo', '🖊️'), ('impression', '🖨️'), ('bureau', '🗂️'),
  ('administrative', '📎'), ('dessin', '✏️'),
  ('cage', '🏠'), ('niche', '🏠'), ('litiere', '🐈'), ('aquarium', '🐠'),
  ('toilettage', '🐩'), ('accessoire', '🎀'),
  ('vannerie', '🧺'), ('maroquinerie', '👜'), ('poterie', '🏺'),
  ('sculpture', '🗿'), ('decoration', '🪅'), ('transforme', '🫙'),
  ('commande', '✂️'), ('commerce', '🏪'), ('coiffure', '💈'),
  ('machine', '🏭'), ('manutention', '🛒'), ('rayonnage', '🗄️'),
  ('fixe', '☎️'), ('reseau', '📡'), ('antenne', '📡'), ('cablage', '🔌'),
  ('visioconference', '🎥'), ('connecte', '⌚'),
  ('logiciel', '💿'), ('formation', '🎓'), ('billet', '🎫'),
  ('abonnement', '🔁'), ('modele', '🧩'),
  ('sachet', '🛍️'), ('carton', '📦'), ('emballage', '🥡'),
  ('bouteille', '🍾'), ('etiquette', '🏷️'),
  ('extincteur', '🧯'), ('detecteur', '🚨'), ('eclairage', '🔦'),
  ('gant', '🧤'), ('verrerie', '🍷'), ('mobilier', '🪑'), ('cuisine', '🍳'),
  ('vitrine', '🪟'), ('refrigeration', '🧊'), ('hotelier', '🛏️'),
  ('occasion', '♻️'), ('vehicule', '🚗'), ('meuble', '🪑'),
  ('cadeau', '🎁'), ('panier', '🧺'), ('fete', '🎉'), ('mariage', '💍'),
  ('anniversaire', '🎂'), ('ceremonie', '🎊'), ('personnalise', '✨'),
];

String _plain(String value) {
  const from = 'àâäáãçéèêëíìîïñóòôöõúùûüÿ';
  const to = 'aaaaaceeeeiiiinooooouuuuy';
  final buffer = StringBuffer();
  for (final rune in value.toLowerCase().runes) {
    final char = String.fromCharCode(rune);
    if (char == 'œ') {
      buffer.write('oe');
      continue;
    }
    final index = from.indexOf(char);
    buffer.write(index >= 0 ? to[index] : char);
  }
  return buffer.toString();
}

/// Libellé court d'un onglet (« Épicerie et alimentation » → « Alimentation »).
String shortTypeLabel(String? slug, String name) {
  final short = slug == null ? null : _shortTypeLabels[slug];
  if (short != null) return short;
  final first = name.split(RegExp(r'[,·]| et ')).first.trim();
  return first.isEmpty ? name : first;
}

String typeEmoji(String? slug) => _typeEmoji[slug] ?? '🛍️';

/// Image (emoji) d'une sous-catégorie, à partir de son nom.
String categoryEmoji(String name, {String? typeSlug}) {
  final plain = _plain(name);
  for (final (keyword, emoji) in _keywordEmoji) {
    if (plain.contains(keyword)) return emoji;
  }
  return typeEmoji(typeSlug);
}
