import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/location/device_location_service.dart';
import '../../../core/providers/repository_providers.dart';
import '../../shop/presentation/shop_logo.dart';
import '../domain/seller_documents.dart';

class SellerShopPage extends ConsumerStatefulWidget {
  const SellerShopPage({super.key});

  @override
  ConsumerState<SellerShopPage> createState() => _SellerShopPageState();
}

class _SellerShopPageState extends ConsumerState<SellerShopPage> {
  late Future<Map<String, dynamic>?> _future;
  bool _locating = false;
  Map<String, dynamic>? _location;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<Map<String, dynamic>?> _load() async {
    final client = ref.read(supabaseProvider);
    final user = client?.auth.currentUser;
    if (client == null || user == null) {
      throw StateError('Authentification requise.');
    }

    final sellers = await client
        .from('sellers')
        .select('id')
        .eq('user_id', user.id)
        .limit(1);

    if ((sellers as List).isEmpty) {
      throw StateError('Profil vendeur introuvable.');
    }

    final sellerId = (sellers.first as Map)['id'].toString();
    final rows = await client
        .from('shops')
        .select(
          'id,name,description,phone,address,logo_url,cover_url,status,verification_status,handling_hours,created_at,updated_at',
        )
        .eq('seller_id', sellerId)
        .order('created_at')
        .limit(1);

    if ((rows as List).isEmpty) return null;
    final shop = Map<String, dynamic>.from(rows.first as Map);
    try {
      final loc = await client.rpc('seller_shop_location', params: {'p_shop_id': shop['id']});
      _location = loc is Map ? Map<String, dynamic>.from(loc) : null;
    } catch (_) {
      _location = null;
    }
    return shop;
  }

