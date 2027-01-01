import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import '../theme/app_colors.dart';

/// Onglets de la barre principale :
/// Accueil · Suivis · BONS · Vendeurs · Messages · Moi.
enum MainTab { home, follows, deals, vendors, messages, account }

/// Barre de navigation basse partagée par l'accueil et la page « Moi ».
class MainBottomBar extends StatelessWidget {
  const MainBottomBar({super.key, required this.current});

  final MainTab current;

  static const red = AppColors.red;
  static const _grey = Color(0xFF555555);

  void _go(BuildContext context, MainTab tab) {
    if (tab == current) return;
    switch (tab) {
      case MainTab.home:
        context.go('/');
      // Les onglets remplacent l'écran au lieu de s'empiler.
      case MainTab.follows:
        context.go('/follows');
      case MainTab.deals:
        context.go('/promotions');
      case MainTab.vendors:
        context.go('/vendeurs');
      // Messages n'a pas la barre d'onglets : on l'ouvre par-dessus (flèche retour).
      case MainTab.messages:
        context.push('/messages');
      case MainTab.account:
        context.go('/moi');
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget item(MainTab tab, IconData icon, IconData activeIcon, String label) {
      final active = tab == current;
      final color = active ? red : _grey;
      return Expanded(
        child: InkWell(
          onTap: () => _go(context, tab),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(active ? activeIcon : icon, color: color, size: 28),
              const SizedBox(height: 2),
              Text(
                label,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.fade,
                style: TextStyle(fontSize: 12, color: color),
              ),
            ],
          ),
        ),
      );
    }

    return Material(
      color: Colors.white,
      elevation: 8,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Liseré rouge, jaune, vert au-dessus des onglets.
          const FasoStripe(height: 3),
          SafeArea(
        top: false,
        child: SizedBox(
          height: 62,
          child: Row(
            children: [
              item(MainTab.home, Icons.home_outlined, Icons.home_rounded,
                  'Accueil'),
              item(MainTab.follows, Icons.add_box_outlined, Icons.add_box,
                  'Suivis'),
              Expanded(
                child: InkWell(
                  onTap: () => _go(context, MainTab.deals),
                  // Six onglets : sur un petit écran, « BONS » rétrécit au
                  // lieu de déborder.
                  child: const FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        'BONS',
                        style: TextStyle(
                          color: red,
                          fontSize: 26,
                          height: 1,
                          fontWeight: FontWeight.w900,
                          fontStyle: FontStyle.italic,
                          letterSpacing: -0.5,
                        ),
                      ),
                      SizedBox(height: 3),
                      Text(
                        'Réductions',
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(fontSize: 12, color: _grey),
                      ),
                    ],
                  ),
                  ),
                ),
              ),
              item(MainTab.vendors, Icons.storefront_outlined,
                  Icons.storefront, 'Vendeurs'),
              item(MainTab.messages, Icons.chat_bubble_outline,
                  Icons.chat_bubble, 'Messages'),
              item(MainTab.account, Icons.person_outline, Icons.person,
                  'Moi'),
            ],
          ),
        ),
      ),
        ],
      ),
    );
  }
}
