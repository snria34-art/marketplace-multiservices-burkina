import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/location/device_location_service.dart';
import '../../../core/providers/repository_providers.dart';
import '../../../core/theme/app_colors.dart';
import '../data/seller_products_repository.dart';
import 'widgets/shop_family_picker.dart';
import '../../../core/format/error_text.dart';
import '../../shop/presentation/shop_logo.dart';
import '../../../core/media/safe_media_picker.dart';

const _shopStatusLabels = <String, String>{
  'DRAFT': 'Brouillon',
  'PENDING_REVIEW': 'En cours de vérification',
  'ACTIVE': 'Ouverte',
  'SUSPENDED': 'Suspendue',
  'CLOSED': 'Fermée',
};

const _shopVerificationLabels = <String, String>{
  'UNVERIFIED': 'Non vérifiée',
  'PENDING': 'En attente',
  'VERIFIED': 'Vérifiée',
  'REJECTED': 'Refusée',
};

/// La boutique choisie, ou la première si le choix n'existe plus.
Map<String, dynamic> pickShop(List<Map<String, dynamic>> shops, String? id) {
  for (final s in shops) {
    if (s['id']?.toString() == id) return s;
  }
  return shops.first;
}

class SellerShopPage extends ConsumerStatefulWidget {
  const SellerShopPage({super.key});

  @override
  ConsumerState<SellerShopPage> createState() => _SellerShopPageState();
}

class _SellerShopPageState extends ConsumerState<SellerShopPage> {
  late Future<Map<String, dynamic>?> _future;
  bool _locating = false;
  Map<String, dynamic>? _location;

  /// Toutes les boutiques du fournisseur, et celle qu'il est en train de voir.
  List<Map<String, dynamic>> _shops = const [];
  String? _shopId;

  /// Catégories choisies par la boutique affichée.
  Set<String> _categoryIds = const {};

  /// Famille de produits de la boutique affichée (nom), si elle est choisie.
  String? _familyName;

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
        .order('created_at');

