import 'package:material_ui/material_ui.dart';

import '../format/error_text.dart';
import '../format/fcfa_text.dart';
import '../format/input_parse.dart';
import '../format/status_text.dart';

/// Nouvelles valeurs d'un coupon. Le code et le type ne changent pas.
class CouponEditValues {
  const CouponEditValues({
    required this.value,
    required this.minOrderAmount,
    required this.maxUses,
    required this.startsAt,
    required this.endsAt,
  });

  final num value;
  final num minOrderAmount;
  final int? maxUses;
  final DateTime startsAt;
  final DateTime endsAt;

  Map<String, dynamic> toParams(Object? couponId) => {
        'p_coupon_id': couponId,
        'p_discount_value': value,
        'p_min_order_amount': minOrderAmount,
        'p_max_uses': maxUses,
        'p_starts_at': startsAt.toUtc().toIso8601String(),
        'p_ends_at': endsAt.toUtc().toIso8601String(),
      };
}

/// Message clair pour un refus de modification de coupon.
String couponEditErrorText(Object error) {
  final t = error.toString();
  const known = {
    'max_uses_below_used':
        'Le nombre maximal d’utilisations ne peut pas être inférieur aux utilisations déjà faites.',
    'coupon_dates_invalid': 'La date de fin doit être après la date de début.',
    'coupon_not_owned': 'Ce coupon n’appartient pas à votre boutique.',
    'coupon_not_found': 'Coupon introuvable. Actualisez la page.',
    'discount_above_minimum': 'La remise doit être inférieure au minimum d’achat.',
    'personal_code_required': 'Code personnel requis.',
    'admin_required': 'Réservé aux administrateurs.',
  };
  for (final e in known.entries) {
    if (t.contains(e.key)) return e.value;
  }
  return friendlyError(error);
}

/// Ouvre la modification d'un coupon. [onSave] enregistre et lève une erreur
/// en cas de refus : la fenêtre reste alors ouverte avec les valeurs tapées.
/// Renvoie `true` quand le coupon a été enregistré.
Future<bool?> showCouponEditDialog(
  BuildContext context, {
  required Map<String, dynamic> coupon,
  required Future<void> Function(CouponEditValues values) onSave,
  num maxPercent = 100,
  bool fixedBelowMinimum = false,
}) {
  return showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _CouponEditDialog(
      coupon: coupon,
      onSave: onSave,
      maxPercent: maxPercent,
      fixedBelowMinimum: fixedBelowMinimum,
    ),
  );
}

String _dateText(DateTime d) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)}/${d.year}';
}

String _plainNumber(Object? value) {
  final v = num.tryParse('${value ?? ''}');
  if (v == null) return '';
  if (v == v.roundToDouble()) return v.round().toString();
  return v.toString().replaceAll('.', ',');
}

class _CouponEditDialog extends StatefulWidget {
  const _CouponEditDialog({
    required this.coupon,
    required this.onSave,
    required this.maxPercent,
    required this.fixedBelowMinimum,
  });

  final Map<String, dynamic> coupon;
  final Future<void> Function(CouponEditValues values) onSave;
  final num maxPercent;
  final bool fixedBelowMinimum;

  @override
  State<_CouponEditDialog> createState() => _CouponEditDialogState();
}

class _CouponEditDialogState extends State<_CouponEditDialog> {
  late final TextEditingController _value;
  late final TextEditingController _min;
  late final TextEditingController _max;
  late DateTime _startsAt;
  late DateTime _endsAt;
  bool _busy = false;
  String? _error;

  bool get _percent => widget.coupon['discount_type']?.toString() == 'PERCENT';
  int get _used => int.tryParse('${widget.coupon['used_count'] ?? 0}') ?? 0;

  @override
  void initState() {
    super.initState();
    final c = widget.coupon;
    _value = TextEditingController(text: _plainNumber(c['discount_value']));
    _min = TextEditingController(text: _plainNumber(c['min_order_amount'] ?? 0));
    _max = TextEditingController(text: c['max_uses'] == null ? '' : '${c['max_uses']}');
    final now = DateTime.now();
    _startsAt = DateTime.tryParse('${c['starts_at'] ?? ''}')?.toLocal() ?? now;
    _endsAt = DateTime.tryParse('${c['ends_at'] ?? ''}')?.toLocal() ??
        now.add(const Duration(days: 30));
  }

