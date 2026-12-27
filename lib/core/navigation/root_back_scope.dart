import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Vrai quand le bouton retour du téléphone doit ramener à l'accueil au lieu
/// de fermer l'App : la page ne peut rien fermer (pas de page en dessous,
/// pas de tiroir ouvert) et ce n'est pas l'accueil.
bool shouldReturnHome({required String location, required bool routeCanPop}) {
  return !routeCanPop && location != '/' && location.isNotEmpty;
}

/// Bouton retour du téléphone sur une page ouverte sans pile (onglets,
/// liens, notifications) : retour à l'accueil. À l'accueil, l'App se ferme.
///
/// Les pages empilées, les fenêtres et les pages qui ont leur propre
/// [PopScope] gardent leur comportement.
class RootBackScope extends StatelessWidget {
  const RootBackScope({super.key, required this.location, required this.child});

  final String location;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final routeCanPop = ModalRoute.of(context)?.canPop ?? true;
    final goHome = shouldReturnHome(location: location, routeCanPop: routeCanPop);
    return PopScope(
      canPop: !goHome,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || !goHome) return;
        GoRouter.of(context).go('/');
      },
      child: child,
    );
  }
}

/// Ajoute [RootBackScope] à chaque page simple (chemin + builder).
List<RouteBase> withRootBackHandling(List<RouteBase> routes) {
  return [
    for (final route in routes)
      if (route is GoRoute &&
          route.builder != null &&
          route.pageBuilder == null &&
          route.redirect == null &&
          route.onExit == null &&
          route.parentNavigatorKey == null &&
          route.name == null &&
          route.routes.isEmpty)
        GoRoute(
          path: route.path,
          caseSensitive: route.caseSensitive,
          builder: (context, state) => RootBackScope(
            location: state.uri.path,
            child: route.builder!(context, state),
          ),
        )
      else
        route,
  ];
}