  /// Enregistre la position GPS actuelle : le livreur la voit sur sa carte.
  Future<void> _saveLocation(Map<String, dynamic> shop) async {
    if (_locating) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _locating = true);
    try {
      final position = await DeviceLocationService.current();
      await ref.read(supabaseProvider)!.rpc('seller_set_shop_location', params: {
        'p_shop_id': shop['id'],
        'p_latitude': position.latitude,
        'p_longitude': position.longitude,
      });
      if (!mounted) return;
      setState(() {
        _location = {'latitude': position.latitude, 'longitude': position.longitude};
      });
      messenger.showSnackBar(const SnackBar(content: Text('Position de la boutique enregistrée.')));
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Position non enregistrée : activez le GPS et autorisez la localisation.')),
      );
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _editHandling(Map<String, dynamic> shop) async {
    const choices = [6, 12, 24, 48, 72, 120];
    final hours = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                'En combien de temps expédiez-vous une commande payée ?',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            for (final h in choices)
              ListTile(
                title: Text(h < 24 ? 'Sous $h heures' : 'Sous ${h ~/ 24} jour${h >= 48 ? 's' : ''}'),
                trailing: '${shop['handling_hours']}' == '$h'
                    ? const Icon(Icons.check, color: Colors.green)
                    : null,
                onTap: () => Navigator.pop(context, h),
              ),
          ],
        ),
      ),
    );
    if (hours == null || !mounted) return;
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    try {
      await client.rpc('seller_set_handling_hours',
          params: {'p_shop_id': shop['id'], 'p_hours': hours});
      if (!mounted) return;
      setState(() => _future = _load());
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Délai d’expédition enregistré.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Enregistrement impossible : $error')),
      );
    }
  }

  /// Envoie la photo du logo dans « shop-media » (boutique existante seulement) et
  /// renvoie son chemin ; le chemin est enregistré avec la boutique.
  Future<({String path, Uint8List bytes})?> _pickShopLogo(String shopId) async {
    final client = ref.read(supabaseProvider);
    if (client == null) return null;
    final photo = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 512,
      maxHeight: 512,
      imageQuality: 85,
    );
    if (photo == null) return null;
    final bytes = await photo.readAsBytes();
    final extension = imageExtension(photo.path);
    final path = shopLogoPath(
      shopId: shopId,
      stamp: DateTime.now().millisecondsSinceEpoch,
      extension: extension,
    );
    await client.storage.from('shop-media').uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(
            contentType: imageMimeType(extension),
            upsert: false,
          ),
        );
    return (path: path, bytes: bytes);
  }

  Future<void> _edit(Map<String, dynamic>? current) async {
    final shopId = current?['id']?.toString();
    final form = await showDialog<_ShopForm>(
      context: context,
      builder: (_) => _ShopDialog(
        current: current,
        onPickLogo: shopId == null ? null : () => _pickShopLogo(shopId),
      ),
    );
    if (!mounted || form == null) return;

    final client = ref.read(supabaseProvider);
    if (client == null) return;

    try {
      final dynamic result;
      if (current == null) {
        result = await client.rpc(
          'create_seller_shop',
          params: {
            'p_name': form.name,
            'p_description': form.description,
            'p_phone': form.phone,
            'p_address': form.address,
            'p_logo_url': form.logoUrl,
            'p_cover_url': form.coverUrl,
          },
        );
      } else {
        result = await client.rpc(
          'update_seller_shop',
          params: {
            'p_shop_id': current['id'],
            'p_name': form.name,
            'p_description': form.description,
            'p_phone': form.phone,
            'p_address': form.address,
            'p_logo_url': form.logoUrl,
            'p_cover_url': form.coverUrl,
          },
        );
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Boutique enregistrée : $result')),
      );
      setState(() => _future = _load());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Enregistrement refusé : $error')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Ma boutique'),
        actions: [
          IconButton(
            onPressed: () => setState(() => _future = _load()),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: FutureBuilder<Map<String, dynamic>?>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Chargement impossible : ${snapshot.error}',
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }

          final shop = snapshot.data;
          if (shop == null) {
            return Center(
              child: FilledButton.icon(
                onPressed: () => _edit(null),
                icon: const Icon(Icons.add_business_outlined),
                label: const Text('Créer ma boutique'),
              ),
            );
          }

          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: ListTile(
                  leading: const CircleAvatar(
                    child: Icon(Icons.storefront_outlined),
                  ),
                  title: Text(shop['name']?.toString() ?? 'Boutique'),
                  subtitle: Text(
                    'Statut : ${shop['status']?.toString() ?? '-'}\nValidation : ${shop['verification_status']?.toString() ?? '-'}',
                  ),
                ),
              ),
              ListTile(
                title: const Text('Description'),
                subtitle: Text(
                  shop['description']?.toString() ?? 'Non renseignée',
                ),
              ),
              ListTile(
                leading: const Icon(Icons.phone_outlined),
                title: Text(shop['phone']?.toString() ?? 'Non renseigné'),
              ),
              ListTile(
                leading: const Icon(Icons.location_on_outlined),
                title: Text(shop['address']?.toString() ?? 'Non renseignée'),
              ),
              ListTile(
                leading: Icon(
                  _location == null ? Icons.my_location : Icons.check_circle,
                  color: _location == null ? null : Colors.green,
                ),
                title: Text(_location == null
                    ? 'Position GPS de la boutique non enregistrée'
                    : 'Position GPS de la boutique enregistrée'),
                subtitle: const Text(
                    'Placez-vous dans la boutique puis touchez ici : les livreurs '
                    'verront votre point de retrait sur leur carte.'),
                trailing: _locating
                    ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.edit_location_alt_outlined),
                onTap: () => _saveLocation(shop),
              ),
              ListTile(
                leading: const Icon(Icons.local_shipping_outlined),
                title: Text(
                    'Délai d’expédition : ${shop['handling_hours'] ?? 48} h'),
                subtitle: const Text(
                    'Temps maximum pour préparer une commande payée. '
                    'Affiché aux clients sur vos produits.'),
                trailing: const Icon(Icons.edit_outlined),
                onTap: () => _editHandling(shop),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: () => _edit(shop),
                icon: const Icon(Icons.edit_outlined),
                label: const Text('Modifier la boutique'),
              ),
              const SizedBox(height: 8),
              const Text(
                'Après une modification, la boutique repasse en validation afin de protéger les clients contre une modification non contrôlée.',
              ),
            ],
          );
        },
      ),
    );
  }
}

