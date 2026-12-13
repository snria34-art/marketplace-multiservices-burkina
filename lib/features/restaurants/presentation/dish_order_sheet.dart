import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/repository_providers.dart';
import 'option_editor.dart' show foodEmoji, selectionBadge;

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
  final _note = TextEditingController();

  bool get _closed => widget.dish['is_open'] == false;
  int? get _portionsLeft => int.tryParse('${widget.dish['portions_left']}');
  int get _maxQuantity {
    final left = _portionsLeft;
    return left == null ? 20 : left.clamp(0, 20);
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }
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
      final firstAvailable = options.where((o) => o['sold_out'] != true).toList();
      final min = int.tryParse('${group['min']}') ?? 0;
      _selected[id] = group['selection_type'] == 'SINGLE' && min > 0 && firstAvailable.isNotEmpty
          ? {firstAvailable.first['id'].toString()}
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
        SnackBar(content: Text('Faites votre choix pour « $missing ».')),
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
      final note = _note.text.trim();
      if (note.isNotEmpty) {
        try {
          final rows = await client
              .from('cart_items')
              .select('id')
              .eq('restaurant_menu_item_id', '${widget.dish['menu_item_id']}')
              .order('created_at', ascending: false)
              .limit(1);
          if (rows.isNotEmpty) {
            await client.rpc('set_cart_item_note',
                params: {'p_cart_item_id': rows.first['id'], 'p_note': note});
          }
        } catch (_) {}
      }
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      final text = error.toString();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            text.contains('restaurant_closed')
                ? 'Le restaurant est fermé pour le moment.'
                : text.contains('daily_limit_reached')
                    ? 'Plus assez de portions aujourd’hui pour ce plat.'
                : text.contains('cart_item_customization_conflict')
                ? 'Ce plat est déjà dans votre panier avec d’autres choix. '
                    'Modifiez-le dans le panier ou videz-le d’abord.'
                : text.contains('invalid_option_selection')
                    ? 'Un de vos choix vient d’être épuisé : choisissez autre chose.'
                : text.contains('selection_limit_violation')
                    ? 'Vérifiez le nombre de choix demandé pour chaque groupe.'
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
                  if (widget.dish['dish_of_day'] == true)
                    const Text('⭐ Plat du jour',
                        style: TextStyle(color: _red, fontWeight: FontWeight.w700)),
                  if (_closed)
                    Container(
                      margin: const EdgeInsets.only(top: 6),
                      padding: const EdgeInsets.all(8),
                      color: const Color(0xFFFFF1F0),
                      child: Text(restaurantHoursLabel(widget.dish)),
                    )
                  else if (_portionsLeft != null)
                    Text(
                      _portionsLeft == 0
                          ? 'Épuisé pour aujourd’hui'
                          : 'Plus que $_portionsLeft portion${_portionsLeft! > 1 ? 's' : ''} aujourd’hui',
                      style: const TextStyle(color: _red, fontWeight: FontWeight.w600),
                    ),
                ],
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Nombre de plats',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                        ),
                      ),
                      Container(
                        decoration: BoxDecoration(
                          border: Border.all(color: const Color(0xFFDDDDDD)),
                          borderRadius: BorderRadius.circular(24),
                        ),
                        child: Row(
                          children: [
                            IconButton(
                              onPressed: _quantity > 1 ? () => setState(() => _quantity--) : null,
                              icon: const Icon(Icons.remove),
                            ),
                            Text('$_quantity', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                            IconButton(
                              onPressed: _quantity < _maxQuantity ? () => setState(() => _quantity++) : null,
                              icon: const Icon(Icons.add),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  for (final group in _groups) ...[
                    const SizedBox(height: 14),
                    _groupHeader(group),
                    const SizedBox(height: 8),
                    GridView.count(
                      crossAxisCount: 3,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      mainAxisSpacing: 8,
                      crossAxisSpacing: 8,
                      childAspectRatio: 0.82,
                      children: [
                        for (final option in _options(group))
                          _optionCard(group, option),
                      ],
                    ),
                  ],
                  const SizedBox(height: 14),
                  TextField(
                    controller: _note,
                    maxLength: 200,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Note pour la cuisine (facultatif)',
                      hintText: 'Ex. sans piment, sauce à part…',
                      border: OutlineInputBorder(),
                    ),
                  ),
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
                onPressed: _busy || _closed || _maxQuantity == 0 ? null : _add,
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

  Widget _groupHeader(Map<String, dynamic> group) {
    final type = '${group['selection_type']}';
    final min = int.tryParse('${group['min']}') ?? 0;
    final max = int.tryParse('${group['max']}') ?? 1;
    final required = min > 0;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: required ? const Color(0xFFFFF1E8) : const Color(0xFFF1EDFF),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Text(foodEmoji('${group['name']}'), style: const TextStyle(fontSize: 20)),
          const SizedBox(width: 8),
          Expanded(
            child: Text.rich(TextSpan(children: [
              TextSpan(
                text: '${group['name']} ',
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
              TextSpan(
                text: required ? '(au choix)' : '(optionnel)',
                style: const TextStyle(color: Colors.black54),
              ),
            ])),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: required ? const Color(0xFFFFB27A) : const Color(0xFF9C8CF0)),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(selectionBadge(type, min, max),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: required ? const Color(0xFFE5610A) : const Color(0xFF5B45D6),
                )),
          ),
        ],
      ),
    );
  }

  Widget _optionCard(Map<String, dynamic> group, Map<String, dynamic> option) {
    final groupId = group['id'].toString();
    final optionId = option['id'].toString();
    final single = group['selection_type'] == 'SINGLE';
    final chosen = _selected[groupId] ?? <String>{};
    final selected = chosen.contains(optionId);
    final soldOut = option['sold_out'] == true;
    final delta = _delta(option);
    final image = option['image_url']?.toString();
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: soldOut
          ? null
          : () {
              setState(() {
                final max = int.tryParse('${group['max']}') ?? 1;
                final min = int.tryParse('${group['min']}') ?? 0;
                if (single) {
                  _selected[groupId] = selected ? (min == 0 ? <String>{} : chosen) : {optionId};
                } else if (!selected) {
                  if (chosen.length < max) {
                    _selected[groupId] = {...chosen, optionId};
                  } else {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Maximum $max choix pour « ${group['name']} ».')),
                    );
                  }
                } else {
                  _selected[groupId] = {...chosen}..remove(optionId);
                }
              });
            },
      child: Opacity(
        opacity: soldOut ? 0.45 : 1,
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? _red : const Color(0xFFE6E6E6),
              width: selected ? 2 : 1,
            ),
          ),
          child: Stack(
            children: [
              Column(
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(11)),
                      child: image != null && image.startsWith('http')
                          ? Image.network(image, fit: BoxFit.cover, width: double.infinity,
                              errorBuilder: (_, _, _) => _emojiBox(option))
                          : _emojiBox(option),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 4, 4, 6),
                    child: Column(
                      children: [
                        Text('${option['name']}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600)),
                        Text(
                          soldOut ? 'Épuisé' : '+${_xof(delta)} FCFA',
                          style: TextStyle(
                            color: soldOut ? Colors.black54 : _red,
                            fontWeight: FontWeight.w700,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              Positioned(
                top: 6,
                right: 6,
                child: Icon(
                  selected ? Icons.check_circle : Icons.radio_button_unchecked,
                  color: selected ? _red : const Color(0xFFBBBBBB),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _emojiBox(Map<String, dynamic> option) => Container(
        color: const Color(0xFFF8F8F8),
        alignment: Alignment.center,
        child: Text(foodEmoji('${option['name']}'), style: const TextStyle(fontSize: 34)),
      );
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


/// « Fermé · ouvre de 11h00 à 22h00 » à partir des horaires fixés par le
/// restaurant.
String restaurantHoursLabel(Map<String, dynamic> dish) {
  final o = dish['opens_at']?.toString();
  final c = dish['closes_at']?.toString();
  if (o == null || c == null || o.isEmpty || c.isEmpty || o == 'null' || c == 'null') {
    return 'Fermé aujourd’hui. Revenez un autre jour.';
  }
  return 'Fermé pour le moment · ouvert de $o à $c';
}
