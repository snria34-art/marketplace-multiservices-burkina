import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/location/device_location_service.dart';
import '../../../core/providers/repository_providers.dart';
import '../../../core/theme/app_colors.dart';
import '../data/seller_products_repository.dart';
import 'widgets/shop_family_picker.dart';
import '../../../core/format/error_text.dart';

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
      await repo.setShopFamily(shopId, picked.familyId, picked.categoryIds);
      if (!mounted) return;
      setState(() => _future = _load());
      messenger.showSnackBar(SnackBar(
        content: Text('Famille enregistrée : ${picked.categoryIds.length} types d’articles.'),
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

  Future<void> _edit(Map<String, dynamic>? current) async {
    final form = await showDialog<_ShopForm>(
      context: context,
      builder: (_) => _ShopDialog(current: current),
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
        const SnackBar(content: Text('Boutique enregistrée.')),
      );
      setState(() => _future = _load());
      // À l'ouverture, la boutique choisit tout de suite ce qu'elle vend.
      if (current == null && result != null && '$result'.isNotEmpty) {
        _shopId = '$result';
        await _editCategories('$result', firstTime: true);
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Enregistrement refusé. ${friendlyError(error)}')),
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
                  leading: const CircleAvatar(
                    child: Icon(Icons.storefront_outlined),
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
  const _ShopDialog({this.current});

  final Map<String, dynamic>? current;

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
  String? _nameError;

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
              onChanged: (_) {
                if (_nameError != null) setState(() => _nameError = null);
              },
              decoration: InputDecoration(
                labelText: 'Nom unique de la boutique',
                errorText: _nameError,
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
            TextField(
              controller: _logo,
              decoration: const InputDecoration(labelText: 'URL du logo'),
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
            if (name.length < 2) {
              setState(() => _nameError = 'Le nom doit contenir au moins 2 caractères.');
              return;
            }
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
