import 'package:material_ui/material_ui.dart';

import '../../../core/format/fcfa_text.dart';
import '../../../core/theme/app_colors.dart';
import '../market_agent_labels.dart';

/// Demande un montant en FCFA.
Future<num?> askMarketAmount(BuildContext context, String title, {String? help, num? initial}) async {
  final controller = TextEditingController(text: initial == null ? '' : '${initial.round()}');
  final result = await showDialog<num>(
    context: context,
    builder: (d) => AlertDialog(
      title: Text(title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (help != null) Text(help, style: const TextStyle(fontSize: 13)),
          TextField(
            controller: controller,
            autofocus: true,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Montant en FCFA'),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d), child: const Text('Annuler')),
        FilledButton(
          onPressed: () => Navigator.pop(d, num.tryParse(controller.text.replaceAll(RegExp(r'\s'), ''))),
          child: const Text('Valider'),
        ),
      ],
    ),
  );
  controller.dispose();
  return result;
}

/// Ce que l'agent répond quand il refuse.
class MarketRefusal {
  const MarketRefusal(this.reason, this.note, this.proposedAmount);

  final String reason;
  final String? note;
  final num? proposedAmount;
}

/// Refus avec les réponses proposées et, si besoin, un montant proposé.
class MarketRefuseDialog extends StatefulWidget {
  const MarketRefuseDialog({super.key, required this.budget, this.giveUp = false});

  final num budget;
  final bool giveUp;

  @override
  State<MarketRefuseDialog> createState() => _MarketRefuseDialogState();
}

class _MarketRefuseDialogState extends State<MarketRefuseDialog> {
  String? _reason;
  final _note = TextEditingController();
  final _amount = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final amount = num.tryParse(_amount.text.replaceAll(RegExp(r'\s'), ''));
    final amountOk = _amount.text.trim().isEmpty || (amount != null && amount > widget.budget);
    final ready = _reason != null && amountOk && (_reason != 'OTHER' || _note.text.trim().length >= 3);
    return AlertDialog(
      title: Text(widget.giveUp ? 'Abandonner la liste' : 'Refuser la liste'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final e in marketRefuseReasons.entries)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  _reason == e.key ? Icons.radio_button_checked : Icons.radio_button_off,
                  color: _reason == e.key ? AppColors.red : null,
                ),
                title: Text(e.value),
                onTap: () => setState(() => _reason = e.key),
              ),
            if (marketReasonAllowsAmount(_reason))
              TextField(
                controller: _amount,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'Montant qu’il faudrait (facultatif)',
                  helperText: 'Plus que ${fcfaText(widget.budget)}',
                  errorText: amountOk ? null : 'Plus que ${fcfaText(widget.budget)}',
                ),
                onChanged: (_) => setState(() {}),
              ),
            TextField(
              controller: _note,
              maxLength: 200,
              decoration: InputDecoration(
                labelText: _reason == 'OTHER' ? 'Expliquez la raison' : 'Un mot pour le client (facultatif)',
              ),
              onChanged: (_) => setState(() {}),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
        FilledButton(
          onPressed: ready
              ? () => Navigator.pop(
                  context,
                  MarketRefusal(
                    _reason!,
                    _note.text.trim().isEmpty ? null : _note.text.trim(),
                    marketReasonAllowsAmount(_reason) ? amount : null,
                  ),
                )
              : null,
          child: const Text('Envoyer'),
        ),
      ],
    );
  }
}

/// Choix des jours de marché.
class MarketDaysPicker extends StatelessWidget {
  const MarketDaysPicker({super.key, required this.selected, required this.onChanged});

  final Set<int> selected;
  final ValueChanged<Set<int>> onChanged;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        for (final e in marketDayLabels.entries)
          FilterChip(
            label: Text(e.value.substring(0, 3)),
            selected: selected.contains(e.key),
            onSelected: (on) {
              final next = {...selected};
              on ? next.add(e.key) : next.remove(e.key);
              onChanged(next);
            },
          ),
      ],
    );
  }
}

/// Ce que l'agent remplit pour s'inscrire.
class MarketAgentSignup {
  const MarketAgentSignup(this.displayName, this.market, this.phone, this.days);

