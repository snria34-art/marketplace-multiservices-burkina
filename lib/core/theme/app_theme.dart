import 'package:material_ui/material_ui.dart';

import 'app_colors.dart';

/// Thème de l'App (client, vendeur, livreur, administration) :
/// rouge pour agir, jaune pour mettre en avant, vert pour rassurer.
abstract final class AppTheme {
  static final ColorScheme colorScheme = ColorScheme.fromSeed(
    seedColor: AppColors.red,
    dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
    primary: AppColors.red,
    onPrimary: Colors.white,
    primaryContainer: AppColors.redSoft,
    onPrimaryContainer: AppColors.redDark,
    secondary: AppColors.green,
    onSecondary: Colors.white,
    secondaryContainer: AppColors.greenSoft,
    onSecondaryContainer: AppColors.greenDark,
    tertiary: AppColors.yellow,
    onTertiary: AppColors.onYellow,
    tertiaryContainer: AppColors.yellowSoft,
    onTertiaryContainer: AppColors.onYellow,
    error: AppColors.danger,
    onError: Colors.white,
    errorContainer: AppColors.dangerSoft,
    onErrorContainer: AppColors.danger,
    surface: AppColors.surface,
    onSurface: AppColors.ink,
    onSurfaceVariant: AppColors.textMuted,
    surfaceContainerLowest: Colors.white,
    surfaceContainerLow: const Color(0xFFFAFAFA),
    surfaceContainer: const Color(0xFFF4F4F4),
    surfaceContainerHigh: const Color(0xFFEFEFEF),
    surfaceContainerHighest: const Color(0xFFE9E9E9),
    outline: const Color(0xFF8A8A8A),
    outlineVariant: AppColors.border,
    surfaceTint: Colors.transparent,
  );

  static ThemeData light() {
    final scheme = colorScheme;
    final roundedSmall = RoundedRectangleBorder(borderRadius: BorderRadius.circular(10));

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: AppColors.background,
      appBarTheme: const AppBarThemeData(
        backgroundColor: Colors.white,
        foregroundColor: AppColors.ink,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 1,
        // Liseré jaune sous chaque barre de titre (client, vendeur, admin).
        shape: Border(bottom: BorderSide(color: AppColors.yellow, width: 3)),
      ),
      cardTheme: const CardThemeData(
        margin: EdgeInsets.zero,
        color: Colors.white,
        surfaceTintColor: Colors.transparent,
      ),
      inputDecorationTheme: const InputDecorationThemeData(
        border: OutlineInputBorder(),
        focusedBorder: OutlineInputBorder(
          borderSide: BorderSide(color: AppColors.green, width: 2),
        ),
        floatingLabelStyle: TextStyle(color: AppColors.greenDark),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.red,
          foregroundColor: Colors.white,
          shape: roundedSmall,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.red,
          foregroundColor: Colors.white,
          shape: roundedSmall,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.greenDark,
          side: const BorderSide(color: AppColors.green),
          shape: roundedSmall,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: AppColors.greenDark),
      ),
      floatingActionButtonTheme: const FloatingActionButtonThemeData(
        backgroundColor: AppColors.yellow,
        foregroundColor: AppColors.onYellow,
      ),
      chipTheme: const ChipThemeData(
        selectedColor: AppColors.yellowSoft,
        checkmarkColor: AppColors.onYellow,
        side: BorderSide(color: AppColors.border),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: Colors.white,
        indicatorColor: AppColors.yellow,
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            color: states.contains(WidgetState.selected)
                ? AppColors.onYellow
                : AppColors.textMuted,
          ),
        ),
      ),
      tabBarTheme: const TabBarThemeData(
        labelColor: AppColors.red,
        unselectedLabelColor: AppColors.textMuted,
        indicatorColor: AppColors.red,
        dividerColor: AppColors.border,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? Colors.white : null,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? AppColors.green : null,
        ),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? AppColors.green : null,
        ),
        checkColor: const WidgetStatePropertyAll(Colors.white),
      ),
      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? AppColors.red : null,
        ),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: AppColors.red,
        linearTrackColor: AppColors.yellowSoft,
      ),
      badgeTheme: const BadgeThemeData(
        backgroundColor: AppColors.red,
        textColor: Colors.white,
      ),
      // Messages flottants : ils s'affichent au-dessus des barres du bas
      // (Acheter, Ajouter au panier, Payer) au lieu de les recouvrir.
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: AppColors.ink,
        actionTextColor: AppColors.yellow,
        behavior: SnackBarBehavior.floating,
      ),
      // Icônes des listes (menus vendeur, admin, compte) en vert.
      listTileTheme: const ListTileThemeData(iconColor: AppColors.greenDark),
      dividerTheme: const DividerThemeData(color: AppColors.border),
      textSelectionTheme: const TextSelectionThemeData(
        cursorColor: AppColors.green,
        selectionHandleColor: AppColors.green,
      ),
    );
  }
}