    _shops = [for (final r in rows as List) Map<String, dynamic>.from(r as Map)];
    if (_shops.isEmpty) return null;
    final shop = pickShop(_shops, _shopId);
    _shopId = shop['id']?.toString();
    try {
      final loc = await client.rpc('seller_shop_location', params: {'p_shop_id': shop['id']});
      _location = loc is Map ? Map<String, dynamic>.from(loc) : null;
    } catch (_) {
      _location = null;
    }
    try {
      _categoryIds = await SellerProductsRepository(client)
          .shopCategoryIds(shop['id'].toString());
    } catch (_) {
      _categoryIds = const {};
    }
    try {
      final repo = SellerProductsRepository(client);
      final familyId = await repo.shopFamilyId(shop['id'].toString());
      _familyName = null;
      if (familyId != null) {
        final families = await repo.families();
        for (final f in families) {
          if (f['id'].toString() == familyId) _familyName = f['name']?.toString();
        }
      }
    } catch (_) {
      _familyName = null;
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
                    ? const Icon(Icons.check, color: AppColors.green)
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
        SnackBar(content: Text('Enregistrement impossible. ${friendlyError(error)}')),
      );
    }
  }

  /// Ouvre le choix de la famille et de son catalogue, et l'enregistre.
  Future<void> _editCategories(String shopId, {bool firstTime = false}) async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    final repo = SellerProductsRepository(client);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final families = await repo.families();
      final categories = await repo.categories();
      final mixes = await repo.familyMixes();
      final current = await repo.shopCategoryIds(shopId);
      final familyId = await repo.shopFamilyId(shopId);
      if (!mounted) return;
      final picked = await showShopFamilyPicker(
        context,
        families: families,
        categories: categories,
        mixes: mixes,
        currentFamilyId: familyId,
        initial: current,
        firstTime: firstTime,
      );
      if (picked == null) {
        if (firstTime) {
          messenger.showSnackBar(const SnackBar(
            content: Text('Choisissez la famille de votre boutique dans Ma boutique pour pouvoir publier.'),
          ));
        }
        return;
      }
      final kept =
          await repo.setShopFamily(shopId, picked.familyId, picked.categoryIds);
      if (!mounted) return;
      setState(() => _future = _load());
      messenger.showSnackBar(SnackBar(
        content: Text('Famille enregistrée : $kept types d’articles.'),
      ));
    } catch (error) {
      final code = '$error';
      messenger.showSnackBar(SnackBar(
        content: Text(code.contains('category_in_use')
            ? 'Un type d’article décoché a encore des articles : archivez-les d’abord.'
            : code.contains('category_not_in_family')
                ? 'Un type d’article coché n’est pas dans cette famille.'
                : 'Enregistrement impossible. ${friendlyError(error)}'),
      ));
    }
  }

  /// Envoie une photo choisie dans « shop-media », dossier de la boutique
  /// (`shops/<id>/…`, exigé par les règles du stockage). Renvoie son chemin.
  Future<String> _uploadPhoto(
      SupabaseClient client, String shopId, String kind, _PickedPhoto photo) async {
    final path =
        'shops/$shopId/$kind-${DateTime.now().microsecondsSinceEpoch}.${photo.extension}';
    try {
      await client.storage.from('shop-media').uploadBinary(
            path,
            photo.bytes,
            fileOptions: FileOptions(contentType: photo.mime, upsert: false),
          );
    } catch (_) {
      throw StateError(
          'Photo non envoyée. Vérifiez la connexion et réessayez.');
    }
    return path;
  }

  /// Supprime sans bruit une photo de la boutique qui ne sert plus.
  Future<void> _removePhoto(SupabaseClient client, String shopId, String? path) async {
    if (path == null || !path.startsWith('shops/$shopId/')) return;
    try {
      await client.storage.from('shop-media').remove([path]);
    } catch (_) {
      // Une photo oubliée dans le stockage ne gêne pas le vendeur.
    }
  }

  Future<void> _edit(Map<String, dynamic>? current) async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;

    // À la création, si l'envoi d'une photo échoue après la création de la
    // boutique, le nouvel essai modifie la boutique au lieu d'en recréer une.
    String? createdId;

    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ShopDialog(
        current: current,
        onSave: (form) async {
          final String shopId;
          if (current == null) {
            if (createdId == null) {
              final result = await client.rpc(
                'create_seller_shop',
                params: {
                  'p_name': form.name,
                  'p_description': form.description,
                  'p_phone': form.phone,
                  'p_address': form.address,
                  'p_logo_url': null,
                  'p_cover_url': null,
                },
              );
              if (result == null || '$result'.isEmpty) {
                throw StateError('Boutique non créée. Réessayez.');
              }
              createdId = '$result';
              _shopId = createdId;
            }
            shopId = createdId!;
          } else {
            shopId = current['id'].toString();
          }

          final oldLogo = current?['logo_url']?.toString();
          final oldCover = current?['cover_url']?.toString();
          final uploaded = <String>[];
          String? logo = form.logo.keptValue;
          String? cover = form.cover.keptValue;
          try {
            if (form.logo.picked != null) {
              logo = await _uploadPhoto(client, shopId, 'logo', form.logo.picked!);
              uploaded.add(logo);
            }
            if (form.cover.picked != null) {
              cover = await _uploadPhoto(client, shopId, 'cover', form.cover.picked!);
              uploaded.add(cover);
            }
            if (current != null || uploaded.isNotEmpty) {
              await client.rpc(
                'update_seller_shop',
                params: {
                  'p_shop_id': shopId,
                  'p_name': form.name,
                  'p_description': form.description,
                  'p_phone': form.phone,
                  'p_address': form.address,
                  'p_logo_url': logo,
                  'p_cover_url': cover,
                },
              );
            }
          } catch (_) {
            for (final path in uploaded) {
              await _removePhoto(client, shopId, path);
            }
            rethrow;
          }
          // Les anciennes photos remplacées ou retirées ne servent plus.
          if (current != null) {
            if (logo != oldLogo) await _removePhoto(client, shopId, oldLogo);
            if (cover != oldCover) await _removePhoto(client, shopId, oldCover);
          }
        },
      ),
    );

    if (!mounted) return;
    if (saved != true) {
      // Boutique créée mais photo non envoyée puis fenêtre fermée : on l'affiche.
      if (createdId != null) setState(() => _future = _load());
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Boutique enregistrée.')),
    );
    setState(() => _future = _load());
    // À l'ouverture, la boutique choisit tout de suite ce qu'elle vend.
    if (current == null && createdId != null) {
      await _editCategories(createdId!, firstTime: true);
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
                  'Chargement impossible. ${friendlyError(snapshot.error)}',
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
              if (_shops.length > 1) ...[
                DropdownButtonFormField<String>(
                  initialValue: _shopId,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Boutique',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (final s in _shops)
                      DropdownMenuItem(
                        value: s['id']?.toString(),
                        child: Text(
                          s['name']?.toString() ?? 'Boutique',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (id) {
                    if (id == null || id == _shopId) return;
                    setState(() {
                      _shopId = id;
                      _future = _load();
                    });
                  },
                ),
                const SizedBox(height: 12),
              ],
              Card(
                child: ListTile(
                  leading: ClipOval(
                    child: SizedBox(
                      width: 40,
                      height: 40,
                      child: ShopLogoImage(
                        raw: shop['logo_url']?.toString() ?? '',
                        width: 40,
                        height: 40,
                        fallback: const CircleAvatar(
                          child: Icon(Icons.storefront_outlined),
                        ),
                      ),
                    ),
                  ),
                  title: Text(shop['name']?.toString() ?? 'Boutique'),
                  subtitle: Text(
                    'Statut : ${_shopStatusLabels[shop['status']?.toString()] ?? 'Inconnu'}\n'
                    'Validation : ${_shopVerificationLabels[shop['verification_status']?.toString()] ?? 'Inconnue'}',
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
                  color: _location == null ? null : AppColors.green,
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
                leading: Icon(
                  Icons.category_outlined,
                  color: _categoryIds.isEmpty ? AppColors.warning : null,
                ),
                title: Text(_familyName == null || _categoryIds.isEmpty
                    ? 'Famille de produits : à choisir'
                    : 'Famille : $_familyName'),
                subtitle: Text(_familyName == null || _categoryIds.isEmpty
                    ? 'Une seule famille par boutique, avec tout son catalogue.'
                    : '${_categoryIds.length} types d’articles. Vous publiez seulement dans ceux-ci.'),
                trailing: const Icon(Icons.edit_outlined),
                onTap: () => _editCategories(shop['id'].toString(),
                    firstTime: _categoryIds.isEmpty || _familyName == null),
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

/// Photo choisie dans la galerie, prête à être envoyée.
class _PickedPhoto {
  const _PickedPhoto({required this.bytes, required this.mime, required this.extension});

  final Uint8List bytes;
  final String mime;
  final String extension;
}

/// Logo ou couverture : la photo déjà enregistrée, une nouvelle photo, ou rien.
class _PhotoChoice {
  const _PhotoChoice({this.current, this.picked, this.removed = false});

  /// Valeur enregistrée (chemin du stockage ou ancienne adresse web).
  final String? current;
  final _PickedPhoto? picked;
  final bool removed;

  /// Valeur à garder quand aucune nouvelle photo n'est envoyée.
  String? get keptValue => removed ? null : current;

  bool get changed => picked != null || (removed && current != null);
}

class _ShopForm {
  const _ShopForm({
    required this.name,
    required this.description,
    required this.phone,
    required this.address,
    required this.logo,
    required this.cover,
  });

  final String name;
  final String description;
  final String phone;
  final String address;
  final _PhotoChoice logo;
  final _PhotoChoice cover;
}

const _maxPhotoBytes = 5 * 1024 * 1024;

/// Lit la photo choisie et vérifie son format et sa taille.
Future<_PickedPhoto> _readPhoto(XFile file) async {
  const types = {'image/jpeg': 'jpg', 'image/png': 'png', 'image/webp': 'webp'};
  final reported = (file.mimeType ?? '').toLowerCase().trim();
  final ext = file.name.contains('.') ? file.name.split('.').last.toLowerCase() : '';
  final mime = types.containsKey(reported)
      ? reported
      : switch (ext) {
          'jpg' || 'jpeg' => 'image/jpeg',
          'png' => 'image/png',
          'webp' => 'image/webp',
          _ => '',
        };
  final extension = types[mime];
  if (extension == null) {
    throw StateError('Format non pris en charge. Choisissez une photo JPEG, PNG ou WebP.');
  }
  final bytes = await file.readAsBytes();
  if (bytes.isEmpty || bytes.length > _maxPhotoBytes) {
    throw StateError('La photo doit faire au maximum 5 Mo.');
  }
  return _PickedPhoto(bytes: bytes, mime: mime, extension: extension);
}

class _ShopDialog extends StatefulWidget {
  const _ShopDialog({this.current, required this.onSave});

  final Map<String, dynamic>? current;

  /// Enregistre la boutique ; lève une erreur en cas de refus.
  final Future<void> Function(_ShopForm form) onSave;

  @override
  State<_ShopDialog> createState() => _ShopDialogState();
}

class _ShopDialogState extends State<_ShopDialog> {
  late final TextEditingController _name;
  late final TextEditingController _description;
  late final TextEditingController _phone;
  late final TextEditingController _address;
  late _PhotoChoice _logo;
  late _PhotoChoice _cover;
  String? _nameError;
  String? _error;
  bool _busy = false;
  bool _picking = false;

  @override
  void initState() {
    super.initState();
    final c = widget.current;
    _name = TextEditingController(text: c?['name']?.toString() ?? '');
    _description =
        TextEditingController(text: c?['description']?.toString() ?? '');
    _phone = TextEditingController(text: c?['phone']?.toString() ?? '');
    _address = TextEditingController(text: c?['address']?.toString() ?? '');
    String? stored(String key) {
      final v = c?[key]?.toString().trim() ?? '';
      return v.isEmpty ? null : v;
    }

    _logo = _PhotoChoice(current: stored('logo_url'));
    _cover = _PhotoChoice(current: stored('cover_url'));
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _phone.dispose();
    _address.dispose();
    super.dispose();
  }

  bool get _sendsBackToReview {
    final c = widget.current;
    if (c == null) return false;
    return _logo.changed ||
        _cover.changed ||
        _name.text.trim() != (c['name']?.toString() ?? '').trim();
  }

  Future<void> _pick({required bool logo}) async {
    if (_busy || _picking) return;
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final file = await pickImageSafely(
        source: ImageSource.gallery,
        maxWidth: logo ? 800 : 1600,
        imageQuality: 85,
      );
      if (file == null) return;
      final photo = await _readPhoto(file);
      if (!mounted) return;
      setState(() {
        if (logo) {
          _logo = _PhotoChoice(current: _logo.current, picked: photo);
        } else {
          _cover = _PhotoChoice(current: _cover.current, picked: photo);
        }
      });
    } on StateError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error =
            'Photo non ouverte. Autorisez l’accès aux photos puis réessayez.');
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _remove({required bool logo}) {
    setState(() {
      if (logo) {
        _logo = _PhotoChoice(current: _logo.current, removed: true);
      } else {
        _cover = _PhotoChoice(current: _cover.current, removed: true);
      }
    });
  }

  Future<void> _save() async {
    if (_busy) return;
    final name = _name.text.trim();
    if (name.length < 2) {
      setState(() => _nameError = 'Le nom doit contenir au moins 2 caractères.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSave(_ShopForm(
        name: name,
        description: _description.text.trim(),
        phone: _phone.text.trim(),
        address: _address.text.trim(),
        logo: _logo,
        cover: _cover,
      ));
      if (!mounted) return;
      Navigator.pop(context, true);
    } on StateError catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Enregistrement refusé. ${friendlyError(e)}';
      });
    }
  }

  Widget _photoRow({required bool logo}) {
    final choice = logo ? _logo : _cover;
    final size = logo ? const Size(64, 64) : const Size(112, 64);
    final placeholder = Container(
      width: size.width,
      height: size.height,
      color: Colors.black12,
      alignment: Alignment.center,
      child: Icon(logo ? Icons.storefront_outlined : Icons.image_outlined,
          color: Colors.black45),
    );
    final Widget preview;
    if (choice.picked != null) {
      preview = Image.memory(choice.picked!.bytes,
          width: size.width, height: size.height, fit: BoxFit.cover);
    } else if (choice.keptValue != null) {
      preview = ShopLogoImage(
        raw: choice.keptValue!,
        width: size.width,
        height: size.height,
        fallback: placeholder,
      );
    } else {
      preview = placeholder;
    }
    final hasPhoto = choice.picked != null || choice.keptValue != null;
    return Row(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(logo ? 32 : 8),
          child: SizedBox(width: size.width, height: size.height, child: preview),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(logo ? 'Logo' : 'Photo de couverture',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              Wrap(
                spacing: 4,
                children: [
                  TextButton.icon(
                    onPressed: _busy || _picking ? null : () => _pick(logo: logo),
                    icon: const Icon(Icons.photo_library_outlined, size: 18),
                    label: Text(hasPhoto ? 'Changer' : 'Choisir une photo'),
                  ),
                  if (hasPhoto)
                    TextButton(
                      onPressed: _busy || _picking ? null : () => _remove(logo: logo),
                      child: const Text('Retirer'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        widget.current == null ? 'Créer ma boutique' : 'Modifier ma boutique',
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _name,
              enabled: !_busy,
              textCapitalization: TextCapitalization.words,
              onChanged: (_) {
                setState(() => _nameError = null);
              },
              decoration: InputDecoration(
                labelText: 'Nom unique de la boutique',
                errorText: _nameError,
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _description,
              enabled: !_busy,
              maxLines: 3,
              decoration: const InputDecoration(labelText: 'Description'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _phone,
              enabled: !_busy,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: 'Téléphone'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _address,
              enabled: !_busy,
              decoration: const InputDecoration(labelText: 'Adresse'),
            ),
            const SizedBox(height: 12),
            _photoRow(logo: true),
            const SizedBox(height: 8),
            _photoRow(logo: false),
            if (_picking)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: LinearProgressIndicator(),
              ),
            if (_sendsBackToReview)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text(
                  'Nouveau nom ou nouvelle photo : la boutique repasse en '
                  'vérification par l’équipe après l’enregistrement.',
                  style: TextStyle(color: AppColors.warning),
                ),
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
          onPressed: _busy || _picking ? null : _save,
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