class _ShopForm {
  const _ShopForm({
    required this.name,
    required this.description,
    required this.phone,
    required this.address,
    required this.logoUrl,
    required this.coverUrl,
  });

  final String name;
  final String description;
  final String phone;
  final String address;
  final String logoUrl;
  final String coverUrl;
}

class _ShopDialog extends StatefulWidget {
  const _ShopDialog({this.current, this.onPickLogo});

  final Map<String, dynamic>? current;

  /// Envoie une photo de logo ; absent pour une boutique pas encore créée.
  final Future<({String path, Uint8List bytes})?> Function()? onPickLogo;

  @override
  State<_ShopDialog> createState() => _ShopDialogState();
}

class _ShopDialogState extends State<_ShopDialog> {
  late final TextEditingController _name;
  late final TextEditingController _description;
  late final TextEditingController _phone;
  late final TextEditingController _address;
  late final TextEditingController _logo;
  late final TextEditingController _cover;
  Uint8List? _logoBytes;
  bool _pickingLogo = false;

  @override
  void initState() {
    super.initState();
    final c = widget.current;
    _name = TextEditingController(text: c?['name']?.toString() ?? '');
    _description =
        TextEditingController(text: c?['description']?.toString() ?? '');
    _phone = TextEditingController(text: c?['phone']?.toString() ?? '');
    _address = TextEditingController(text: c?['address']?.toString() ?? '');
    _logo = TextEditingController(text: c?['logo_url']?.toString() ?? '');
    _cover = TextEditingController(text: c?['cover_url']?.toString() ?? '');
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _phone.dispose();
    _address.dispose();
    _logo.dispose();
    _cover.dispose();
    super.dispose();
  }

  Future<void> _pickLogo() async {
    final pick = widget.onPickLogo;
    if (pick == null || _pickingLogo) return;
    setState(() => _pickingLogo = true);
    try {
      final picked = await pick();
      if (picked != null && mounted) {
        setState(() {
          _logo.text = picked.path;
          _logoBytes = picked.bytes;
        });
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Logo refusé : $error')),
      );
    } finally {
      if (mounted) setState(() => _pickingLogo = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        widget.current == null ? 'Créer ma boutique' : 'Modifier ma boutique',
      ),
      content: SingleChildScrollView(
        child: Column(
          children: [
            TextField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Nom unique de la boutique',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _description,
              maxLines: 3,
              decoration: const InputDecoration(labelText: 'Description'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: 'Téléphone'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _address,
              decoration: const InputDecoration(labelText: 'Adresse'),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                SizedBox(
                  width: 56,
                  height: 56,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: _logoBytes != null
                        ? Image.memory(_logoBytes!, fit: BoxFit.cover)
                        : ShopLogoImage(
                            raw: _logo.text,
                            fallback: const ColoredBox(
                              color: Color(0xFFF1F1F1),
                              child: Icon(Icons.storefront_outlined),
                            ),
                          ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: widget.onPickLogo == null || _pickingLogo
                        ? null
                        : _pickLogo,
                    icon: const Icon(Icons.photo_camera_outlined),
                    label: Text(
                      widget.onPickLogo == null
                          ? 'Logo : après l’enregistrement'
                          : _pickingLogo
                              ? 'Envoi du logo…'
                              : 'Choisir le logo',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _cover,
              decoration: const InputDecoration(labelText: 'URL de couverture'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: () {
            final name = _name.text.trim();
            if (name.length < 2) return;
            Navigator.pop(
              context,
              _ShopForm(
                name: name,
                description: _description.text.trim(),
                phone: _phone.text.trim(),
                address: _address.text.trim(),
                logoUrl: _logo.text.trim(),
                coverUrl: _cover.text.trim(),
              ),
            );
          },
          child: const Text('Enregistrer'),
        ),
      ],
    );
  }
}
