import 'package:material_ui/material_ui.dart';

/// Couleurs de l'App : rouge, jaune et vert, les couleurs du Faso.
///
/// Règle de lisibilité : toute couleur utilisée pour un texte atteint au moins
/// 4,5:1 de contraste sur son fond (norme WCAG AA). Le jaune vif sert de fond
/// (avec un texte foncé) ou de décor ; pour écrire en jaune sur du blanc, on
/// utilise [yellowText]. Voir test/core/theme/app_colors_test.dart.
abstract final class AppColors {
  // ---------------------------------------------------------------- Rouge
  /// Actions principales, prix, promotions. Texte blanc dessus : 5,6:1.
  static const red = Color(0xFFCE1126);

  /// Rouge appuyé (bouton pressé, prix barré mis en valeur).
  static const redDark = Color(0xFFA50E1F);

  /// Fond rouge très pâle (étiquettes, encadrés).
  static const redSoft = Color(0xFFFDECEE);

  // ---------------------------------------------------------------- Jaune
  /// Jaune vif de l'étoile du drapeau : fonds, badges, indicateurs.
  /// Toujours avec un texte foncé ([onYellow]) : 11,8:1.
  static const yellow = Color(0xFFFCD116);

  /// Fond jaune pâle (encadrés d'information, puces sélectionnées).
  static const yellowSoft = Color(0xFFFFF6CC);

  /// Jaune foncé (or) lisible sur blanc : 5,3:1. Attentes, avertissements.
  static const yellowText = Color(0xFF8A6500);

  /// Texte posé sur du jaune.
  static const onYellow = Color(0xFF1A1A1A);

  /// Étoiles des avis (décor accompagné de la note en chiffres).
  static const star = Color(0xFFF2B600);

  // ----------------------------------------------------------------- Vert
  /// Confiance, livraison, succès. Texte blanc dessus : 4,8:1.
  static const green = Color(0xFF00843D);

  /// Vert appuyé.
  static const greenDark = Color(0xFF006B32);

  /// Fond vert pâle (écrire dessus en [greenDark] : 5,9:1).
  static const greenSoft = Color(0xFFE6F4EC);

  // -------------------------------------------------------------- Neutres
  static const ink = Color(0xFF1A1A1A);

  /// Texte secondaire lisible sur blanc et sur [background] (≥ 4,5:1).
  static const textMuted = Color(0xFF6B6B6B);
  static const background = Color(0xFFF7F8FA);
  static const surface = Colors.white;
  static const border = Color(0xFFDDDDDD);

  // ---------------------------------------------------------------- États
  /// Réussi, livré, actif.
  static const success = green;
  static const successSoft = greenSoft;

  /// En attente, à vérifier.
  static const warning = yellowText;
  static const warningSoft = yellowSoft;

  /// Erreur, annulé, litige, suppression.
  static const danger = Color(0xFFB3261E);
  static const dangerSoft = Color(0xFFFDECEA);

  /// Information neutre, en route.
  static const info = Color(0xFF37474F);
  static const infoSoft = Color(0xFFECEFF1);
}

/// Tonalité d'un état (commande, paiement, contrôle…), avec ses deux couleurs :
/// [foreground] pour le texte ou l'icône, [background] pour le fond.
enum StatusTone {
  success(AppColors.greenDark, AppColors.successSoft),
  warning(AppColors.warning, AppColors.warningSoft),
  danger(AppColors.danger, AppColors.dangerSoft),
  info(AppColors.info, AppColors.infoSoft),
  neutral(AppColors.textMuted, Color(0xFFF1F1F1));

  const StatusTone(this.foreground, this.background);

  final Color foreground;
  final Color background;
}

/// Bandeau aux trois couleurs (rouge, jaune, vert), en guise de signature.
class FasoStripe extends StatelessWidget {
  const FasoStripe({super.key, this.height = 4});

  final double height;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: SizedBox(
        height: height,
        child: const Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: ColoredBox(color: AppColors.red)),
            Expanded(child: ColoredBox(color: AppColors.yellow)),
            Expanded(child: ColoredBox(color: AppColors.green)),
          ],
        ),
      ),
    );
  }
}
