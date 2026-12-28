import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/security/personal_code.dart';
import 'seller_products_page.dart' show sellerProductsRepositoryProvider;
import '../../../core/theme/app_colors.dart';
import '../../../core/format/error_text.dart';
import '../../../core/format/input_parse.dart';
import '../../../core/media/safe_media_picker.dart';
import '../../../core/format/fcfa_text.dart';

/// Vendeur : conditionnements (variantes avec photo, prix, stock),
/// minimum de commande et prix dégressifs par quantité.
class SellerVariantsPage extends ConsumerStatefulWidget {
  const SellerVariantsPage({
    super.key,
    required this.productId,
    required this.productName,
    required this.basePrice,
  });

  final String productId;
  final String productName;
  final num basePrice;

  @override
  ConsumerState<SellerVariantsPage> createState() => _SellerVariantsPageState();
}

class _SellerVariantsPageState extends ConsumerState<SellerVariantsPage> {
  Map<String, dynamic>? _data;
  List<Map<String, dynamic>> _attributes = const [];
  final Map<String, String> _imageUrls = {};
  Object? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  List<Map<String, dynamic>> _list(String key) =>
      (_data?[key] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();

  bool _isDetail(Map<String, dynamic> img) =>
      '${img['role'] ?? ''}'.toUpperCase() == 'DETAIL';

  /// Photos du carrousel (tout sauf les images de description).
  List<Map<String, dynamic>> get _photos =>
      _list('images').where((i) => !_isDetail(i)).toList();

  /// Images longues du bas de la fiche, dans l'ordre d'affichage.
  List<Map<String, dynamic>> get _detailImages =>
      _list('images').where(_isDetail).toList();

  Future<void> _reload() async {
    final repo = ref.read(sellerProductsRepositoryProvider);
    if (repo == null) return;
    try {
      final data = await repo.variants(widget.productId);
      final client = ref.read(supabaseProvider);
      var attributes = const <Map<String, dynamic>>[];
      if (client != null) {
        try {
          final rows = await client
              .from('product_attributes')
              .select('attribute_name,attribute_value,sort_order')
              .eq('product_id', widget.productId)
              .order('sort_order');
          attributes = [for (final r in rows) Map<String, dynamic>.from(r)];
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _data = data;
        _attributes = attributes;
        _error = null;
      });
      final catalog = ref.read(catalogRepositoryProvider);
      if (catalog == null) return;
      for (final img in _list('images')) {
        final id = img['id'].toString();
        if (_imageUrls.containsKey(id)) continue;
        try {
          final url = await catalog.productImageUrl(img['path'].toString());
          if (mounted && url != null) setState(() => _imageUrls[id] = url);
        } catch (_) {}
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  String _message(Object e) {
    final t = e.toString();
    if (t.contains('personal_code') || t.contains('recent_code')) {
      return 'Code personnel requis pour modifier un prix.';
    }
    if (t.contains('product_not_owned')) {
      return 'Ce produit ne vous appartient pas.';
    }
    if (t.contains('price_invalid')) return 'Prix invalide.';
    if (t.contains('variant_name_invalid')) return 'Nom de conditionnement invalide.';
    if (t.contains('image_not_of_product')) return 'Cette photo n’appartient pas au produit.';
    if (t.contains('tiers_invalid')) return 'Paliers invalides.';
    if (t.contains('min_order')) return 'Minimum de commande invalide (1 à 10 000).';
    if (t.contains('too_many_detail_images')) {
      return 'Maximum 20 images de description par article.';
    }
    if (t.contains('last_product_photo')) {
      return 'Gardez au moins une photo : l’article est déjà publié ou en vérification.';
    }
    if (t.contains('invalid_image_role') || t.contains('seller_set_image_caption') ||
        t.contains('seller_move_product_image') || t.contains('seller_delete_product_image')) {
      return 'Cette fonction n’est pas encore activée sur le serveur.';
    }
    return friendlyError(e);
  }

  Future<void> _run(Future<void> Function() action, String ok) async {
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ok)));
      await _reload();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_message(e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addPhoto() async {
    final repo = ref.read(sellerProductsRepositoryProvider);
    if (repo == null) return;
    final file = await pickImageSafely(
      source: ImageSource.gallery,
      maxWidth: 1600,
      imageQuality: 85,
    );
    if (file == null) return;
    await _run(
      () => repo.uploadProductImage(
          productId: widget.productId, file: file, imageRole: 'PRODUCT'),
      'Photo ajoutée.',
    );
  }

  Future<String?> _askCaption({String initial = '', required String title}) async {
    final ctrl = TextEditingController(text: initial);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: 300,
          maxLines: 4,
          minLines: 2,
          decoration: const InputDecoration(
            hintText: 'Ex. : Manche en bois, ne chauffe pas pendant la cuisson',
            helperText: 'Facultatif. Affiché sous l’image sur la fiche.',
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: const Text('Valider')),
        ],
      ),
    );
    ctrl.dispose();
    return result;
  }

