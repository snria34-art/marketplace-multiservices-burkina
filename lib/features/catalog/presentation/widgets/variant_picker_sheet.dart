import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/providers/repository_providers.dart';
import '../../../../core/format/fcfa_text.dart';

const _red = Color(0xFFE5322D);
const _orange = Color(0xFFFF6A00);

String _fcfa(num v) {
  // NaN ou infini : affichage de remplacement, jamais d'arrondi.
  if (!v.isFinite) return '- FCFA';
  final s = v.round().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(' ');
    b.write(s[i]);
  }
  return '$b FCFA';
}

/// Ouvre le choix des conditionnements (variantes), avec quantité par variante,
/// minimum de commande et prix dégressifs. Renvoie true si le panier a été rempli.
Future<bool> showVariantPicker(
  BuildContext context, {
  required String productId,
  required String productName,
  required num basePrice,
  required Map<String, dynamic> options,
  String? fallbackImageUrl,
}) async {
  final added = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (_) => FractionallySizedBox(
      heightFactor: 0.92,
      child: _VariantPicker(
        productId: productId,
        productName: productName,
        basePrice: basePrice,
        options: options,
        fallbackImageUrl: fallbackImageUrl,
      ),
    ),
  );
  return added == true;
}

class _VariantPicker extends ConsumerStatefulWidget {
  const _VariantPicker({
    required this.productId,
    required this.productName,
    required this.basePrice,
    required this.options,
    this.fallbackImageUrl,
  });

  final String productId;
  final String productName;
  final num basePrice;
  final Map<String, dynamic> options;
  final String? fallbackImageUrl;

  @override
  ConsumerState<_VariantPicker> createState() => _VariantPickerState();
}

class _VariantPickerState extends ConsumerState<_VariantPicker> {
  late final List<Map<String, dynamic>> _variants;
  late final List<Map<String, dynamic>> _tiers;
  late final int _minOrder;
  final Map<String, int> _qty = {};
  final Map<String, String?> _imageUrls = {};
  String? _selectedId;
  bool _grid = true;
  bool _busy = false;

  /// Produit sans variante : une seule ligne « produit ».
  static const _single = '_single';

  @override
  void initState() {
    super.initState();
    _variants = (widget.options['variants'] as List? ?? const [])
        .whereType<Map>()
        .map((v) => Map<String, dynamic>.from(v))
        .toList();
    if (_variants.isEmpty) {
      _variants.add({'id': _single, 'name': widget.productName, 'price': widget.basePrice});
    }
    _tiers = (widget.options['tiers'] as List? ?? const [])
        .whereType<Map>()
        .map((t) => Map<String, dynamic>.from(t))
        .toList();
    _minOrder = int.tryParse('${widget.options['min_order_qty']}') ?? 1;
    _selectedId = _variants.first['id'].toString();
    _loadImages();
  }

  Future<void> _loadImages() async {
    final catalog = ref.read(catalogRepositoryProvider);
    for (final v in _variants) {
      final path = v['image_path']?.toString();
      if (catalog == null || path == null || path.isEmpty) continue;
      try {
        final url = await catalog.productImageUrl(path);
        if (!mounted) return;
        setState(() => _imageUrls[v['id'].toString()] = url);
      } catch (_) {}
    }
  }

  int get _totalQty => _qty.values.fold(0, (a, b) => a + b);

  num get _discountPercent {
    num pct = 0;
    for (final t in _tiers) {
      final min = int.tryParse('${t['min_qty']}') ?? 0;
      if (_totalQty >= min) pct = num.tryParse('${t['discount_percent']}') ?? pct;
    }
    return pct;
  }

  num _unit(Map<String, dynamic> v) =>
      num.tryParse('${v['price'] ?? widget.basePrice}') ?? widget.basePrice;

  num get _total {
    num sum = 0;
    for (final v in _variants) {
      final q = _qty[v['id'].toString()] ?? 0;
      if (q == 0) continue;
      final unit = _unit(v) * (1 - _discountPercent / 100);
      if (unit.isFinite) sum += unit.round() * q;
    }
    return sum;
  }

  int? _available(Map<String, dynamic> v) =>
      v['available'] == null ? null : int.tryParse('${v['available']}');

