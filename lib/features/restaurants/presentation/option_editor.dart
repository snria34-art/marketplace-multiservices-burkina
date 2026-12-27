import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/format/error_text.dart';
import '../../../core/format/input_parse.dart';
import '../../../core/media/safe_media_picker.dart';

/// Emoji de secours quand le restaurant n'a pas mis de photo.
String foodEmoji(String name) {
  final n = name.toLowerCase();
  const map = <String, String>{
    'poulet': '🍗', 'bœuf': '🥩', 'boeuf': '🥩', 'viande': '🥩', 'mouton': '🍖', 'porc': '🥓',
    'poisson': '🐟', 'crevette': '🦐', 'œuf': '🥚', 'oeuf': '🥚', 'salade': '🥬', 'tomate': '🍅',
    'oignon': '🧅', 'poivron': '🫑', 'carotte': '🥕', 'chou': '🥬', 'piment': '🌶️', 'sauce': '🥣',
    'mayonnaise': '🥚', 'ketchup': '🍅', 'frite': '🍟', 'riz': '🍚', 'attiéké': '🍚', 'tô': '🥣',
    'alloco': '🍌', 'banane': '🍌', 'igname': '🍠', 'fromage': '🧀', 'pain': '🥖', 'haricot': '🫘',
    'avocat': '🥑', 'jus': '🧃', 'bissap': '🧃', 'gingembre': '🧃', 'eau': '💧', 'soda': '🥤',
    'coca': '🥤', 'café': '☕', 'thé': '🍵', 'petit': '🔹', 'moyen': '🔷', 'grand': '🟦',
  };
  for (final e in map.entries) {
    if (n.contains(e.key)) return e.value;
  }
  return '🍽️';
}

/// Modèles prêts à l'emploi : uniquement des NOMS. Aucun prix n'est proposé :
/// chaque restaurant saisit son propre prix (0 si c'est inclus). (type, min, max, choix)
const optionPresets = <String, (String, int, int, List<String>)>{
  'Protéines': ('MULTIPLE', 1, 2, ['Poulet', 'Bœuf', 'Poisson', 'Crevettes', 'Œufs']),
  'Légumes': ('MULTIPLE', 1, 3, ['Salade', 'Tomates', 'Oignons', 'Poivrons', 'Carottes']),
  'Sauces': ('MULTIPLE', 1, 2, ['Sauce tomate', 'Sauce blanche', 'Sauce piquante', 'Sauce arachide', 'Mayonnaise']),
  'Accompagnement': ('SINGLE', 1, 1, ['Riz blanc', 'Riz gras', 'Attiéké', 'Tô', 'Frites']),
  'Piment': ('SINGLE', 1, 1, ['Pas de piment', 'Un peu de piment', 'Beaucoup de piment']),
  'Extras': ('MULTIPLE', 0, 5, ['Frites', 'Riz', 'Alloco', 'Salade mixte', 'Fromage']),
  'Boisson': ('SINGLE', 0, 1, ['Bissap', 'Gingembre', 'Eau 50 cl', 'Soda']),
  'Taille': ('SINGLE', 1, 1, ['Petit', 'Moyen', 'Grand']),
  'Formule': ('MULTIPLE', 0, 2, ['Boisson', 'Dessert']),
};

/// Lit le prix saisi par le restaurant. null = champ vide ou invalide.
/// Accepte « 0 » (inclus), « 2 500 », « 2.500 » ou « 500 F ».
num? parseOptionPrice(String text) => parseFcfa(text, allowZero: true);

/// Badge affiché au client : « 1 à 2 choix », « 1 choix », « Plusieurs choix »…
String selectionBadge(String type, int min, int max) {
  if (type == 'SINGLE') return min == 0 ? 'Facultatif' : '1 choix';
  if (min == 0) return max >= 5 ? 'Plusieurs choix' : 'Jusqu’à $max';
  if (min == max) return '$min choix';
  return '$min à $max choix';
}

class _OptionDraft {
  _OptionDraft(String name, num? price, {this.imageUrl, this.soldOut = false})
      : name = TextEditingController(text: name),
        price = TextEditingController(text: price == null ? '' : '${price.round()}');
  final TextEditingController name;
  final TextEditingController price;
  String? imageUrl;
  bool soldOut;
  bool uploading = false;

  void dispose() {
    name.dispose();
    price.dispose();
  }
}

/// Création ou modification d'un groupe de choix d'un plat. Renvoie true si
/// enregistré.
Future<bool> showOptionGroupEditor(
  BuildContext context,
  WidgetRef ref, {
  required String menuItemId,
  Map<String, dynamic>? group,
}) async {
  final saved = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _OptionGroupEditor(menuItemId: menuItemId, group: group),
  );
  return saved == true;
}