  Future<void> _addDetailImage() async {
    final repo = ref.read(sellerProductsRepositoryProvider);
    if (repo == null) return;
    if (_detailImages.length >= 20) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Maximum 20 images de description par article.')));
      return;
    }
    final file = await pickImageSafely(
      source: ImageSource.gallery,
      maxWidth: 1600,
      imageQuality: 85,
    );
    if (file == null || !mounted) return;
    final caption = await _askCaption(title: 'Texte sous l’image');
    if (caption == null) return;
    await _run(
      () => repo.uploadProductImage(
          productId: widget.productId,
          file: file,
          imageRole: 'DETAIL',
          caption: caption),
      'Image de description ajoutée.',
    );
  }

  Future<void> _imageActions(Map<String, dynamic> img, {required bool detail}) async {
    final repo = ref.read(sellerProductsRepositoryProvider);
    if (repo == null) return;
    final id = img['id'].toString();
    final group = detail ? _detailImages : _photos;
    final index = group.indexWhere((i) => i['id'].toString() == id);
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (detail)
              ListTile(
                leading: const Icon(Icons.edit_note),
                title: const Text('Modifier le texte'),
                onTap: () => Navigator.pop(ctx, 'caption'),
              ),
            if (index > 0)
              ListTile(
                leading: Icon(detail ? Icons.arrow_upward : Icons.arrow_back),
                title: Text(detail ? 'Monter' : 'Déplacer à gauche'),
                onTap: () => Navigator.pop(ctx, 'up'),
              ),
            if (index >= 0 && index < group.length - 1)
              ListTile(
                leading: Icon(detail ? Icons.arrow_downward : Icons.arrow_forward),
                title: Text(detail ? 'Descendre' : 'Déplacer à droite'),
                onTap: () => Navigator.pop(ctx, 'down'),
              ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: AppColors.danger),
              title: const Text('Supprimer', style: TextStyle(color: AppColors.danger)),
              onTap: () => Navigator.pop(ctx, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'caption':
        final text = await _askCaption(
            initial: '${img['caption'] ?? ''}', title: 'Texte sous l’image');
        if (text == null) return;
        await _run(() => repo.setImageCaption(id, text), 'Texte enregistré.');
      case 'up':
        await _run(() => repo.moveProductImage(id, -1), 'Ordre modifié.');
      case 'down':
        await _run(() => repo.moveProductImage(id, 1), 'Ordre modifié.');
      case 'delete':
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Supprimer cette image ?'),
            content: Text(detail
                ? 'Elle disparaîtra du bas de la fiche article.'
                : 'Elle disparaîtra de la fiche et des conditionnements qui l’utilisent.'),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Annuler')),
              FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Supprimer')),
            ],
          ),
        );
        if (ok != true) return;
        await _run(() => repo.deleteProductImage(id), 'Image supprimée.');
        _imageUrls.remove(id);
    }
  }

  Future<void> _editVariant([Map<String, dynamic>? v]) async {
    final repo = ref.read(sellerProductsRepositoryProvider);
    if (repo == null) return;
    final result = await showModalBottomSheet<_VariantForm>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _VariantEditor(
        variant: v,
        images: _photos,
        imageUrls: _imageUrls,
        basePrice: widget.basePrice,
        nextOrder: _list('variants').length,
      ),
    );
    if (result == null || !mounted) return;
    final oldPrice = v == null ? null : num.tryParse('${v['price']}');
    final priceChanged = v != null && result.price != oldPrice;
    if (priceChanged) {
      final ok = await confirmWithPersonalCode(context, ref,
          reason: 'Confirmez le changement de prix avec votre code personnel.');
      if (!ok || !mounted) return;
    }
    await _run(
      () async {
        await repo.saveVariant(
          productId: widget.productId,
          variantId: v?['id']?.toString(),
          name: result.name,
          price: result.price,
          imageId: result.imageId,
          sortOrder: result.sortOrder,
          active: result.active,
          initialStock: result.initialStock,
        );
      },
      v == null ? 'Conditionnement ajouté.' : 'Conditionnement modifié.',
    );
  }

  /// Caractéristiques affichées sur la fiche (Marque, Origine, Poids…).
  Future<void> _editAttributes() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    final result = await showModalBottomSheet<List<Map<String, String>>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _AttributesEditor(initial: _attributes),
    );
    if (result == null || !mounted) return;
    await _run(
      () => client.rpc('seller_set_product_attributes', params: {
        'p_product_id': widget.productId,
        'p_attributes': result,
      }),
      'Caractéristiques enregistrées.',
    );
  }

  Future<void> _editRules() async {
    final repo = ref.read(sellerProductsRepositoryProvider);
    if (repo == null) return;
    final currentMin = int.tryParse('${_data?['min_order_qty']}') ?? 1;
    final currentTiers = _list('tiers');
    final result = await showModalBottomSheet<_RulesForm>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _RulesEditor(minOrder: currentMin, tiers: currentTiers),
    );
    if (result == null || !mounted) return;
    String norm(List<Map<String, dynamic>> l) =>
        l.map((t) => '${int.tryParse('${t['min_qty']}')}:${num.tryParse('${t['discount_percent']}')}').join(',');
    final tiersChanged = norm(currentTiers) != norm(result.tiers);
    if (tiersChanged) {
      final ok = await confirmWithPersonalCode(context, ref,
          reason: 'Les prix de gros sont des prix : confirmez avec votre code personnel.');
      if (!ok || !mounted) return;
    }
    await _run(
      () => repo.setSalesRules(
        productId: widget.productId,
        minOrderQty: result.minOrder,
        tiers: [
          for (final t in result.tiers)
            {
              'min_qty': int.parse('${t['min_qty']}'),
              'discount_percent': num.parse('${t['discount_percent']}'),
            },
        ],
      ),
      'Règles de vente enregistrées.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final variants = _list('variants');
    final tiers = _list('tiers');
    final min = int.tryParse('${_data?['min_order_qty']}') ?? 1;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Conditionnements et gros'),
        bottom: _busy
            ? const PreferredSize(
                preferredSize: Size.fromHeight(3),
                child: LinearProgressIndicator(minHeight: 3),
              )
            : null,
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _busy || _data == null ? null : () => _editVariant(),
        icon: const Icon(Icons.add),
        label: const Text('Conditionnement'),
      ),
      body: _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_message(_error!), textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    OutlinedButton(onPressed: _reload, child: const Text('Réessayer')),
                  ],
                ),
              ),
            )
          : _data == null
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _reload,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
                    children: [
                      Text(widget.productName,
                          style: Theme.of(context).textTheme.titleMedium),
                      Text('Prix de base : ${fcfaText(widget.basePrice)}',
                          style: const TextStyle(color: Colors.black54)),
                      const SizedBox(height: 12),
                      Card(
                        child: ListTile(
                          leading: const Icon(Icons.sell_outlined),
                          title: Text('Minimum de commande : $min'),
                          subtitle: Text(tiers.isEmpty
                              ? 'Aucun prix de gros'
                              : tiers
                                  .map((t) => 'dès ${t['min_qty']} : −${t['discount_percent']} %')
                                  .join('\n')),
                          trailing: const Icon(Icons.edit_outlined),
                          onTap: _busy ? null : _editRules,
                        ),
                      ),
                      Card(
                        child: ListTile(
                          leading: const Icon(Icons.list_alt_outlined),
                          title: Text('Caractéristiques (${_attributes.length})'),
                          subtitle: Text(_attributes.isEmpty
                              ? 'Marque, origine, poids, garantie… affichés sur la fiche'
                              : _attributes
                                  .map((a) => '${a['attribute_name']} : ${a['attribute_value']}')
                                  .join('\n')),
                          trailing: const Icon(Icons.edit_outlined),
                          onTap: _busy ? null : _editAttributes,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: Text('Photos du produit (${_photos.length})',
                                style: const TextStyle(fontWeight: FontWeight.w700)),
                          ),
                          TextButton.icon(
                            onPressed: _busy ? null : _addPhoto,
                            icon: const Icon(Icons.add_a_photo_outlined),
                            label: const Text('Ajouter'),
                          ),
                        ],
                      ),
                      SizedBox(
                        height: 72,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          children: [
                            for (final img in _photos)
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(8),
                                  onTap: _busy
                                      ? null
                                      : () => _imageActions(img, detail: false),
                                  child: _thumb(_imageUrls[img['id'].toString()], 72),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                                'Images de description (${_detailImages.length})',
                                style: const TextStyle(fontWeight: FontWeight.w700)),
                          ),
                          TextButton.icon(
                            onPressed: _busy ? null : _addDetailImage,
                            icon: const Icon(Icons.add_photo_alternate_outlined),
                            label: const Text('Ajouter'),
                          ),
                        ],
                      ),
                      const Text(
                        'Grandes images affichées en bas de la fiche, l’une sous '
                        'l’autre, chacune avec un petit texte : détails, matière, '
                        'mode d’emploi, dimensions…',
                        style: TextStyle(color: Colors.black54, fontSize: 12.5),
                      ),
                      const SizedBox(height: 6),
                      for (final img in _detailImages)
                        Card(
                          child: ListTile(
                            leading: _thumb(_imageUrls[img['id'].toString()], 52),
                            title: Text(
                              '${img['caption'] ?? ''}'.trim().isEmpty
                                  ? 'Sans texte'
                                  : '${img['caption']}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: '${img['caption'] ?? ''}'.trim().isEmpty
                                  ? const TextStyle(color: Colors.black45)
                                  : null,
                            ),
                            trailing: const Icon(Icons.more_vert),
                            onTap: _busy ? null : () => _imageActions(img, detail: true),
                          ),
                        ),
                      const SizedBox(height: 12),
                      Text('Conditionnements (${variants.length})',
                          style: const TextStyle(fontWeight: FontWeight.w700)),
                      if (variants.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 16),
                          child: Text(
                            'Aucun conditionnement. Ajoutez par exemple « Carton de 12 », '
                            '« Sac de 25 kg », « Unité ». Chaque conditionnement a sa photo, '
                            'son prix et son stock.',
                            style: TextStyle(color: Colors.black54),
                          ),
                        ),
                      for (final v in variants)
                        Card(
                          child: ListTile(
                            leading: _thumb(_imageUrls[v['image_id']?.toString()], 48),
                            title: Text('${v['name']}'),
                            subtitle: Text(
                              '${v['price'] == null ? 'Prix de base' : fcfaText(v['price'])}'
                              ' • Stock ${v['stock'] ?? 0} • Réservé ${v['reserved'] ?? 0}'
                              '${v['active'] == false ? ' • Masqué' : ''}',
                            ),
                            trailing: const Icon(Icons.edit_outlined),
                            onTap: _busy ? null : () => _editVariant(v),
                          ),
                        ),
                    ],
                  ),
                ),
    );
  }
}

