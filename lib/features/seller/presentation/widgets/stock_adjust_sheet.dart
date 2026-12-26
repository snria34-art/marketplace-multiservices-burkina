import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/providers/repository_providers.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/format/error_text.dart';

/// Mouvement de stock (propriétaire, gérant, préparateur) + historique + seuil
/// d'alerte. Renvoie true si le stock a changé.
Future<bool> showStockAdjustSheet(
  BuildContext context, {
  required String productId,
  required String productName,
  List<Map<String, dynamic>> variants = const [],
  int? threshold,
}) async {
  final changed = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) => _StockSheet(
      productId: productId,
      productName: productName,
      variants: variants,
      threshold: threshold,
    ),
  );
  return changed == true;
}

class _StockSheet extends ConsumerStatefulWidget {
  const _StockSheet({
    required this.productId,
    required this.productName,
    required this.variants,
    this.threshold,
  });

  final String productId;
  final String productName;
  final List<Map<String, dynamic>> variants;
  final int? threshold;

  @override
  ConsumerState<_StockSheet> createState() => _StockSheetState();
}

class _StockSheetState extends ConsumerState<_StockSheet> {
  static const _reasons = {
    'ARRIVAGE': ('Arrivage', 1),
    'RETOUR': ('Retour client', 1),
    'CASSE': ('Casse', -1),
    'PERTE': ('Perte / vol', -1),
    'CORRECTION': ('Correction', 0),
  };
  static const _reasonLabels = {
    'STAFF_ARRIVAGE': 'Arrivage',
    'STAFF_RETOUR': 'Retour',
    'STAFF_CASSE': 'Casse',
    'STAFF_PERTE': 'Perte',
    'STAFF_CORRECTION': 'Correction',
    'SELLER_VARIANT_STOCK_ADJUSTMENT': 'Réglage du stock',
  };