class _OptionGroupEditor extends ConsumerStatefulWidget {
  const _OptionGroupEditor({required this.menuItemId, this.group});
  final String menuItemId;
  final Map<String, dynamic>? group;

  @override
  ConsumerState<_OptionGroupEditor> createState() => _OptionGroupEditorState();
}

class _OptionGroupEditorState extends ConsumerState<_OptionGroupEditor> {
  final _name = TextEditingController();
  String _type = 'MULTIPLE';
  int _min = 1;
  int _max = 2;
  final List<_OptionDraft> _options = [];
  bool _saving = false;
  String? _sellerId;

  @override
  void initState() {
    super.initState();
    final g = widget.group;
    if (g != null) {
      _name.text = '${g['name'] ?? ''}';
      _type = '${g['selection_type'] ?? 'MULTIPLE'}';
      _min = int.tryParse('${g['min']}') ?? 0;
      _max = int.tryParse('${g['max']}') ?? 1;
      for (final o in (g['options'] as List? ?? const [])) {
        if (o is Map) {
          _options.add(_OptionDraft('${o['name']}', num.tryParse('${o['price_delta']}') ?? 0,
              imageUrl: o['image_url']?.toString(), soldOut: o['sold_out'] == true));
        }
      }
    }
    _loadSeller();
  }

  Future<void> _loadSeller() async {
    final client = ref.read(supabaseProvider);
    final user = client?.auth.currentUser;
    if (client == null || user == null) return;
    try {
      final row = await client.from('sellers').select('id').eq('user_id', user.id).maybeSingle();
      _sellerId = row?['id']?.toString();
    } catch (_) {}
  }

  @override
  void dispose() {
    _name.dispose();
    for (final o in _options) {
      o.dispose();
    }
    super.dispose();
  }

  void _applyPreset(String name) {
    final (type, min, max, options) = optionPresets[name]!;
    setState(() {
      _name.text = name;
      _type = type;
      _min = min;
      _max = max;
      for (final o in _options) {
        o.dispose();
      }
      _options
        ..clear()
        ..addAll([for (final n in options) _OptionDraft(n, null)]);
    });
  }