  void _change(Map<String, dynamic> v, int delta) {
    final id = v['id'].toString();
    final current = _qty[id] ?? 0;
    final max = _available(v);
    var next = current + delta;
    if (next < 0) next = 0;
    if (max != null && next > max) {
      next = max;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Stock disponible : $max')),
      );
    }
    setState(() {
      _qty[id] = next;
      _selectedId = id;
    });
  }

  Future<void> _submit() async {
    if (_totalQty < _minOrder) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Minimum de commande : $_minOrder.')),
      );
      return;
    }
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    setState(() => _busy = true);
    try {
      await client.rpc('add_variants_to_cart', params: {
        'p_product_id': widget.productId,
        'p_items': [
          for (final e in _qty.entries)
            if (e.value > 0)
              {'variant_id': e.key == _single ? null : e.key, 'quantity': e.value},
        ],
      });
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      final text = error.toString();
      final message = text.contains('min_order_not_reached')
          ? 'Minimum de commande : $_minOrder pour ce produit.'
          : text.contains('insufficient_stock')
              ? 'Stock insuffisant pour une des variantes.'
              : text.contains('shop_on_vacation')
                  ? 'Cette boutique est en pause : commande impossible pour le moment.'
                  : 'Ajout impossible : $text';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _image(Map<String, dynamic> v, {double size = 64}) {
    final url = _imageUrls[v['id'].toString()] ?? widget.fallbackImageUrl;
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Container(
        width: size,
        height: size,
        color: const Color(0xFFF4F4F4),
        child: url == null
            ? const Icon(Icons.inventory_2_outlined, color: Color(0xFF8C8C8C))
            : Image.network(url, fit: BoxFit.cover,
                cacheWidth: size.isFinite ? (size * 4).round() : 360,
                errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final selected = _variants.firstWhere(
      (v) => v['id'].toString() == _selectedId,
      orElse: () => _variants.first,
    );
    final minUnit = _variants.map(_unit).reduce((a, b) => a < b ? a : b);
    final bestTier = _tiers.isEmpty ? null : _tiers.last;
    final bestPct = bestTier == null
        ? 0
        : (num.tryParse('${bestTier['discount_percent']}') ?? 0);
    final bestMin = int.tryParse('${bestTier?['min_qty']}') ?? 1;
    return Column(
      children: [
        // En-tête : image, prix « à partir de », minimum
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _image(selected, size: 84),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Avec paliers : prix en gros (plus gros palier), puis prix de base,
                    // libellés comme sur la fiche produit (« 1 à 4 pièces », « ≥ 5 pièces »).
                    if (bestPct > 0) ...[
                      Text(
                        _fcfa(minUnit * (1 - bestPct / 100)),
                        style: const TextStyle(color: _red, fontSize: 20, fontWeight: FontWeight.w800),
                      ),
                      Text('≥ $bestMin pièces, en gros',
                          style: const TextStyle(color: Color(0xFF8C8C8C), fontSize: 13)),
                      if (bestMin > 1)
                        Text(
                          '1 à ${bestMin - 1} pièces : ${_fcfa(minUnit)}',
                          style: const TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w700, color: Colors.black87),
                        ),
                    ] else
                      Text(
                        'À partir de ${_fcfa(minUnit)}',
                        style: const TextStyle(
                            fontSize: 20, fontWeight: FontWeight.w700, color: _red),
                      ),
                    Text('$_minOrder minimum',
                        style: const TextStyle(color: Color(0xFF8C8C8C))),
                  ],
                ),
              ),
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        ),
        if (_tiers.isNotEmpty)
          SizedBox(
            height: 34,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                for (final t in _tiers)
                  Container(
                    margin: const EdgeInsets.only(right: 8),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: _totalQty >= (int.tryParse('${t['min_qty']}') ?? 0)
                          ? const Color(0xFFFFE9E8)
                          : const Color(0xFFF4F4F4),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Text('≥ ${t['min_qty']} : −${percentText(t['discount_percent'])} %',
                        style: const TextStyle(fontSize: 12, color: _red)),
                  ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _variants.length > 1 ? 'Conditionnements (${_variants.length})' : 'Quantité',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                ),
              ),
              if (_variants.length > 1)
                TextButton.icon(
                  onPressed: () => setState(() => _grid = !_grid),
                  icon: Icon(_grid ? Icons.view_list : Icons.grid_view, size: 18),
                  label: Text(_grid ? 'Liste' : 'Grille'),
                ),
            ],
          ),
        ),
        Expanded(
          child: _grid && _variants.length > 1 ? _gridView() : _listView(),
        ),
        if (_grid && _variants.length > 1) _selectedRow(selected),
        _bottomBar(),
      ],
    );
  }

  Widget _gridView() {
    return GridView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        childAspectRatio: 0.66,
      ),
      itemCount: _variants.length,
      itemBuilder: (_, i) {
        final v = _variants[i];
        final id = v['id'].toString();
        final q = _qty[id] ?? 0;
        final isSel = id == _selectedId;
        final out = _available(v) == 0;
        return InkWell(
          onTap: () => setState(() => _selectedId = id),
          child: Container(
            decoration: BoxDecoration(
              color: const Color(0xFFF7F7F7),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: isSel ? _orange : Colors.transparent, width: 2),
            ),
            child: Column(
              children: [
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Padding(padding: const EdgeInsets.all(6), child: _image(v, size: double.infinity)),
                      if (q > 0)
                        Positioned(
                          top: 4,
                          right: 4,
                          child: CircleAvatar(
                            radius: 11,
                            backgroundColor: _red,
                            child: Text('$q', style: const TextStyle(color: Colors.white, fontSize: 11)),
                          ),
                        ),
                      if (out)
                        Container(
                          color: Colors.white70,
                          alignment: Alignment.center,
                          child: const Text('Épuisé', style: TextStyle(fontWeight: FontWeight.w700)),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 0, 6, 6),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${v['name']}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 13),
                      ),
                      Text(
                        _fcfa(_unit(v)),
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _listView() {
    return ListView.separated(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      itemCount: _variants.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (_, i) => _row(_variants[i], withImage: true),
    );
  }

  Widget _selectedRow(Map<String, dynamic> v) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      decoration: const BoxDecoration(
        color: Color(0xFFFFF7F2),
        border: Border(left: BorderSide(color: _orange, width: 4)),
      ),
      child: _row(v, withImage: false),
    );
  }

  Widget _row(Map<String, dynamic> v, {required bool withImage}) {
    final id = v['id'].toString();
    final q = _qty[id] ?? 0;
    final stock = _available(v);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
      child: Row(
        children: [
          if (withImage) ...[_image(v, size: 56), const SizedBox(width: 10)],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${v['name']}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                Text(
                  '${_fcfa(_unit(v))}${stock == null ? '' : '  •  Stock $stock'}',
                  style: const TextStyle(color: Color(0xFF8C8C8C), fontSize: 13),
                ),
              ],
            ),
          ),
          _stepButton(Icons.remove, q > 0 ? () => _change(v, -1) : null),
          SizedBox(
            width: 40,
            child: Text('$q', textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          ),
          _stepButton(Icons.add, stock == 0 ? null : () => _change(v, 1)),
        ],
      ),
    );
  }

  Widget _stepButton(IconData icon, VoidCallback? onTap) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: 40,
          height: 36,
          decoration: BoxDecoration(
            color: const Color(0xFFF4F4F4),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, size: 20, color: onTap == null ? Colors.black26 : Colors.black87),
        ),
      );

  Widget _bottomBar() {
    final pct = _discountPercent;
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: Color(0xFFEEEEEE))),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_fcfa(_total),
                      style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                  Text(
                    '$_totalQty choisi(s)${pct > 0 ? ' • remise −${percentText(pct)} %' : ''}'
                    '${_totalQty > 0 && _totalQty < _minOrder ? ' • minimum $_minOrder' : ''}',
                    style: const TextStyle(color: Color(0xFF8C8C8C), fontSize: 12),
                  ),
                ],
              ),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: _orange,
                padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 14),
              ),
              onPressed: _busy || _totalQty == 0 ? null : _submit,
              child: _busy
                  ? const SizedBox(width: 20, height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Text('Ajouter au panier', style: TextStyle(fontSize: 16)),
            ),
          ],
        ),
      ),
    );
  }
}