Widget _thumb(String? url, double size) => ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Container(
        width: size,
        height: size,
        color: const Color(0xFFF2F2F2),
        child: url == null
            ? const Icon(Icons.image_outlined, color: Colors.black38)
            : Image.network(url, fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined)),
      ),
    );

class _VariantForm {
  const _VariantForm(this.name, this.price, this.imageId, this.sortOrder,
      this.active, this.initialStock);
  final String name;
  final num? price;
  final String? imageId;
  final int sortOrder;
  final bool active;
  final int initialStock;
}

class _VariantEditor extends StatefulWidget {
  const _VariantEditor({
    required this.variant,
    required this.images,
    required this.imageUrls,
    required this.basePrice,
    required this.nextOrder,
  });

  final Map<String, dynamic>? variant;
  final List<Map<String, dynamic>> images;
  final Map<String, String> imageUrls;
  final num basePrice;
  final int nextOrder;

  @override
  State<_VariantEditor> createState() => _VariantEditorState();
}

class _VariantEditorState extends State<_VariantEditor> {
  late final _name = TextEditingController(text: widget.variant?['name']?.toString() ?? '');
  late final _price = TextEditingController(
      text: widget.variant?['price'] == null
          ? ''
          : '${num.tryParse('${widget.variant!['price']}')?.round() ?? ''}');
  late final _stock = TextEditingController(text: '0');
  late final _order = TextEditingController(
      text: '${widget.variant?['sort_order'] ?? widget.nextOrder}');
  late String? _imageId = widget.variant?['image_id']?.toString();
  late bool _active = widget.variant?['active'] != false;
  String? _error;

