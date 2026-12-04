import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/repository_providers.dart';

const _red = Color(0xFFE5322D);

/// Commande d'un plat : nombre de plats (1 à 4) puis les ingrédients choisis
/// par le restaurant (« Viande : Sans / Avec / Beaucoup », « Piment : Pas de
/// / Un peu / Beaucoup »…). Le prix final est recalculé par le serveur.
/// Renvoie true si le plat a été ajouté au panier.
Future<bool> showDishOrderSheet(
  BuildContext context,
  WidgetRef ref, {
  required String productName,
  required num basePrice,
  required Map<String, dynamic> dish,
}) async {
  final added = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _DishOrderSheet(
      productName: productName,
      basePrice: basePrice,
      dish: dish,
    ),
  );
  return added == true;
}

class _DishOrderSheet extends ConsumerStatefulWidget {
  const _DishOrderSheet({
    required this.productName,
    required this.basePrice,
    required this.dish,
  });

  final String productName;
  final num basePrice;
  final Map<String, dynamic> dish;

  @override
  ConsumerState<_DishOrderSheet> createState() => _DishOrderSheetState();
}

class _DishOrderSheetState extends ConsumerState<_DishOrderSheet> {
  int _quantity = 1;
  bool _busy = false;
  late final List<Map<String, dynamic>> _groups;

  /// Choix par groupe d'ingrédients : identifiants des options cochées.
  final Map<String, Set<String>> _selected = {};

  @override
  void initState() {
    super.initState();
    final raw = widget.dish['groups'];
    _groups = raw is List
        ? raw.whereType<Map>().map((g) => Map<String, dynamic>.from(g)).toList()
        : const [];
    // Choix unique : la première option est cochée d'office (« Sans »,
    // « Normal »…), le client change s'il le souhaite.
    for (final group in _groups) {
      final options = _options(group);
      final id = group['id'].toString();
      _selected[id] = group['selection_type'] == 'SINGLE' && options.isNotEmpty
          ? {options.first['id'].toString()}
          : <String>{};
    }
  }

  List<Map<String, dynamic>> _options(Map<String, dynamic> group) {
    final raw = group['options'];
    return raw is List
        ? raw.whereType<Map>().map((o) => Map<String, dynamic>.from(o)).toList()
        : const [];
  }

  num _delta(Map<String, dynamic> option) =>
      num.tryParse('${option['price_delta']}') ?? 0;

  num get _unitPrice {
    num total = widget.basePrice;
    for (final group in _groups) {
      final chosen = _selected[group['id'].toString()] ?? const {};
      for (final option in _options(group)) {
        if (chosen.contains(option['id'].toString())) total += _delta(option);
      }
    }
    return total;
  }

  String? get _missing {
    for (final group in _groups) {
      final min = int.tryParse('${group['min']}') ?? 0;
      if ((_selected[group['id'].toString()]?.length ?? 0) < min) {
        return group['name']?.toString();
      }
    }
    return null;
  }

  Future<void> _add() async {
    final missing = _missing;
    final messenger = ScaffoldMessenger.of(context);
    if (missing != null) {
      messenger.showSnackBar(
        SnackBar(content: Text('Choisissez une option pour « $missing ».')),
      );
      return;
    }
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    setState(() => _busy = true);
    try {
      await client.rpc('add_restaurant_menu_item_to_cart', params: {
        'p_menu_item_id': widget.dish['menu_item_id'],
        'p_quantity': _quantity,
        'p_selections': {
          for (final entry in _selected.entries)
            if (entry.value.isNotEmpty) entry.key: entry.value.toList(),
        },
      });
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      final text = error.toString();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            text.contains('cart_item_customization_conflict')
                ? 'Ce plat est déjà dans votre panier avec d’autres choix. '
                    'Modifiez-le dans le panier ou videz-le d’abord.'
                : text.contains('restaurant_item_product_unavailable') ||
                        text.contains('menu_item_unavailable')
                    ? 'Ce plat n’est plus disponible pour le moment.'
                    : 'Impossible d’ajouter le plat. Réessayez.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final prep = int.tryParse('${widget.dish['preparation_time_min']}');
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.85,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.productName,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (prep != null)
                    Text(
                      'Préparé en $prep min environ',
                      style: const TextStyle(color: Color(0xFF777777)),
                    ),
                ],
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                children: [
                  const Text(
                    'Nombre de plats',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      for (var n = 1; n <= 4; n++)
                        Padding(
                          padding: const EdgeInsets.only(right: 10),
                          child: ChoiceChip(
                            label: Text(
                              '$n',
                              style: const TextStyle(fontSize: 18),
                            ),
                            selected: _quantity == n,
                            selectedColor: const Color(0xFFFFE3E1),
                            onSelected: (_) => setState(() => _quantity = n),
                          ),
                        ),
                    ],
                  ),
                  for (final group in _groups) ...[
                    const SizedBox(height: 16),
                    Text(
                      group['name']?.toString() ?? '',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final option in _options(group))
                          _optionChip(group, option),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: _red,
                  minimumSize: const Size.fromHeight(52),
                ),
                onPressed: _busy ? null : _add,
                child: _busy
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          color: Colors.white,
                          strokeWidth: 2,
                        ),
                      )
                    : Text(
                        'Ajouter $_quantity plat${_quantity > 1 ? 's' : ''} · '
                        '${_xof(_unitPrice * _quantity)} FCFA',
                        style: const TextStyle(fontSize: 16),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _optionChip(Map<String, dynamic> group, Map<String, dynamic> option) {
    final groupId = group['id'].toString();
    final optionId = option['id'].toString();
    final single = group['selection_type'] == 'SINGLE';
    final chosen = _selected[groupId] ?? <String>{};
    final selected = chosen.contains(optionId);
    final delta = _delta(option);
    final label = delta > 0
        ? '${option['name']} (+${_xof(delta)} F)'
        : option['name']?.toString() ?? '';
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      selectedColor: const Color(0xFFFFE3E1),
      onSelected: (value) {
        setState(() {
          final max = int.tryParse('${group['max']}') ?? 1;
          if (single) {
            final min = int.tryParse('${group['min']}') ?? 0;
            // Choix unique : on peut décocher seulement si le groupe est facultatif.
            _selected[groupId] =
                value ? {optionId} : (min == 0 ? <String>{} : chosen);
          } else if (value) {
            if (chosen.length < max) _selected[groupId] = {...chosen, optionId};
          } else {
            _selected[groupId] = {...chosen}..remove(optionId);
          }
        });
      },
    );
  }
}

String _xof(num value) {
  final digits = value.round().toString();
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(' ');
    buffer.write(digits[i]);
  }
  return buffer.toString();
}
