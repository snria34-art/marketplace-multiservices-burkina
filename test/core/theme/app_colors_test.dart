import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:marketplace_multiservices_burkina/core/theme/app_colors.dart';
import 'package:marketplace_multiservices_burkina/core/theme/app_theme.dart';
import 'package:marketplace_multiservices_burkina/features/checkout/presentation/order_details_page.dart';

/// Contraste WCAG entre deux couleurs (1 à 21).
double contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

void main() {
  group('Couleurs rouge, jaune, vert', () {
    test('le thème repose sur le rouge, le vert et le jaune', () {
      final scheme = AppTheme.light().colorScheme;
      expect(scheme.primary, AppColors.red);
      expect(scheme.secondary, AppColors.green);
      expect(scheme.tertiary, AppColors.yellow);
    });

    test('les textes restent lisibles (au moins 4,5:1)', () {
      final pairs = <String, (Color, Color)>{
        'blanc sur rouge': (Colors.white, AppColors.red),
        'blanc sur rouge foncé': (Colors.white, AppColors.redDark),
        'blanc sur vert': (Colors.white, AppColors.green),
        'blanc sur vert foncé': (Colors.white, AppColors.greenDark),
        'foncé sur jaune': (AppColors.onYellow, AppColors.yellow),
        'foncé sur jaune pâle': (AppColors.onYellow, AppColors.yellowSoft),
        'jaune foncé sur blanc': (AppColors.yellowText, Colors.white),
        'jaune foncé sur jaune pâle': (AppColors.yellowText, AppColors.yellowSoft),
        'rouge sur blanc': (AppColors.red, Colors.white),
        'rouge sur rouge pâle': (AppColors.red, AppColors.redSoft),
        'vert sur blanc': (AppColors.green, Colors.white),
        'vert foncé sur vert pâle': (AppColors.greenDark, AppColors.greenSoft),
        'texte secondaire sur blanc': (AppColors.textMuted, Colors.white),
        'texte secondaire sur fond de page': (AppColors.textMuted, AppColors.background),
        'erreur sur fond d’erreur': (AppColors.danger, AppColors.dangerSoft),
      };
      for (final entry in pairs.entries) {
        final (fg, bg) = entry.value;
        expect(contrast(fg, bg), greaterThanOrEqualTo(4.5), reason: entry.key);
      }
    });

    test('chaque état a un texte lisible sur son fond', () {
      for (final tone in StatusTone.values) {
        expect(contrast(tone.foreground, tone.background),
            greaterThanOrEqualTo(4.5),
            reason: tone.name);
      }
    });

    test('bandeau de commande : feu tricolore lisible', () {
      expect(orderBannerLook('DELIVERED').background, AppColors.green);
      expect(orderBannerLook('PENDING').background, AppColors.yellow);
      expect(orderBannerLook('CANCELLED').background, AppColors.red);
      for (final status in [
        'DELIVERED', 'COMPLETED', 'IN_TRANSIT', 'PARTIALLY_FULFILLED',
        'CANCELLED', 'REFUNDED', 'DISPUTED', 'PENDING', 'CREATED',
      ]) {
        final look = orderBannerLook(status);
        expect(contrast(look.foreground, look.background),
            greaterThanOrEqualTo(4.5),
            reason: status);
      }
    });

    testWidgets('le liseré montre rouge, jaune et vert dans cet ordre', (tester) async {
      await tester.pumpWidget(const Directionality(
        textDirection: TextDirection.ltr,
        child: FasoStripe(),
      ));
      final colors = tester
          .widgetList<ColoredBox>(find.byType(ColoredBox))
          .map((box) => box.color)
          .toList();
      expect(colors, [AppColors.red, AppColors.yellow, AppColors.green]);
    });
  });
}