  final String displayName;
  final String market;
  final String phone;
  final List<int> days;
}

/// Inscription ou mise à jour de l'agent d'achat : nom, marché, téléphone, jours.
class MarketAgentSignupDialog extends StatefulWidget {
  const MarketAgentSignupDialog({super.key, this.initial});

  final Map<String, dynamic>? initial;

  @override
  State<MarketAgentSignupDialog> createState() => _MarketAgentSignupDialogState();
}

class _MarketAgentSignupDialogState extends State<MarketAgentSignupDialog> {
  late final _name = TextEditingController(text: widget.initial?['display_name']?.toString() ?? '');
  late final _market = TextEditingController(text: widget.initial?['market']?.toString() ?? '');
  late final _phone = TextEditingController(text: widget.initial?['phone']?.toString() ?? '');
  late Set<int> _days = {
    for (final d in (widget.initial?['days'] is List ? widget.initial!['days'] as List : const []))
      if (int.tryParse('$d') != null) int.parse('$d'),
  };

  bool get _editing => widget.initial != null;

  @override
  void dispose() {
    _name.dispose();
    _market.dispose();
    _phone.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ready =
        _name.text.trim().length >= 2 &&
        _market.text.trim().length >= 2 &&
        _phone.text.trim().length >= 8 &&
        _days.isNotEmpty;
    return AlertDialog(
      title: Text(_editing ? 'Mon marché et mes jours' : 'Devenir agent d’achat au marché'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!_editing)
              TextField(
                controller: _name,
                decoration: const InputDecoration(labelText: 'Votre nom'),
                onChanged: (_) => setState(() {}),
              ),
            TextField(
              controller: _market,
              decoration: const InputDecoration(labelText: 'Votre marché (ex. Rood Woko, Ouagadougou)'),
              onChanged: (_) => setState(() {}),
            ),
            TextField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: 'Téléphone'),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            const Text('Les jours où vous êtes au marché'),
            const SizedBox(height: 6),
            MarketDaysPicker(selected: _days, onChanged: (d) => setState(() => _days = d)),
            if (!_editing) ...[
              const SizedBox(height: 8),
              const Text(
                'Ensuite : la pièce d’identité. L’équipe vérifie avant d’ouvrir votre espace.',
                style: TextStyle(fontSize: 12),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
        FilledButton(
          onPressed: ready
              ? () => Navigator.pop(
                  context,
                  MarketAgentSignup(
                    _name.text.trim(),
                    _market.text.trim(),
                    _phone.text.trim(),
                    (_days.toList()..sort()),
                  ),
                )
              : null,
          child: Text(_editing ? 'Enregistrer' : 'Envoyer'),
        ),
      ],
    );
  }
}

/// Note de 1 à 5 avec un commentaire.
class MarketRatingDialog extends StatefulWidget {
  const MarketRatingDialog({super.key});

  @override
  State<MarketRatingDialog> createState() => _MarketRatingDialogState();
}

class _MarketRatingDialogState extends State<MarketRatingDialog> {
  int _rating = 0;
  final _comment = TextEditingController();

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Notez votre agent'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 1; i <= 5; i++)
                IconButton(
                  onPressed: () => setState(() => _rating = i),
                  icon: Icon(i <= _rating ? Icons.star : Icons.star_border, color: AppColors.star),
                ),
            ],
          ),
          TextField(
            controller: _comment,
            maxLength: 300,
            decoration: const InputDecoration(labelText: 'Commentaire (facultatif)'),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
        FilledButton(
          onPressed: _rating == 0 ? null : () => Navigator.pop(context, (_rating, _comment.text.trim())),
          child: const Text('Envoyer'),
        ),
      ],
    );
  }
}

/// Liste des produits d'une liste.
class MarketItemsList extends StatelessWidget {
  const MarketItemsList({super.key, required this.items});

  final Object? items;

  @override
  Widget build(BuildContext context) {
    final list = items is List ? items as List : const [];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [for (final i in list) Text('• ${marketItemLine(i)}')],
    );
  }
}