  Future<void> _pickPhoto(_OptionDraft option) async {
    final client = ref.read(supabaseProvider);
    final messenger = ScaffoldMessenger.of(context);
    if (client == null || _sellerId == null) {
      messenger.showSnackBar(const SnackBar(content: Text('Compte vendeur introuvable.')));
      return;
    }
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (s) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Prendre une photo'),
              onTap: () => Navigator.pop(s, ImageSource.camera)),
          ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choisir dans la galerie'),
              onTap: () => Navigator.pop(s, ImageSource.gallery)),
        ]),
      ),
    );
    if (source == null) return;
    final photo = await pickImageSafely(source: source, maxWidth: 600, imageQuality: 80);
    if (photo == null || !mounted) return;
    setState(() => option.uploading = true);
    try {
      final path = '$_sellerId/options/${DateTime.now().millisecondsSinceEpoch}.jpg';
      final bucket = client.storage.from('restaurant-media');
      await bucket.uploadBinary(path, await photo.readAsBytes(),
          fileOptions: const FileOptions(contentType: 'image/jpeg', upsert: true));
      if (mounted) setState(() => option.imageUrl = bucket.getPublicUrl(path));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Envoi de la photo impossible. ${friendlyError(e)}')));
    } finally {
      if (mounted) setState(() => option.uploading = false);
    }
  }

  Future<void> _save() async {
    final client = ref.read(supabaseProvider);
    final messenger = ScaffoldMessenger.of(context);
    final missing = [
      for (final o in _options)
        if (o.name.text.trim().isNotEmpty && parseOptionPrice(o.price.text) == null) o.name.text.trim(),
    ];
    if (missing.isNotEmpty) {
      messenger.showSnackBar(SnackBar(
          content: Text('Indiquez votre prix pour : ${missing.join(', ')} (0 si c’est inclus).')));
      return;
    }
    final options = [
      for (final o in _options)
        if (o.name.text.trim().isNotEmpty)
          {
            'name': o.name.text.trim(),
            'price_delta': parseOptionPrice(o.price.text)!,
            'image_url': o.imageUrl,
            'sold_out': o.soldOut,
          },
    ];
    if (_name.text.trim().isEmpty || options.isEmpty) {
      messenger.showSnackBar(const SnackBar(content: Text('Donnez un nom et au moins un choix.')));
      return;
    }
    final max = _type == 'SINGLE' ? 1 : _max.clamp(1, options.length);
    final min = _min.clamp(0, max);
    setState(() => _saving = true);
    try {
      await client!.rpc('save_restaurant_item_option_group', params: {
        'p_menu_item_id': widget.menuItemId,
        'p_name': _name.text.trim(),
        'p_selection_type': _type,
        'p_min_selections': min,
        'p_max_selections': max,
        'p_options': options,
        'p_group_id': widget.group?['id'],
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Enregistrement impossible. ${friendlyError(e)}')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _stepper(String label, int value, int min, int max, ValueChanged<int> onChanged) => Row(
        children: [
          Expanded(child: Text(label)),
          IconButton(onPressed: value > min ? () => onChanged(value - 1) : null, icon: const Icon(Icons.remove)),
          Text('$value', style: const TextStyle(fontWeight: FontWeight.w700)),
          IconButton(onPressed: value < max ? () => onChanged(value + 1) : null, icon: const Icon(Icons.add)),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final n = _options.length;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.88,
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                children: [
                  Text(widget.group == null ? 'Nouveau choix pour ce plat' : 'Modifier le choix',
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                  if (widget.group == null) ...[
                    const SizedBox(height: 6),
                    const Text('Partez d’un modèle (noms seulement), puis saisissez VOS prix :',
                        style: TextStyle(color: Colors.black54)),
                    Wrap(
                      spacing: 6,
                      children: [
                        for (final k in optionPresets.keys)
                          ActionChip(avatar: Text(foodEmoji(k == 'Protéines' ? 'poulet' : k == 'Légumes' ? 'salade' : k)),
                              label: Text(k), onPressed: () => _applyPreset(k)),
                      ],
                    ),
                  ],
                  TextField(
                      controller: _name,
                      decoration: const InputDecoration(labelText: 'Nom du choix (ex. Protéines, Sauces, Extras)')),
                  const SizedBox(height: 8),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'SINGLE', label: Text('Un seul choix')),
                      ButtonSegment(value: 'MULTIPLE', label: Text('Plusieurs choix')),
                    ],
                    selected: {_type},
                    onSelectionChanged: (v) => setState(() {
                      _type = v.first;
                      if (_type == 'SINGLE') {
                        _max = 1;
                        if (_min > 1) _min = 1;
                      }
                    }),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Obligatoire'),
                    subtitle: const Text('Le client doit choisir avant d’ajouter au panier'),
                    value: _min > 0,
                    onChanged: (v) => setState(() => _min = v ? 1 : 0),
                  ),
                  if (_type == 'MULTIPLE') ...[
                    if (_min > 0) _stepper('Minimum', _min, 1, _max, (v) => setState(() => _min = v)),
                    _stepper('Maximum', _max, _min < 1 ? 1 : _min, n < 1 ? 1 : n, (v) => setState(() => _max = v)),
                    Text('Le client verra : « ${selectionBadge(_type, _min, _max)} »',
                        style: const TextStyle(color: Colors.black54)),
                  ],
                  const Divider(height: 24),
                  for (final o in _options)
                    Card(
                      color: o.soldOut ? const Color(0xFFF2F2F2) : null,
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Row(
                          children: [
                            InkWell(
                              onTap: o.uploading ? null : () => _pickPhoto(o),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: Container(
                                  width: 56,
                                  height: 56,
                                  color: const Color(0xFFF7F7F7),
                                  alignment: Alignment.center,
                                  child: o.uploading
                                      ? const CircularProgressIndicator(strokeWidth: 2)
                                      : o.imageUrl != null
                                          ? Image.network(o.imageUrl!, fit: BoxFit.cover, width: 56, height: 56, cacheWidth: 224)
                                          : Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                                              Text(foodEmoji(o.name.text), style: const TextStyle(fontSize: 20)),
                                              const Text('Photo', style: TextStyle(fontSize: 10, color: Colors.black54)),
                                            ]),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                children: [
                                  TextField(
                                      controller: o.name,
                                      decoration: const InputDecoration(isDense: true, labelText: 'Nom')),
                                  TextField(
                                      controller: o.price,
                                      keyboardType: TextInputType.number,
                                      decoration: const InputDecoration(
                                          isDense: true, labelText: 'Votre prix (FCFA)', hintText: '0 si inclus')),
                                ],
                              ),
                            ),
                            Column(
                              children: [
                                IconButton(
                                  tooltip: 'Retirer',
                                  onPressed: () => setState(() {
                                    _options.remove(o);
                                    o.dispose();
                                  }),
                                  icon: const Icon(Icons.delete_outline),
                                ),
                                Row(mainAxisSize: MainAxisSize.min, children: [
                                  const Text('Épuisé', style: TextStyle(fontSize: 11)),
                                  Switch(value: o.soldOut, onChanged: (v) => setState(() => o.soldOut = v)),
                                ]),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  OutlinedButton.icon(
                    onPressed: _options.length >= 30 ? null : () => setState(() => _options.add(_OptionDraft('', null))),
                    icon: const Icon(Icons.add),
                    label: const Text('Ajouter un choix'),
                  ),
                ],
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: FilledButton(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  onPressed: _saving ? null : _save,
                  child: Text(_saving ? 'Enregistrement…' : 'Enregistrer'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