  bool get _isNew => widget.variant == null;

  @override
  void dispose() {
    _name.dispose();
    _price.dispose();
    _stock.dispose();
    _order.dispose();
    super.dispose();
  }

  void _save() {
    final name = _name.text.trim();
    if (name.length < 2) {
      setState(() => _error = 'Nom trop court.');
      return;
    }
    final price = parseOptionalFcfa(_price.text, allowZero: false);
    if (price == -1) {
      setState(() => _error = 'Prix invalide. Indiquez un montant en FCFA, ex. 2 500.');
      return;
    }
    final stock = parseWholeNumber(_stock.text) ?? -1;
    if (_isNew && stock < 0) {
      setState(() => _error = 'Stock invalide.');
      return;
    }
    Navigator.pop(
      context,
      _VariantForm(name, price, _imageId, int.tryParse(_order.text.trim()) ?? 0,
          _active, _isNew ? stock : 0),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, MediaQuery.of(context).viewInsets.bottom + 16),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(_isNew ? 'Nouveau conditionnement' : 'Modifier le conditionnement',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            TextField(
              controller: _name,
              decoration: const InputDecoration(
                  labelText: 'Nom (ex. Carton de 12)', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _price,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'Prix (FCFA)',
                helperText: 'Vide = prix de base (${fcfaText(widget.basePrice)})',
                border: const OutlineInputBorder(),
              ),
            ),
            if (_isNew) ...[
              const SizedBox(height: 10),
              TextField(
                controller: _stock,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                    labelText: 'Stock initial', border: OutlineInputBorder()),
              ),
            ],
            const SizedBox(height: 10),
            TextField(
              controller: _order,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                  labelText: 'Ordre d’affichage', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 12),
            const Text('Photo du conditionnement'),
            const SizedBox(height: 6),
            SizedBox(
              height: 72,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  ChoiceChip(
                    label: const Text('Aucune'),
                    selected: _imageId == null,
                    onSelected: (_) => setState(() => _imageId = null),
                  ),
                  const SizedBox(width: 8),
                  for (final img in widget.images)
                    GestureDetector(
                      onTap: () => setState(() => _imageId = img['id'].toString()),
                      child: Container(
                        margin: const EdgeInsets.only(right: 8),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: _imageId == img['id'].toString()
                                ? AppColors.red
                                : Colors.transparent,
                            width: 3,
                          ),
                        ),
                        child: _thumb(widget.imageUrls[img['id'].toString()], 64),
                      ),
                    ),
                ],
              ),
            ),
            if (widget.images.isEmpty)
              const Text('Ajoutez d’abord des photos au produit.',
                  style: TextStyle(color: Colors.black54, fontSize: 12)),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _active,
              onChanged: (v) => setState(() => _active = v),
              title: const Text('Visible par les acheteurs'),
            ),
            if (!_isNew)
              const Text('Pour changer le stock, utilisez « Modifier le stock ».',
                  style: TextStyle(color: Colors.black54, fontSize: 12)),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_error!, style: const TextStyle(color: AppColors.danger)),
              ),
            const SizedBox(height: 12),
            FilledButton(onPressed: _save, child: const Text('Enregistrer')),
          ],
        ),
      ),
    );
  }
}

