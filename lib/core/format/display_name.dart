/// Noms affichés : une adresse e-mail n'est jamais un nom.
/// À l'inscription, la base recopie l'e-mail dans « display_name » ; il est
/// donc ignoré pour l'affichage et pour le champ du formulaire.
bool _ressembleAUnEmail(String value) => value.contains('@');

/// Nom présenté (en-tête « Moi ») : prénom suivi du nom, sinon le nom affiché
/// s'il n'est pas une adresse e-mail. Renvoie null quand aucun nom n'est connu.
String? nomPresentable({String? firstName, String? lastName, String? displayName}) {
  final complet = [firstName, lastName]
      .map((p) => (p ?? '').trim())
      .where((p) => p.isNotEmpty)
      .join(' ');
  if (complet.isNotEmpty) return complet;
  final affiche = (displayName ?? '').trim();
  if (affiche.isEmpty || _ressembleAUnEmail(affiche)) return null;
  return affiche;
}

/// Valeur du champ « Nom affiché » : vide quand il contient une adresse e-mail.
String champNomAffiche(String? displayName) {
  final affiche = (displayName ?? '').trim();
  return _ressembleAUnEmail(affiche) ? '' : affiche;
}