  @override
  void dispose() {
    _value.dispose();
    _min.dispose();
    _max.dispose();
    super.dispose();
  }

  Future<void> _pickStart() async {
    final first = DateTime(2020);
    final last = DateTime.now().add(const Duration(days: 3650));
    final initial = _startsAt.isBefore(first) ? first : (_startsAt.isAfter(last) ? last : _startsAt);
    final picked = await showDatePicker(
      context: context,
      firstDate: first,
      lastDate: last,
      initialDate: initial,
      helpText: 'Date de début',
    );
    if (picked == null || !mounted) return;
    setState(() => _startsAt = DateTime(picked.year, picked.month, picked.day));
  }

  Future<void> _pickEnd() async {
    final now = DateTime.now();
    final first = DateTime(now.year, now.month, now.day);
    final last = now.add(const Duration(days: 3650));
    final initial = _endsAt.isBefore(first) ? first : (_endsAt.isAfter(last) ? last : _endsAt);
    final picked = await showDatePicker(
      context: context,
      firstDate: first,
      lastDate: last,
      initialDate: initial,
      helpText: 'Date de fin',
    );
    if (picked == null || !mounted) return;
    setState(() => _endsAt = DateTime(picked.year, picked.month, picked.day, 23, 59, 59));
  }

  Future<void> _save() async {
    if (_busy) return;
    final value = _percent
        ? num.tryParse(_value.text.trim().replaceAll(',', '.'))
        : parseFcfa(_value.text);
    final min = parseOptionalFcfa(_min.text, empty: 0);
    final maxText = _max.text.trim();
    final max = maxText.isEmpty ? null : parseWholeNumber(maxText, min: 1);

    String? problem;
    if (value == null || value <= 0) {
      problem = _percent
          ? 'Réduction invalide. Indiquez un pourcentage, ex. 10.'
          : 'Réduction invalide. Indiquez un montant en FCFA, ex. 1 000.';
    } else if (_percent && value > widget.maxPercent) {
      problem = 'Le pourcentage ne peut pas dépasser ${percentText(widget.maxPercent)}.';
    } else if (min == null || min < 0) {
      problem = 'Commande minimale invalide. Indiquez un montant en FCFA, ex. 5 000.';
    } else if (widget.fixedBelowMinimum && !_percent && min > 0 && value >= min) {
      problem = 'La remise doit être inférieure au minimum d’achat.';
    } else if (maxText.isNotEmpty && max == null) {
      problem = 'Nombre maximal d’utilisations invalide.';
    } else if (max != null && max < _used) {
      problem = 'Déjà ${countText(_used, 'utilisation(s)')} : le maximum ne peut pas être inférieur.';
    } else if (!_endsAt.isAfter(_startsAt)) {
      problem = 'La date de fin doit être après la date de début.';
    }
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSave(CouponEditValues(
        value: value!,
        minOrderAmount: min!,
        maxUses: max,
        startsAt: _startsAt,
        endsAt: _endsAt,
      ));
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = couponEditErrorText(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final code = widget.coupon['code']?.toString() ?? 'COUPON';
    return AlertDialog(
      title: Text('Modifier $code'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${_percent ? 'Pourcentage' : 'Montant fixe'} • le code et le type ne changent pas.',
              style: const TextStyle(fontSize: 12, color: Colors.black54),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _value,
              enabled: !_busy,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: _percent ? 'Réduction (%)' : 'Réduction (FCFA)',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _min,
              enabled: !_busy,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Commande minimale (FCFA, 0 = sans minimum)',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _max,
              enabled: !_busy,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'Utilisations maximum (vide = illimité)',
                helperText: 'Déjà utilisé $_used fois',
              ),
            ),
            const SizedBox(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.event_outlined),
              title: const Text('Début'),
              subtitle: Text(_dateText(_startsAt)),
              onTap: _busy ? null : _pickStart,
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.event_busy_outlined),
              title: const Text('Fin'),
              subtitle: Text(_dateText(_endsAt)),
              onTap: _busy ? null : _pickEnd,
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context, false),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Enregistrer'),
        ),
      ],
    );
  }
}