class _RulesForm {
  const _RulesForm(this.minOrder, this.tiers);
  final int minOrder;
  final List<Map<String, dynamic>> tiers;
}

class _RulesEditor extends StatefulWidget {
  const _RulesEditor({required this.minOrder, required this.tiers});
  final int minOrder;
  final List<Map<String, dynamic>> tiers;

  @override
  State<_RulesEditor> createState() => _RulesEditorState();
}

class _RulesEditorState extends State<_RulesEditor> {
  late final _min = TextEditingController(text: '${widget.minOrder}');
  late final List<(TextEditingController, TextEditingController)> _rows = [
    for (final t in widget.tiers)
      (
        TextEditingController(text: '${t['min_qty']}'),
        TextEditingController(text: '${t['discount_percent']}'),
      ),
  ];
  String? _error;

  @override
  void dispose() {
    _min.dispose();
    for (final r in _rows) {
      r.$1.dispose();
      r.$2.dispose();
    }
    super.dispose();
  }

  void _save() {
    final min = int.tryParse(_min.text.trim());
    if (min == null || min < 1 || min > 10000) {
      setState(() => _error = 'Minimum entre 1 et 10 000.');
      return;
    }
    final tiers = <Map<String, dynamic>>[];
    final seen = <int>{};
    for (final r in _rows) {
      final q = int.tryParse(r.$1.text.trim());
      final p = num.tryParse(r.$2.text.trim().replaceAll(',', '.'));
      if (q == null && p == null) continue;
      if (q == null || q < 2 || q > 100000 || p == null || p <= 0 || p > 90) {
        setState(() => _error = 'Chaque palier : quantité ≥ 2 et remise entre 0 et 90 %.');
        return;
      }
      if (!seen.add(q)) {
        setState(() => _error = 'Deux paliers ont la même quantité.');
        return;
      }
      tiers.add({'min_qty': q, 'discount_percent': p});
    }
    tiers.sort((a, b) => (a['min_qty'] as int).compareTo(b['min_qty'] as int));
    for (var i = 1; i < tiers.length; i++) {
      if ((tiers[i]['discount_percent'] as num) <= (tiers[i - 1]['discount_percent'] as num)) {
        setState(() => _error = 'La remise doit augmenter avec la quantité.');
        return;
      }
    }
    Navigator.pop(context, _RulesForm(min, tiers));
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, MediaQuery.of(context).viewInsets.bottom + 16),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Minimum et prix de gros', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            TextField(
              controller: _min,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Minimum de commande (toutes variantes)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            const Text('Paliers de remise (6 maximum)'),
            for (var i = 0; i < _rows.length; i++)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _rows[i].$1,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                            labelText: 'Dès (quantité)', border: OutlineInputBorder()),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _rows[i].$2,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(
                            labelText: 'Remise %', border: OutlineInputBorder()),
                      ),
                    ),
                    IconButton(
                      onPressed: () => setState(() {
                        final r = _rows.removeAt(i);
                        r.$1.dispose();
                        r.$2.dispose();
                      }),
                      icon: const Icon(Icons.delete_outline),
                    ),
                  ],
                ),
              ),
            if (_rows.length < 6)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => setState(() =>
                      _rows.add((TextEditingController(), TextEditingController()))),
                  icon: const Icon(Icons.add),
                  label: const Text('Ajouter un palier'),
                ),
              ),
            if (_error != null)
              Text(_error!, style: const TextStyle(color: AppColors.danger)),
            const SizedBox(height: 12),
            FilledButton(onPressed: _save, child: const Text('Enregistrer')),
          ],
        ),
      ),
    );
  }
}


