import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

/// Flèche retour qui marche toujours : revient à l'écran d'avant, ou à
/// l'accueil quand la page a été ouverte seule (lien, notification).
class AppBackButton extends StatelessWidget {
  const AppBackButton({super.key});

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: 'Retour',
      icon: const BackButtonIcon(),
      onPressed: () => context.canPop() ? context.pop() : context.go('/'),
    );
  }
}

/// Page affichée quand il faut être connecté : titre, flèche retour et
/// bouton « Se connecter », pour ne jamais rester bloqué.
class SignInRequiredScaffold extends StatelessWidget {
  const SignInRequiredScaffold({super.key, required this.title, required this.message});

  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(leading: const AppBackButton(), title: Text(title)),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(message, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () => context.push('/auth'),
                icon: const Icon(Icons.login),
                label: const Text('Se connecter'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
