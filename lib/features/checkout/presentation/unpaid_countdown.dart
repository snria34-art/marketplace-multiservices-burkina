import 'dart:async';

import 'package:material_ui/material_ui.dart';
import '../../../core/theme/app_colors.dart';

/// Délai pour payer une commande avant son annulation automatique.
const unpaidOrderDelay = Duration(hours: 24);

/// Temps restant avant l'annulation automatique (jamais négatif).
Duration unpaidTimeLeft(DateTime createdAt, DateTime now) {
  final left = createdAt.add(unpaidOrderDelay).difference(now);
  return left.isNegative ? Duration.zero : left;
}

/// « 23 h 12 min 05 s » : texte du compte à rebours.
String unpaidCountdownText(Duration left) {
  if (left <= Duration.zero) return 'Annulation en cours…';
  String two(int n) => n.toString().padLeft(2, '0');
  final h = left.inHours;
  final m = left.inMinutes.remainder(60);
  final s = left.inSeconds.remainder(60);
  return 'Annulée automatiquement dans ${two(h)} h ${two(m)} min ${two(s)} s';
}

/// Compte à rebours affiché sur une commande en attente de paiement.
class UnpaidCountdown extends StatefulWidget {
  const UnpaidCountdown({super.key, required this.createdAt, this.onExpired});

  final DateTime createdAt;
  final VoidCallback? onExpired;

  @override
  State<UnpaidCountdown> createState() => _UnpaidCountdownState();
}

class _UnpaidCountdownState extends State<UnpaidCountdown> {
  Timer? _timer;
  bool _expiredSent = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final left = unpaidTimeLeft(widget.createdAt, DateTime.now());
      if (left == Duration.zero && !_expiredSent) {
        _expiredSent = true;
        widget.onExpired?.call();
      }
      setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final left = unpaidTimeLeft(widget.createdAt, DateTime.now());
    return Card(
      child: ListTile(
        leading: const Icon(Icons.timer_outlined),
        title: Text(unpaidCountdownText(left)),
        subtitle: const Text(
          'Payez avant la fin du délai, sinon la commande est annulée et les articles remis en vente.',
        ),
      ),
    );
  }
}

/// Version courte pour la liste des commandes : « ⏱ 23 h 05 min restantes ».
String unpaidShortText(Duration left) {
  if (left <= Duration.zero) return 'Annulation en cours…';
  final h = left.inHours;
  final m = left.inMinutes.remainder(60);
  return '⏱ ${h.toString().padLeft(2, '0')} h ${m.toString().padLeft(2, '0')} min pour payer';
}

class UnpaidCountdownChip extends StatefulWidget {
  const UnpaidCountdownChip({super.key, required this.createdAt});

  final DateTime createdAt;

  @override
  State<UnpaidCountdownChip> createState() => _UnpaidCountdownChipState();
}

class _UnpaidCountdownChipState extends State<UnpaidCountdownChip> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final left = unpaidTimeLeft(widget.createdAt, DateTime.now());
    return Text(
      unpaidShortText(left),
      style: const TextStyle(
        color: AppColors.red,
        fontWeight: FontWeight.w700,
        fontSize: 12,
      ),
    );
  }
}