/// Suggestions de caractéristiques (le fournisseur choisit et remplit).
const attributeSuggestions = [
  'Marque', 'Origine', 'Poids', 'Dimensions', 'Matière', 'Couleur',
  'Conditionnement', 'Conservation', 'Garantie', 'Composition',
];

class _AttributesEditor extends StatefulWidget {
  const _AttributesEditor({required this.initial});

  final List<Map<String, dynamic>> initial;

  @override
  State<_AttributesEditor> createState() => _AttributesEditorState();
}

class _AttributesEditorState extends State<_AttributesEditor> {
  late final List<(TextEditingController, TextEditingController)> _rows = [
    for (final a in widget.initial)
      (
        TextEditingController(text: '${a['attribute_name'] ?? ''}'),
        TextEditingController(text: '${a['attribute_value'] ?? ''}'),
      ),
  ];

  @override
  void initState() {
    super.initState();
    if (_rows.isEmpty) _add();
  }

  @override
  void dispose() {
    for (final (a, b) in _rows) {
      a.dispose();
      b.dispose();
    }
    super.dispose();
  }

  void _add([String name = '']) {
    if (_rows.length >= 20) return;
    setState(() => _rows.add((TextEditingController(text: name), TextEditingController())));
  }

  @override
  Widget build(BuildContext context) {
    final used = _rows.map((r) => r.$1.text.trim().toLowerCase()).toSet();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Caractéristiques du produit',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const Text('Ce que l’acheteur veut savoir avant de commander.',
                style: TextStyle(color: Colors.black54)),
            const SizedBox(height: 8),
            Wrap(spacing: 6, children: [
              for (final s in attributeSuggestions)
                if (!used.contains(s.toLowerCase()))
                  ActionChip(label: Text(s), onPressed: () => _add(s)),
            ]),
            for (var i = 0; i < _rows.length; i++)
              Row(children: [
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: _rows[i].$1,
                    decoration: const InputDecoration(labelText: 'Nom'),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 3,
                  child: TextField(
                    controller: _rows[i].$2,
                    decoration: const InputDecoration(labelText: 'Valeur'),
                  ),
                ),
                IconButton(
                  tooltip: 'Retirer',
                  onPressed: () => setState(() {
                    final r = _rows.removeAt(i);
                    r.$1.dispose();
                    r.$2.dispose();
                  }),
                  icon: const Icon(Icons.close),
                ),
              ]),
            TextButton.icon(
              onPressed: _rows.length >= 20 ? null : () => _add(),
              icon: const Icon(Icons.add),
              label: const Text('Ajouter une ligne'),
            ),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: () => Navigator.pop(context, [
                for (final (a, b) in _rows)
                  if (a.text.trim().isNotEmpty && b.text.trim().isNotEmpty)
                    {'name': a.text.trim(), 'value': b.text.trim()},
              ]),
              child: const Text('Enregistrer'),
            ),
          ],
        ),
      ),
    );
  }
}