  String _reason = 'ARRIVAGE';
  bool _minus = true; // pour une correction
  String? _variantId;
  final _qty = TextEditingController();
  final _note = TextEditingController();
  late final _threshold = TextEditingController(text: '${widget.threshold ?? 5}');
  late Future<List<Map<String, dynamic>>> _history = _loadHistory();
  bool _busy = false;
  bool _changed = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.variants.isNotEmpty) _variantId = widget.variants.first['id']?.toString();
  }

  @override
  void dispose() {
    _qty.dispose();
    _note.dispose();
    _threshold.dispose();
    super.dispose();
  }

  Future<List<Map<String, dynamic>>> _loadHistory() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    final data = await client.rpc('stock_movements',
        params: {'p_product_id': widget.productId, 'p_limit': 30});
    return [
      for (final m in (data is List ? data : const []))
        if (m is Map) Map<String, dynamic>.from(m),
    ];
  }

  String _message(Object e) {
    final t = e.toString();
    const map = {
      'stock_forbidden': 'Votre rôle ne permet pas de modifier le stock.',
      'agent_day_not_open': 'Ouvrez d’abord votre journée avec votre code.',
      'stock_note_required': 'Expliquez le motif (au moins 3 caractères).',
      'stock_below_reserved': 'Impossible : des commandes ont déjà réservé ce stock.',
      'stock_delta_invalid': 'Quantité invalide pour ce motif.',
      'use_variant_stock_editor': 'Choisissez le conditionnement concerné.',
      'threshold_invalid': 'Seuil invalide.',
    };
    for (final e in map.entries) {
      if (t.contains(e.key)) return e.value;
    }
    return friendlyError(e);
  }

  Future<void> _save() async {
    final n = int.tryParse(_qty.text.trim());
    if (n == null || n <= 0) {
      setState(() => _error = 'Saisissez une quantité.');
      return;
    }
    final sign = _reasons[_reason]!.$2;
    final delta = sign == 0 ? (_minus ? -n : n) : sign * n;
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await client.rpc('adjust_stock', params: {
        'p_product_id': widget.productId,
        'p_variant_id': _variantId,
        'p_delta': delta,
        'p_reason': _reason,
        'p_note': _note.text.trim(),
      });
      if (!mounted) return;
      _changed = true;
      _qty.clear();
      _note.clear();
      setState(() => _history = _loadHistory());
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Stock mis à jour : $result en stock.')),
      );
    } catch (e) {
      if (mounted) setState(() => _error = _message(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveThreshold() async {
    final n = int.tryParse(_threshold.text.trim());
    final client = ref.read(supabaseProvider);
    if (n == null || client == null) return;
    try {
      await client.rpc('set_low_stock_threshold',
          params: {'p_product_id': widget.productId, 'p_threshold': n});
      if (!mounted) return;
      _changed = true;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(n == 0 ? 'Alerte désactivée.' : 'Alerte à $n unités ou moins.'),
      ));
    } catch (e) {
      if (mounted) setState(() => _error = _message(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final sign = _reasons[_reason]!.$2;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.pop(context, _changed);
      },
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, MediaQuery.of(context).viewInsets.bottom + 16),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Stock : ${widget.productName}',
                  style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 12),
              if (widget.variants.isNotEmpty) ...[
                DropdownButtonFormField<String>(
                  initialValue: _variantId,
                  decoration: const InputDecoration(
                      labelText: 'Conditionnement', border: OutlineInputBorder()),
                  items: [
                    for (final v in widget.variants)
                      DropdownMenuItem(
                        value: v['id']?.toString(),
                        child: Text('${v['name']} (${v['available'] ?? v['quantity'] ?? 0} dispo)'),
                      ),
                  ],
                  onChanged: (v) => setState(() => _variantId = v),
                ),
                const SizedBox(height: 10),
              ],
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final r in _reasons.entries)
                    ChoiceChip(
                      label: Text(r.value.$1),
                      selected: _reason == r.key,
                      onSelected: (_) => setState(() => _reason = r.key),
                    ),
                ],
              ),
              if (sign == 0)
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: true, label: Text('Retirer')),
                    ButtonSegment(value: false, label: Text('Ajouter')),
                  ],
                  selected: {_minus},
                  onSelectionChanged: (v) => setState(() => _minus = v.first),
                ),
              const SizedBox(height: 10),
              TextField(
                controller: _qty,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: sign > 0 || (sign == 0 && !_minus)
                      ? 'Quantité à ajouter'
                      : 'Quantité à retirer',
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _note,
                decoration: InputDecoration(
                  labelText: _reason == 'ARRIVAGE' || _reason == 'RETOUR'
                      ? 'Note (facultatif)'
                      : 'Motif (obligatoire)',
                  border: const OutlineInputBorder(),
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(_error!, style: const TextStyle(color: AppColors.danger)),
                ),
              const SizedBox(height: 10),
              FilledButton(
                onPressed: _busy ? null : _save,
                child: Text(_busy ? 'Enregistrement…' : 'Enregistrer le mouvement'),
              ),
              const Divider(height: 28),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _threshold,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Alerte stock bas à (0 = désactivée)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(onPressed: _saveThreshold, child: const Text('OK')),
                ],
              ),
              const SizedBox(height: 16),
              const Text('Historique', style: TextStyle(fontWeight: FontWeight.w700)),
              FutureBuilder<List<Map<String, dynamic>>>(
                future: _history,
                builder: (context, snap) {
                  if (snap.connectionState != ConnectionState.done) {
                    return const Padding(
                      padding: EdgeInsets.all(12),
                      child: Center(child: CircularProgressIndicator()),
                    );
                  }
                  if (snap.hasError) {
                    return Text(_message(snap.error!));
                  }
                  final list = snap.data ?? const [];
                  if (list.isEmpty) {
                    return const Padding(
                      padding: EdgeInsets.all(8),
                      child: Text('Aucun mouvement.'),
                    );
                  }
                  return Column(
                    children: [
                      for (final m in list)
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: Text(
                            '${(m['delta'] as num? ?? 0) > 0 ? '+' : ''}${m['delta']}',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              color: (m['delta'] as num? ?? 0) > 0 ? AppColors.green : AppColors.danger,
                            ),
                          ),
                          title: Text(
                            '${_reasonLabels[m['reason']] ?? m['reason']}'
                            '${m['variant'] == null ? '' : ' · ${m['variant']}'}'
                            '${m['note'] == null ? '' : ' · ${m['note']}'}',
                          ),
                          subtitle: Text(
                            '${m['by']} · ${DateTime.tryParse('${m['created_at']}')?.toLocal().toString().substring(0, 16) ?? ''}',
                          ),
                        ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
