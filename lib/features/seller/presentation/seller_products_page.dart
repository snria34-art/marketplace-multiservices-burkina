import '../../catalog/presentation/widgets/product_grid.dart';
import '../../catalog/presentation/product_qr_sheet.dart';
import 'widgets/shop_categories_picker.dart';
import 'widgets/stock_adjust_sheet.dart';
import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/format/weight_text.dart';
import '../../../core/providers/repository_providers.dart';
import '../../../core/security/personal_code.dart';
import '../data/seller_products_repository.dart';
import 'seller_variants_page.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/format/fcfa_text.dart';
import '../../../core/format/error_text.dart';
import '../../../core/format/input_parse.dart';
import '../../../core/media/safe_media_picker.dart';

final sellerProductsRepositoryProvider =
    Provider<SellerProductsRepository?>((ref) {
  final client = ref.watch(supabaseProvider);
  return client == null ? null : SellerProductsRepository(client);
});

class SellerProductsPage extends ConsumerStatefulWidget {
  const SellerProductsPage({super.key});

  @override
  ConsumerState<SellerProductsPage> createState() =>
      _SellerProductsPageState();
}

class _SellerProductsPageState
    extends ConsumerState<SellerProductsPage> {
  late Future<List<Map<String, dynamic>>> _future;
  late Future<List<Map<String, dynamic>>> _shopsFuture;

  @override
  void initState() {
    super.initState();
    _future = _loadProducts();
    _shopsFuture = _loadShops();
  }

  Future<List<Map<String, dynamic>>> _loadProducts() {
    return ref.read(sellerProductsRepositoryProvider)?.products() ??
        Future.value(const []);
  }

  Future<List<Map<String, dynamic>>> _loadShops() {
    return ref.read(sellerProductsRepositoryProvider)?.shops() ??
        Future.value(const []);
  }

  Future<void> _create() async {
    final repo = ref.read(sellerProductsRepositoryProvider);
    if (repo == null) return;

    late final List<Map<String, dynamic>> shops;
    late final List<Map<String, dynamic>> categories;
    final shopCategories = <String, Set<String>>{};
    try {
      shops = await _shopsFuture;
      categories = await repo.categories();
      for (final shop in shops) {
        final id = shop['id'].toString();
        shopCategories[id] = await repo.usableCategoryIds(id, categories);
      }
    } catch (_) {
      _show('Impossible de charger les boutiques et catégories. Réessayez.');
      return;
    }

    if (!mounted) return;

    if (shops.isEmpty) {
      _show('Aucune boutique disponible pour ce compte.');
      return;
    }

    if (shopCategories.values.every((ids) => ids.isEmpty)) {
      _show('Choisissez d’abord la famille de votre boutique : Ma boutique › Famille de produits.');
      return;
    }

    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _NewProductDialog(
        shops: shops,
        categories: categories,
        shopCategories: shopCategories,
      ),
    );

    if (!mounted || result == null) return;

    String? createdProductId;
    try {
      final id = await repo.createProduct(
        shopId: result['shop_id'].toString(),
        name: result['name'].toString(),
        price: num.tryParse(result['price'].toString()) ?? 0,
        categoryId: result['category_id']?.toString(),
        description: result['description']?.toString(),
        initialStock:
            int.tryParse(result['initial_stock'].toString()) ?? 0,
        isExpirable: result['is_expirable'] == true,
        expiryDate: result['expiry_date'] as DateTime?,
        weightGrams: result['weight_grams'] as int?,
      );
      createdProductId = id;
      if (id.trim().isEmpty || id.toLowerCase() == 'null') {
        throw StateError('Identifiant du produit invalide.');
      }

      if (!mounted) return;

      var submissionMessage = 'Produit créé en brouillon : ajoutez au moins une photo.';
      final productPhotos = await pickMultiImageSafely(
        limit: 5,
        imageQuality: 75,
        maxWidth: 1600,
      );
      if (!mounted) return;
      if (productPhotos.isNotEmpty) {
        for (final photo in productPhotos) {
          await repo.uploadProductImage(
            productId: id,
            file: photo,
            imageRole: 'PRODUCT',
          );
        }
        if (!mounted) return;
        final addPackaging = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Photo de l’emballage'),
            content: const Text('Ajoutez une photo de la boîte, du sachet ou de l’étiquette si le produit en possède un.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Pas maintenant'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Ajouter'),
              ),
            ],
          ),
        );
        if (!mounted) return;
        if (addPackaging == true) {
          final packaging = await pickImageSafely(
            source: ImageSource.gallery,
            imageQuality: 75,
            maxWidth: 1600,
          );
          if (!mounted) return;
          if (packaging != null) {
            await repo.uploadProductImage(
              productId: id,
              file: packaging,
              imageRole: 'PACKAGING',
            );
          }
        }
        await repo.submitForReview(id);
        submissionMessage = 'Photos enregistrées. Annonce envoyée en attente de validation.';
        try {
          await repo.analyzeProduct(id);
          submissionMessage += ' Analyse IA terminée.';
        } catch (_) {
          submissionMessage += ' Analyse IA non disponible pour le moment; l’annonce reste en attente.';
        }
      }

      if (!mounted) return;
      setState(() => _future = _loadProducts());
      _show(submissionMessage);
    } catch (error) {
      final code = error.toString();
      final message = createdProductId == null
          ? code.contains('category_not_allowed_for_shop')
              ? 'Cette catégorie n’est pas dans la famille de votre boutique.'
              : code.contains('weight_required') || code.contains('weight_invalid')
                  ? 'Indiquez le poids exact de l’article.'
                  : 'Création impossible. Vérifiez les informations et réessayez.'
          : 'Produit créé en brouillon, mais les photos ou la validation ont échoué. Ne recréez pas ce produit : réessayez d’ajouter les photos depuis la liste.';
      _show(message);
    }
  }

  Future<void> _editGroupOffer(Map<String, dynamic> product) async {
    final repo = ref.read(sellerProductsRepositoryProvider);
    if (repo == null) return;
    final result = await showDialog<_GroupOfferResult>(
      context: context,
      builder: (_) => _GroupOfferDialog(product: product),
    );
    if (!mounted || result == null) return;

    final ok = await confirmWithPersonalCode(
      context,
      ref,
      reason: 'Modifier le prix d’achat groupé',
    );
    if (!mounted || !ok) return;

    try {
      await repo.setGroupOffer(
        productId: product['id'].toString(),
        groupPrice: result.price,
        groupTarget: result.target,
      );
      if (!mounted) return;
      _show(result.price == null
          ? 'Achat groupé désactivé pour ce produit.'
          : 'Achat groupé enregistré.');
      setState(() => _future = _loadProducts());
    } catch (error) {
      if (!mounted) return;
      final text = error.toString();
      _show(text.contains('products_group_offer_valid')
          ? 'Le prix groupé doit être inférieur au prix normal.'
          : friendlyError(error));
    }
  }

  Future<void> _stockMovements(Map<String, dynamic> product) async {
    final repo = ref.read(sellerProductsRepositoryProvider);
    var variants = <Map<String, dynamic>>[];
    if (repo != null) {
      try {
        final data = await repo.variants(product['id'].toString());
        variants = (data['variants'] as List? ?? const [])
            .whereType<Map>()
            .map((v) => {
                  'id': v['id'],
                  'name': v['name'],
                  'available': ((v['stock'] as num?) ?? 0) - ((v['reserved'] as num?) ?? 0),
                })
            .toList();
      } catch (_) {}
    }
    if (!mounted) return;
    final changed = await showStockAdjustSheet(
      context,
      productId: product['id'].toString(),
      productName: product['name']?.toString() ?? 'Produit',
      variants: variants,
      threshold: (product['low_stock_threshold'] as num?)?.toInt(),
    );
    if (changed && mounted) setState(() => _future = _loadProducts());
  }

  Future<void> _editStock(Map<String, dynamic> product) async {
    final repo = ref.read(sellerProductsRepositoryProvider);
    if (repo == null) return;

    try {
      final variants = await repo.variantInventory(product['id'].toString());
      if (!mounted) return;
      if (variants.isNotEmpty) {
        await _showVariantInventoryDialog(variants);
        return;
      }
    } catch (_) {
      // Do not fall back to parent stock when the variant read failed:
      // the app cannot safely determine which stock model this product uses.
      _show('Impossible de charger les stocks par variante. Réessayez ; aucun stock n’a été modifié.');
      return;
    }

    final rawInventory = product['inventory'];
    final inventory = rawInventory is Map
        ? Map<String, dynamic>.from(rawInventory)
        : const <String, dynamic>{};

    final controller = TextEditingController(
      text: inventory['quantity']?.toString() ?? '0',
    );

    final value = await showDialog<int>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Modifier le stock'),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Quantité totale',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () {
              final quantity = int.tryParse(controller.text.trim());
              if (quantity != null && quantity >= 0) {
                Navigator.pop(context, quantity);
              }
            },
            child: const Text('Enregistrer'),
          ),
        ],
      ),
    );

    controller.dispose();

    if (!mounted || value == null) return;

    try {
      await repo.setStock(
        productId: product['id'].toString(),
        quantity: value,
      );

      if (!mounted) return;
      setState(() => _future = _loadProducts());
    } catch (error) {
      final rawError = error.toString();
      final message = rawError.contains('use_variant_stock_editor')
          ? 'Ce produit utilise un stock par variante. Rechargez les variantes ; le stock parent n’a pas été modifié.'
          : rawError.contains('stock_below_reserved')
              ? 'Le stock ne peut pas être inférieur à la quantité déjà réservée.'
              : 'Stock non modifié. Vérifiez la quantité et réessayez.';
      _show(message);
    }
  }

  Future<void> _showVariantInventoryDialog(
    List<Map<String, dynamic>> variants,
  ) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Stocks par variante'),
        content: SizedBox(
          width: 420,
          child: ListView.separated(
            shrinkWrap: true,
            itemCount: variants.length,
            separatorBuilder: (_, _) => const Divider(),
            itemBuilder: (_, index) {
              final variant = variants[index];
              final quantity = int.tryParse(
                    variant['quantity']?.toString() ?? '',
                  ) ??
                  0;
              final reserved = int.tryParse(
                    variant['reserved_quantity']?.toString() ?? '',
                  ) ??
                  0;
              final available = quantity - reserved;
              return ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(variant['name']?.toString() ?? 'Variante'),
                subtitle: Text(
                  'Total : $quantity • Réservé : $reserved • Disponible : $available',
                ),
                trailing: IconButton(
                  tooltip: 'Modifier ce stock',
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () => _setVariantStock(variant, dialogContext),
                ),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Fermer'),
          ),
        ],
      ),
    );
  }

  Future<void> _setVariantStock(Map<String, dynamic> variant, BuildContext listContext) async {
    final controller = TextEditingController(
      text: variant['quantity']?.toString() ?? '0',
    );
    final quantity = await showDialog<int>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          'Stock : ${variant['name']?.toString() ?? 'variante'}',
        ),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Quantité totale',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () {
              final parsed = int.tryParse(controller.text.trim());
              if (parsed != null && parsed >= 0 && parsed <= 1000000) {
                Navigator.pop(dialogContext, parsed);
              }
            },
            child: const Text('Enregistrer'),
          ),
        ],
      ),
    );
    controller.dispose();

    if (!mounted || quantity == null) return;
    final repo = ref.read(sellerProductsRepositoryProvider);
    if (repo == null) return;

    try {
      await repo.setVariantStock(
        variantId: variant['variant_id'].toString(),
        quantity: quantity,
      );
      if (!mounted) return;
      _show('Stock de la variante mis à jour.');
      // Ferme la liste des variantes (si encore ouverte) pour la rouvrir à jour,
      // sans jamais fermer la page des produits.
      if (listContext.mounted) Navigator.of(listContext).pop();
      setState(() => _future = _loadProducts());
    } catch (error) {
      final message = error.toString().contains('stock_below_reserved')
          ? 'Le stock ne peut pas être inférieur à la quantité réservée.'
          : error.toString().contains('variant_not_owned') ||
                  error.toString().contains('product_not_owned')
              ? 'Vous ne pouvez pas modifier le stock de cette variante.'
              : 'Stock non modifié. Vérifiez la quantité et réessayez.';
      _show(message);
    }
  }

  Future<void> _addPhotosForProduct(String productId) async {
    final repo = ref.read(sellerProductsRepositoryProvider);
    if (repo == null) return;
    try {
      final photos = await pickMultiImageSafely(
        limit: 5,
        imageQuality: 75,
        maxWidth: 1600,
      );
      if (!mounted || photos.isEmpty) return;
      for (final photo in photos) {
        await repo.uploadProductImage(
          productId: productId,
          file: photo,
          imageRole: 'PRODUCT',
        );
      }
      if (!mounted) return;
      final addPackaging = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Photo de l’emballage'),
          content: const Text('Ajoutez aussi une photo de la boîte, du sachet ou de l’étiquette si elle existe.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Pas maintenant'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Ajouter'),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (addPackaging == true) {
        final packaging = await pickImageSafely(
          source: ImageSource.gallery,
          imageQuality: 75,
          maxWidth: 1600,
        );
        if (!mounted) return;
        if (packaging != null) {
          await repo.uploadProductImage(
            productId: productId,
            file: packaging,
            imageRole: 'PACKAGING',
          );
        }
      }
      await repo.submitForReview(productId);
      var message = 'Photos enregistrées. Annonce envoyée en validation.';
      try {
        await repo.analyzeProduct(productId);
        message += ' Analyse IA terminée.';
      } catch (_) {
        message += ' Analyse IA en attente de configuration.';
      }
      if (!mounted) return;
      setState(() => _future = _loadProducts());
      _show(message);
    } catch (error) {
      if ('$error'.contains('weight_required')) {
        _show('Indiquez d’abord le poids de l’article (bouton Poids), puis réessayez.');
        return;
      }
      _show('Ajout des photos impossible. Vérifiez le format et la taille des images, puis réessayez.');
    }
  }

  Future<void> _editWeight(Map<String, dynamic> product) async {
    final repo = ref.read(sellerProductsRepositoryProvider);
    if (repo == null) return;
    final grams = await showDialog<int>(
      context: context,
      builder: (_) => _WeightDialog(
        initialGrams: int.tryParse('${product['weight_grams']}'),
      ),
    );
    if (grams == null || !mounted) return;
    try {
      await repo.setProductWeight(product['id'].toString(), grams);
      if (!mounted) return;
      setState(() => _future = _loadProducts());
      _show('Poids enregistré : ${formatWeight(grams)}.');
    } catch (_) {
      _show('Enregistrement du poids impossible. Réessayez.');
    }
  }

  Future<void> _editProduct(Map<String, dynamic> product) async {
    final repo = ref.read(sellerProductsRepositoryProvider);
    if (repo == null) return;
    final result = await showDialog<_EditProductResult>(
      context: context,
      builder: (_) => _EditProductDialog(product: product),
    );
    if (!mounted || result == null) return;

    final oldPrice = num.tryParse('${product['price']}');
    if (oldPrice != result.price) {
      final ok = await confirmWithPersonalCode(
        context,
        ref,
        reason: 'Modifier le prix de l’article',
      );
      if (!mounted || !ok) return;
    }

    try {
      final status = await repo.updateProduct(
        productId: product['id'].toString(),
        name: result.name,
        description: result.description,
        price: result.price,
      );
      if (status == 'PENDING_REVIEW') await _analyzeQuietly(repo, product);
      if (!mounted) return;
      setState(() => _future = _loadProducts());
      _show(status == 'PENDING_REVIEW' &&
              product['status']?.toString() != 'PENDING_REVIEW'
          ? 'Article modifié. Il est en attente de validation par l’équipe avant d’être de nouveau visible.'
          : 'Article modifié.');
    } catch (error) {
      _show(sellerProductError(error));
    }
  }

  /// Relance l'analyse IA d'un article renvoyé en validation (comme à la
  /// soumission d'un nouvel article). Sans réponse, l'équipe valide quand même.
  Future<void> _analyzeQuietly(
    SellerProductsRepository repo,
    Map<String, dynamic> product,
  ) async {
    try {
      await repo.analyzeProduct(product['id'].toString());
    } catch (_) {
      // L'annonce reste en attente de validation par l'équipe.
    }
  }

  Future<void> _toggleSale(Map<String, dynamic> product) async {
    final repo = ref.read(sellerProductsRepositoryProvider);
    if (repo == null) return;
    final onSale = product['status']?.toString() == 'ACTIVE';

    if (onSale) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Retirer de la vente'),
          content: Text(
            '« ${product['name'] ?? 'Cet article'} » ne sera plus visible par les clients. '
            'Vous pourrez le remettre en vente quand vous voulez.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Annuler'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Retirer'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
    }

    try {
      final status = await repo.setProductOnSale(
        productId: product['id'].toString(),
        onSale: !onSale,
      );
      if (status == 'PENDING_REVIEW') await _analyzeQuietly(repo, product);
      if (!mounted) return;
      setState(() => _future = _loadProducts());
      _show(switch (status) {
        'INACTIVE' => 'Article retiré de la vente.',
        'PENDING_REVIEW' =>
          'Article envoyé en validation : il sera remis en vente après l’accord de l’équipe.',
        _ => 'Article remis en vente.',
      });
    } catch (error) {
      _show(sellerProductError(error));
    }
  }

  /// Archiver : l'article n'est plus visible des clients ; on peut le remettre
  /// en vente plus tard.
  Future<void> _archive(Map<String, dynamic> product,
      {bool askFirst = true}) async {
    final repo = ref.read(sellerProductsRepositoryProvider);
    if (repo == null) return;
    if (askFirst) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Archiver l’article'),
          content: Text(
            '« ${product['name'] ?? 'Cet article'} » ne sera plus visible par les clients '
            'et ne pourra plus être modifié. Vous pourrez le remettre en vente plus tard.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Annuler'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Archiver'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
    }
    try {
      await repo.archiveProduct(
        productId: product['id'].toString(),
        archived: true,
      );
      if (!mounted) return;
      setState(() => _future = _loadProducts());
      _show('Article archivé.');
    } catch (error) {
      _show(sellerProductError(error));
    }
  }

  /// Sortir des archives : un article qui était en vente y revient.
  Future<void> _unarchive(Map<String, dynamic> product) async {
    final repo = ref.read(sellerProductsRepositoryProvider);
    if (repo == null) return;
    try {
      final status = await repo.archiveProduct(
        productId: product['id'].toString(),
        archived: false,
      );
      if (status == 'PENDING_REVIEW') await _analyzeQuietly(repo, product);
      if (!mounted) return;
      setState(() => _future = _loadProducts());
      _show(switch (status) {
        'ACTIVE' => 'Article remis en vente.',
        'PENDING_REVIEW' =>
          'Article envoyé en validation : il sera remis en vente après l’accord de l’équipe.',
        'INACTIVE' =>
          'Article sorti des archives. Il reste retiré de la vente (date d’expiration dépassée ou décision de l’équipe).',
        'DRAFT' =>
          'Article sorti des archives : il est en brouillon. Ajoutez des photos pour le soumettre.',
        _ => 'Article sorti des archives.',
      });
    } catch (error) {
      _show('$error'.contains('category_not_allowed_for_shop')
          ? 'Sa catégorie n’est pas dans la famille de votre boutique : touchez '
              '« Catégorie » pour en choisir une, puis remettez-le en vente.'
          : sellerProductError(error));
    }
  }

  /// Supprimer : seulement un article jamais commandé. Sinon, proposer
  /// d'archiver.
  Future<void> _delete(Map<String, dynamic> product) async {
    final repo = ref.read(sellerProductsRepositoryProvider);
    if (repo == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Supprimer l’article'),
        content: Text(
          '« ${product['name'] ?? 'Cet article'} » et ses photos seront supprimés '
          'définitivement. Cette action ne peut pas être annulée.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogContext).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;

    try {
      await repo.deleteProduct(product['id'].toString());
      if (!mounted) return;
      setState(() => _future = _loadProducts());
      _show('Article supprimé.');
    } catch (error) {
      if (!mounted) return;
      final text = '$error';
      final keep = text.contains('product_has_orders') ||
          text.contains('product_has_history') ||
          text.contains('product_in_menu');
      if (!keep) {
        _show(sellerProductError(error));
        return;
      }
      final archived = product['status']?.toString() == 'ARCHIVED';
      final archive = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Suppression impossible'),
          content: Text(
            archived
                ? '${sellerProductError(error)} Il reste archivé : les clients ne le voient plus.'
                : '${sellerProductError(error)} Vous pouvez l’archiver : '
                    'les clients ne le verront plus.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(archived ? 'OK' : 'Annuler'),
            ),
            if (!archived)
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Archiver'),
              ),
          ],
        ),
      );
      if (!mounted || archive != true) return;
      await _archive(product, askFirst: false);
    }
  }

  /// Catégorie et date d'expiration d'un article existant.
  Future<void> _editDetails(Map<String, dynamic> product) async {
    final repo = ref.read(sellerProductsRepositoryProvider);
    if (repo == null) return;
    final shopId = product['shop_id']?.toString() ?? '';

    late final List<Map<String, dynamic>> allowed;
    try {
      final categories = await repo.categories();
      final ids = await repo.usableCategoryIds(shopId, categories);
      // La catégorie actuelle reste affichée, même ancienne et hors famille :
      // le vendeur peut changer la date sans déplacer l'article.
      final current = product['category_id']?.toString();
      allowed = categories
          .where((c) =>
              ids.contains(c['id'].toString()) || c['id'].toString() == current)
          .toList();
    } catch (error) {
      _show(sellerProductError(error));
      return;
    }
    if (!mounted) return;
    if (allowed.isEmpty) {
      _show('Choisissez d’abord la famille de votre boutique : Ma boutique › Famille de produits.');
      return;
    }

    final status = await showDialog<String>(
      context: context,
      builder: (_) => _ProductDetailsDialog(
        product: product,
        categories: allowed,
        onSave: (details) async {
          String? newStatus;
          if (details.categoryChanged) {
            newStatus = await repo.setProductCategory(
              productId: product['id'].toString(),
              categoryId: details.categoryId,
              weightGrams: details.weightGrams,
            );
          }
          if (details.expiryChanged) {
            await repo.setProductExpiry(
              productId: product['id'].toString(),
              isExpirable: details.isExpirable,
              expiryDate: details.expiryDate,
            );
          }
          return newStatus ?? product['status']?.toString() ?? '';
        },
      ),
    );
    if (!mounted || status == null) return;
    if (status == 'PENDING_REVIEW' &&
        product['status']?.toString() != 'PENDING_REVIEW') {
      await _analyzeQuietly(repo, product);
    }
    if (!mounted) return;
    setState(() => _future = _loadProducts());
    _show(status == 'PENDING_REVIEW' &&
            product['status']?.toString() != 'PENDING_REVIEW'
        ? 'Article modifié. Il est en attente de validation par l’équipe avant d’être de nouveau visible.'
        : status == 'ARCHIVED'
            ? 'Catégorie changée. Vous pouvez remettre l’article en vente.'
            : 'Article modifié.');
  }

  void _show(String text) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Produits vendeur'),
        actions: [
          IconButton(
            onPressed: _create,
            tooltip: 'Ajouter un produit',
            icon: const Icon(Icons.add_box_outlined),
          ),
          IconButton(
            onPressed: () => setState(() => _future = _loadProducts()),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }

          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'Impossible de charger vos produits. Réessayez.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: () => setState(() => _future = _loadProducts()),
                      icon: const Icon(Icons.refresh),
                      label: const Text('Réessayer'),
                    ),
                  ],
                ),
              ),
            );
          }

          final products =
              snapshot.data ?? const <Map<String, dynamic>>[];

          if (products.isEmpty) {
            return const Center(
              child: Text('Aucun produit pour vos boutiques.'),
            );
          }

          return RefreshIndicator(
            onRefresh: () async {
              setState(() => _future = _loadProducts());
              await _future;
            },
            child: ListView.separated(
              padding: const EdgeInsets.all(12),
              itemCount: products.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (_, index) {
                final product = products[index];
                final inventory = product['inventory'] is Map
                    ? Map<String, dynamic>.from(product['inventory'] as Map)
                    : const <String, dynamic>{};
                final shop = product['shops'] is Map
                    ? Map<String, dynamic>.from(product['shops'] as Map)
                    : const <String, dynamic>{};

                // Les actions passent sous l'article : à côté, elles écrasaient
                // le nom et la description sur un téléphone.
                return Card(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  ListTile(
                    // La photo de l'article, comme le voit le client.
                    leading: ProductThumb(
                      key: ValueKey('thumb-${product['id']}'),
                      productId: product['id']?.toString(),
                      imagePath: firstProductImagePath(product),
                      fallback: Icons.inventory_2_outlined,
                    ),
                    title: Text(
                      product['name']?.toString() ?? 'Produit',
                    ),
                    subtitle: Text(
                      '${shop['name']?.toString() ?? 'Boutique'}\nStatut : ${sellerProductStatusLabel(product['status'])} • Poids : ${formatWeight(product['weight_grams'])}\nStock : ${inventory['quantity']?.toString() ?? '0'} • Réservé : ${inventory['reserved_quantity']?.toString() ??
                              '0'}',
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                    child: Wrap(
                      spacing: 2,
                      children: product['status']?.toString() == 'ARCHIVED'
                          ? [
                              // Article archivé : le remettre en vente, le
                              // supprimer, ou changer sa catégorie (pour le
                              // ramener dans la famille de la boutique).
                              TextButton.icon(
                                onPressed: () => _editDetails(product),
                                icon: const Icon(Icons.category_outlined),
                                label: const Text('Catégorie'),
                              ),
                              TextButton.icon(
                                onPressed: () => _unarchive(product),
                                icon: const Icon(Icons.unarchive_outlined),
                                label: const Text('Remettre en vente'),
                              ),
                              TextButton.icon(
                                onPressed: () => _delete(product),
                                icon: const Icon(Icons.delete_outline),
                                label: const Text('Supprimer'),
                              ),
                            ]
                          : [
                        IconButton(
                          key: ValueKey('product-qr-${product['id']}'),
                          onPressed: () => showProductQrSheet(
                            context,
                            productId: product['id'].toString(),
                            name: product['name']?.toString(),
                            price: product['price'],
                            shopName: shop['name']?.toString(),
                            status: product['status']?.toString(),
                          ),
                          icon: const Icon(Icons.qr_code_2),
                          tooltip: 'Code QR de l’article',
                        ),
                        if (product['status']?.toString() != 'ACTIVE')
                          IconButton(
                            onPressed: () => _addPhotosForProduct(product['id'].toString()),
                            icon: const Icon(Icons.add_a_photo_outlined),
                            tooltip: 'Ajouter des photos et soumettre',
                          ),
                        IconButton(
                          onPressed: () => _editProduct(product),
                          icon: const Icon(Icons.edit_note),
                          tooltip: 'Modifier (nom, prix, description)',
                        ),
                        if (product['status']?.toString() == 'ACTIVE' ||
                            product['status']?.toString() == 'INACTIVE')
                          IconButton(
                            onPressed: () => _toggleSale(product),
                            icon: Icon(
                              product['status']?.toString() == 'ACTIVE'
                                  ? Icons.visibility_off_outlined
                                  : Icons.storefront_outlined,
                            ),
                            tooltip: product['status']?.toString() == 'ACTIVE'
                                ? 'Retirer de la vente'
                                : 'Remettre en vente',
                          ),
                        IconButton(
                          onPressed: () => _editWeight(product),
                          icon: const Icon(Icons.scale_outlined),
                          tooltip: 'Poids',
                        ),
                        IconButton(
                          onPressed: () => _editStock(product),
                          icon: const Icon(Icons.edit_outlined),
                          tooltip: 'Modifier le stock',
                        ),
                        IconButton(
                          onPressed: () => _stockMovements(product),
                          icon: const Icon(Icons.swap_vert),
                          tooltip: 'Mouvements de stock et alerte',
                        ),
                        IconButton(
                          onPressed: () => _editGroupOffer(product),
                          icon: Icon(
                            Icons.groups_outlined,
                            color: product['group_price'] == null
                                ? null
                                : AppColors.red,
                          ),
                          tooltip: 'Achat groupé',
                        ),
                        IconButton(
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => SellerVariantsPage(
                                productId: product['id'].toString(),
                                productName: product['name']?.toString() ?? 'Produit',
                                basePrice: num.tryParse('${product['price']}') ?? 0,
                              ),
                            ),
                          ),
                          icon: const Icon(Icons.inventory_2_outlined),
                          tooltip: 'Conditionnements et prix de gros',
                        ),
                        IconButton(
                          onPressed: () => _editDetails(product),
                          icon: const Icon(Icons.category_outlined),
                          tooltip: 'Catégorie et date d’expiration',
                        ),
                        IconButton(
                          onPressed: () => _archive(product),
                          icon: const Icon(Icons.archive_outlined),
                          tooltip: 'Archiver',
                        ),
                        IconButton(
                          onPressed: () => _delete(product),
                          icon: const Icon(Icons.delete_outline),
                          tooltip: 'Supprimer',
                        ),
                      ],
                    ),
                  ),
                    ],
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}

class _NewProductDialog extends StatefulWidget {
  const _NewProductDialog({
    required this.shops,
    required this.categories,
    required this.shopCategories,
  });

  final List<Map<String, dynamic>> shops;
  final List<Map<String, dynamic>> categories;

  /// Catégories choisies par chaque boutique.
  final Map<String, Set<String>> shopCategories;

  @override
  State<_NewProductDialog> createState() => _NewProductDialogState();
}

class _NewProductDialogState extends State<_NewProductDialog> {
  final _name = TextEditingController();
  final _price = TextEditingController();
  final _stock = TextEditingController(text: '0');
  final _description = TextEditingController();
  final _weight = TextEditingController();

  late String _shopId;
  String? _categoryId;
  bool _expirable = false;
  DateTime? _expiryDate;
  bool _kilos = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final withCategories = widget.shops.where((s) =>
        (widget.shopCategories[s['id'].toString()] ?? const {}).isNotEmpty);
    _shopId = (withCategories.isNotEmpty ? withCategories.first : widget.shops.first)['id']
        .toString();
  }

  /// Catégories de la boutique choisie.
  List<Map<String, dynamic>> get _allowed {
    final ids = widget.shopCategories[_shopId] ?? const <String>{};
    return widget.categories.where((c) => ids.contains(c['id'].toString())).toList();
  }

  Map<String, dynamic>? get _category {
    for (final c in widget.categories) {
      if (c['id'].toString() == _categoryId) return c;
    }
    return null;
  }

  @override
  void dispose() {
    _weight.dispose();
    _name.dispose();
    _price.dispose();
    _stock.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _pickExpiry() async {
    final picked = await showDatePicker(
      context: context,
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 3650)),
      initialDate:
          _expiryDate ?? DateTime.now().add(const Duration(days: 30)),
    );

    if (!mounted || picked == null) return;
    setState(() => _expiryDate = picked);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Ajouter un produit'),
      content: SingleChildScrollView(
        child: Column(
          children: [
            DropdownButtonFormField<String>(
              initialValue: _shopId,
              decoration: const InputDecoration(labelText: 'Boutique'),
              items: widget.shops
                  .map(
                    (shop) => DropdownMenuItem<String>(
                      value: shop['id'].toString(),
                      child: Text(shop['name']?.toString() ?? 'Boutique'),
                    ),
                  )
                  .toList(),
              onChanged: (value) {
                if (value == null) return;
                setState(() {
                  _shopId = value;
                  if (!_allowed.any((c) => c['id'].toString() == _categoryId)) {
                    _categoryId = null;
                  }
                });
              },
            ),
            TextField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Nom'),
            ),
            TextField(
              controller: _price,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Prix (FCFA)'),
            ),
            TextField(
              controller: _stock,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Stock initial',
              ),
            ),
            if (_allowed.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text(
                  'Cette boutique n’a pas encore de catégories : choisissez-les dans Ma boutique › Catégories.',
                ),
              )
            else
            DropdownButtonFormField<String?>(
              key: ValueKey('categorie-$_shopId'),
              isExpanded: true,
              initialValue: _categoryId,
              decoration: const InputDecoration(labelText: 'Catégorie'),
              items: [
                ..._allowed.map(
                  (category) => DropdownMenuItem<String?>(
                    value: category['id'].toString(),
                    child: Text(
                      category['label']?.toString() ??
                          category['name']?.toString() ??
                          'Catégorie',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
              onChanged: (value) =>
                  setState(() => _categoryId = value),
            ),
            if (_category?['needs_weight'] != false)
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _weight,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'Poids'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  DropdownButton<bool>(
                    value: _kilos,
                    items: const [
                      DropdownMenuItem(value: false, child: Text('g')),
                      DropdownMenuItem(value: true, child: Text('kg')),
                    ],
                    onChanged: (v) => setState(() => _kilos = v ?? false),
                  ),
                ],
              ),
            if (_category?['weight_must_be_exact'] == true)
              const ExactWeightWarning(margin: EdgeInsets.only(top: 8)),
            TextField(
              controller: _description,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Description',
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Produit avec date d’expiration'),
              value: _expirable,
              onChanged: (value) =>
                  setState(() => _expirable = value),
            ),
            if (_expirable)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  _expiryDate == null
                      ? 'Date d’expiration'
                      : _expiryDate!
                          .toIso8601String()
                          .split('T')
                          .first,
                ),
                trailing: const Icon(Icons.calendar_today_outlined),
                onTap: _pickExpiry,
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
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: () {
            final name = _name.text.trim();
            final price = parseFcfa(_price.text);
            final stock = parseWholeNumber(_stock.text);
            final category = _category;
            final needsWeight = category?['needs_weight'] != false;
            final grams = parseWeightGrams(_weight.text, kilos: _kilos);

            String? error;
            if (name.length < 2) {
              error = 'Indiquez le nom de l’article.';
            } else if (price == null) {
              error = 'Indiquez un prix valide en FCFA, ex. 2 500.';
            } else if (stock == null || stock < 0) {
              error = 'Indiquez un stock valide.';
            } else if (category == null) {
              error = 'Choisissez une catégorie.';
            } else if (needsWeight && grams == null) {
              error = 'Indiquez le poids de l’article.';
            } else if (_expirable && _expiryDate == null) {
              error = 'Choisissez la date d’expiration.';
            }
            if (error != null) {
              setState(() => _error = error);
              return;
            }

            Navigator.pop(
              context,
              {
                'shop_id': _shopId,
                'name': name,
                'price': price,
                'initial_stock': stock,
                'category_id': _categoryId,
                'description': _description.text.trim(),
                'is_expirable': _expirable,
                'expiry_date': _expiryDate,
                'weight_grams': needsWeight ? grams : null,
              },
            );
          },
          child: const Text('Créer'),
        ),
      ],
    );
  }
}

/// Statut d'un article, en mots simples.
String sellerProductStatusLabel(Object? status) {
  switch (status?.toString()) {
    case 'ACTIVE':
      return 'En vente';
    case 'INACTIVE':
      return 'Retiré de la vente';
    case 'PENDING_REVIEW':
      return 'En attente de validation';
    case 'DRAFT':
      return 'Brouillon';
    case 'REJECTED':
      return 'Refusé';
    case 'ARCHIVED':
      return 'Archivé';
    default:
      return status?.toString() ?? '-';
  }
}

/// Message clair pour une modification ou un retrait d'article refusé.
String sellerProductError(Object error) {
  final text = '$error';
  const messages = {
    'personal_code_required':
        'Saisissez votre code personnel pour changer le prix.',
    'name_invalid': 'Le nom doit contenir entre 2 et 180 caractères.',
    'price_invalid': 'Prix invalide.',
    'products_group_offer_valid':
        'Le prix doit rester plus haut que le prix d’achat groupé.',
    'product_not_validated':
        'Cet article doit d’abord être validé par l’équipe avant d’être mis en vente.',
    'product_not_on_sale': 'Cet article n’est pas en vente.',
    'product_listing_restricted_pending_admin_clear':
        'Cet article a été retiré par l’équipe : attendez sa décision.',
    'expired_product_cannot_be_active':
        'Cet article est périmé : il ne peut pas être remis en vente.',
    'weight_required':
        'Indiquez d’abord le poids de l’article (bouton Poids), puis réessayez.',
    'product_archived': 'Cet article est archivé : il ne peut plus être modifié.',
    'product_not_owned': 'Vous ne pouvez pas modifier cet article.',
    'product_not_archived': 'Cet article n’est pas archivé.',
    'product_has_orders':
        'Cet article a déjà été commandé : il ne peut pas être supprimé.',
    'product_has_history':
        'L’équipe a déjà pris une décision sur cet article : il ne peut pas être supprimé.',
    'product_in_menu':
        'Cet article est dans le menu de votre restaurant : retirez-le du menu avant de le supprimer.',
    'category_not_allowed_for_shop':
        'Cette catégorie n’est pas dans celles de votre boutique (Ma boutique › Catégories).',
    'category_required': 'Choisissez une catégorie.',
    'category_invalid': 'Cette catégorie n’existe plus. Choisissez-en une autre.',
    'weight_invalid': 'Poids invalide (de 1 g à 2 000 kg).',
    'expiry_date_required': 'Choisissez la date d’expiration.',
    'expiry_date_invalid':
        'La date d’expiration doit être aujourd’hui ou plus tard.',
  };
  for (final entry in messages.entries) {
    if (text.contains(entry.key)) return entry.value;
  }
  return friendlyError(error);
}

class _EditProductResult {
  const _EditProductResult(this.name, this.description, this.price);
  final String name;
  final String? description;
  final num price;
}

/// Modifier le nom, le prix et la description d'un article.
class _EditProductDialog extends StatefulWidget {
  const _EditProductDialog({required this.product});
  final Map<String, dynamic> product;

  @override
  State<_EditProductDialog> createState() => _EditProductDialogState();
}

class _EditProductDialogState extends State<_EditProductDialog> {
  late final TextEditingController _name;
  late final TextEditingController _price;
  late final TextEditingController _description;
  String? _nameError;
  String? _priceError;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.product['name']?.toString() ?? '');
    final current = num.tryParse('${widget.product['price']}');
    _price = TextEditingController(text: current == null ? '' : '${current.round()}');
    _description = TextEditingController(
      text: widget.product['description']?.toString() ?? '',
    );
  }

  @override
  void dispose() {
    _name.dispose();
    _price.dispose();
    _description.dispose();
    super.dispose();
  }

  void _save() {
    final name = _name.text.trim();
    final price = parseFcfa(_price.text);
    setState(() {
      _nameError = name.length < 2 || name.length > 180
          ? 'Le nom doit contenir entre 2 et 180 caractères.'
          : null;
      _priceError = price == null ? 'Indiquez un prix en FCFA, ex. 2 500.' : null;
    });
    if (_nameError != null || _priceError != null || price == null) return;
    final description = _description.text.trim();
    Navigator.pop(
      context,
      _EditProductResult(name, description.isEmpty ? null : description, price),
    );
  }

  @override
  Widget build(BuildContext context) {
    final onSale = widget.product['status']?.toString() == 'ACTIVE';
    return AlertDialog(
      title: const Text('Modifier l’article'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _name,
              maxLength: 180,
              decoration: InputDecoration(labelText: 'Nom', errorText: _nameError),
            ),
            TextField(
              controller: _price,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'Prix (FCFA)',
                errorText: _priceError,
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _description,
              maxLines: 4,
              decoration: const InputDecoration(labelText: 'Description'),
            ),
            const SizedBox(height: 12),
            const Text(
              'Un nouveau prix demande votre code personnel.',
              style: TextStyle(fontSize: 12),
            ),
            if (onSale)
              const Text(
                'Si vous changez le nom ou la description, l’article repasse '
                'en validation par l’équipe avant d’être de nouveau visible.',
                style: TextStyle(fontSize: 12),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        FilledButton(onPressed: _save, child: const Text('Enregistrer')),
      ],
    );
  }
}

/// Choix faits dans la fenêtre « Catégorie et date d'expiration ».
class _ProductDetails {
  const _ProductDetails({
    required this.categoryId,
    required this.categoryChanged,
    required this.weightGrams,
    required this.isExpirable,
    required this.expiryDate,
    required this.expiryChanged,
  });
  final String categoryId;
  final bool categoryChanged;
  final int? weightGrams;
  final bool isExpirable;
  final DateTime? expiryDate;
  final bool expiryChanged;
}

/// Changer la catégorie (parmi celles de la boutique) et la date
/// d'expiration. L'enregistrement se fait dans la fenêtre : en cas d'erreur,
/// les choix restent affichés.
class _ProductDetailsDialog extends StatefulWidget {
  const _ProductDetailsDialog({
    required this.product,
    required this.categories,
    required this.onSave,
  });

  final Map<String, dynamic> product;

  /// Catégories choisies par la boutique de l'article.
  final List<Map<String, dynamic>> categories;

  /// Enregistre et renvoie le statut de l'article.
  final Future<String> Function(_ProductDetails details) onSave;

  @override
  State<_ProductDetailsDialog> createState() => _ProductDetailsDialogState();
}

class _ProductDetailsDialogState extends State<_ProductDetailsDialog> {
  late String? _categoryId;
  late final String? _initialCategoryId;
  late bool _expirable;
  late final bool _initialExpirable;
  DateTime? _expiryDate;
  DateTime? _initialExpiryDate;
  late final TextEditingController _weight;
  late final int? _initialWeight;
  bool _kilos = false;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final current = widget.product['category_id']?.toString();
    _initialCategoryId = current;
    _categoryId = widget.categories.any((c) => c['id'].toString() == current)
        ? current
        : null;
    _initialExpirable = widget.product['is_expirable'] == true;
    _expirable = _initialExpirable;
    _initialExpiryDate =
        DateTime.tryParse('${widget.product['expiry_date'] ?? ''}');
    _expiryDate = _initialExpiryDate;
    _initialWeight = int.tryParse('${widget.product['weight_grams']}');
    _weight = TextEditingController(
      text: _initialWeight == null ? '' : '$_initialWeight',
    );
  }

  @override
  void dispose() {
    _weight.dispose();
    super.dispose();
  }

  Map<String, dynamic>? get _category {
    for (final c in widget.categories) {
      if (c['id'].toString() == _categoryId) return c;
    }
    return null;
  }

  bool get _categoryChanged =>
      _categoryId != null && _categoryId != _initialCategoryId;

  String _dateText(DateTime d) => d.toIso8601String().split('T').first;

  Future<void> _pickExpiry() async {
    final today = DateTime.now();
    final first = DateTime(today.year, today.month, today.day);
    final initial = _expiryDate != null && !_expiryDate!.isBefore(first)
        ? _expiryDate!
        : first.add(const Duration(days: 30));
    final picked = await showDatePicker(
      context: context,
      firstDate: first,
      lastDate: first.add(const Duration(days: 3650)),
      initialDate: initial,
    );
    if (!mounted || picked == null) return;
    setState(() => _expiryDate = picked);
  }

  Future<void> _save() async {
    final category = _category;
    final needsWeight = category?['needs_weight'] != false;
    final exact = category?['weight_must_be_exact'] == true;
    final grams = _weight.text.trim().isEmpty
        ? null
        : parseWeightGrams(_weight.text, kilos: _kilos);
    final today = DateTime.now();
    final first = DateTime(today.year, today.month, today.day);

    String? error;
    if (category == null) {
      error = 'Choisissez une catégorie.';
    } else if (_categoryChanged &&
        _weight.text.trim().isNotEmpty &&
        grams == null) {
      error = 'Poids invalide (de 1 g à 2 000 kg).';
    } else if (_categoryChanged && needsWeight && grams == null) {
      error = 'Indiquez le poids de l’article.';
    } else if (_mustCheckExpiry && _expirable && _expiryDate == null) {
      error = 'Choisissez la date d’expiration.';
    } else if (_mustCheckExpiry && _expirable && _expiryDate!.isBefore(first)) {
      error = _expiryChanged
          ? 'La date d’expiration doit être aujourd’hui ou plus tard.'
          : 'La date d’expiration est dépassée : choisissez une nouvelle date '
              'pour que l’article revienne en vente.';
    }
    if (error != null) {
      setState(() => _error = error);
      return;
    }

    final expiryChanged = _expiryChanged;
    if (!_categoryChanged && !expiryChanged) {
      Navigator.pop(context);
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final status = await widget.onSave(_ProductDetails(
        categoryId: _categoryId!,
        categoryChanged: _categoryChanged,
        // Poids envoyé seulement s'il change (ou pour une catégorie à poids exact).
        weightGrams: _categoryChanged && (grams != _initialWeight || exact)
            ? grams
            : null,
        isExpirable: _expirable,
        expiryDate: _expirable ? _expiryDate : null,
        expiryChanged: expiryChanged,
      ));
      if (!mounted) return;
      Navigator.pop(context, status);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = sellerProductError(e);
      });
    }
  }

  /// Article archivé : seule la catégorie change (la date se modifie une
  /// fois l'article sorti des archives).
  bool get _archived => widget.product['status']?.toString() == 'ARCHIVED';

  /// La personne a touché à la date (ou à « périssable »).
  bool get _expiryChanged {
    if (_archived) return false;
    if (_expirable != _initialExpirable) return true;
    if (!_expirable) return false;
    final date = _expiryDate;
    final initial = _initialExpiryDate;
    if (date == null || initial == null) return date != initial;
    return _dateText(date) != _dateText(initial);
  }

  /// La date n'est contrôlée que si elle change, ou si l'article en vente
  /// repasse en validation (nouvelle catégorie) : comme le serveur, qui
  /// refuse de remettre en vente un article périmé. Une date ancienne ne
  /// bloque pas un simple changement de catégorie.
  bool get _mustCheckExpiry =>
      _expiryChanged ||
      (!_archived &&
          _categoryChanged &&
          widget.product['status']?.toString() == 'ACTIVE');

  @override
  Widget build(BuildContext context) {
    final category = _category;
    final onSale = widget.product['status']?.toString() == 'ACTIVE';
    final showWeight = _categoryChanged && category?['needs_weight'] != false;
    return AlertDialog(
      title: Text(_archived ? 'Catégorie' : 'Catégorie et date d’expiration'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DropdownButtonFormField<String?>(
              isExpanded: true,
              initialValue: _categoryId,
              decoration: const InputDecoration(labelText: 'Catégorie'),
              items: [
                for (final c in widget.categories)
                  DropdownMenuItem<String?>(
                    value: c['id'].toString(),
                    child: Text(
                      c['label']?.toString() ??
                          c['name']?.toString() ??
                          'Catégorie',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: _saving
                  ? null
                  : (value) => setState(() {
                        _categoryId = value;
                        _error = null;
                      }),
            ),
            const SizedBox(height: 4),
            const Text(
              'Seulement les catégories de votre boutique (Ma boutique › Catégories).',
              style: TextStyle(fontSize: 12),
            ),
            if (showWeight)
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _weight,
                      enabled: !_saving,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'Poids'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  DropdownButton<bool>(
                    value: _kilos,
                    items: const [
                      DropdownMenuItem(value: false, child: Text('g')),
                      DropdownMenuItem(value: true, child: Text('kg')),
                    ],
                    onChanged: _saving
                        ? null
                        : (v) => setState(() => _kilos = v ?? false),
                  ),
                ],
              ),
            if (showWeight && category?['weight_must_be_exact'] == true)
              const ExactWeightWarning(margin: EdgeInsets.only(top: 8)),
            if (onSale && _categoryChanged)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(
                  'Avec une nouvelle catégorie, l’article repasse en validation '
                  'par l’équipe avant d’être de nouveau visible.',
                  style: TextStyle(fontSize: 12),
                ),
              ),
            if (_archived)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(
                  'Choisissez une catégorie de la famille de votre boutique, '
                  'puis remettez l’article en vente.',
                  style: TextStyle(fontSize: 12),
                ),
              ),
            const SizedBox(height: 8),
            if (!_archived)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Produit avec date d’expiration'),
                value: _expirable,
                onChanged: _saving
                    ? null
                    : (value) => setState(() {
                          _expirable = value;
                          _error = null;
                        }),
              ),
            if (!_archived && _expirable)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  _expiryDate == null
                      ? 'Date d’expiration'
                      : _dateText(_expiryDate!),
                ),
                trailing: const Icon(Icons.calendar_today_outlined),
                onTap: _saving ? null : _pickExpiry,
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
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: _saving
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

class _GroupOfferResult {
  const _GroupOfferResult(this.price, this.target);
  final num? price;
  final int target;
}

/// Réglage de l'achat groupé : prix, nombre d'acheteurs payés, durée.
class _GroupOfferDialog extends StatefulWidget {
  const _GroupOfferDialog({required this.product});
  final Map<String, dynamic> product;

  @override
  State<_GroupOfferDialog> createState() => _GroupOfferDialogState();
}

class _GroupOfferDialogState extends State<_GroupOfferDialog> {
  late final TextEditingController _price;
  late int _target;
  String? _error;

  @override
  void initState() {
    super.initState();
    final group = num.tryParse('${widget.product['group_price']}');
    _price = TextEditingController(
      text: group == null ? '' : '${group.round()}',
    );
    _target = int.tryParse('${widget.product['group_target']}') ?? 2;
  }

  @override
  void dispose() {
    _price.dispose();
    super.dispose();
  }

  void _save() {
    final normal = num.tryParse('${widget.product['price']}') ?? 0;
    final value = parseFcfa(_price.text);
    if (value == null) {
      setState(() => _error = 'Indiquez un prix groupé en FCFA.');
      return;
    }
    if (value >= normal) {
      setState(() => _error = 'Le prix groupé doit être inférieur à ${fcfaText(normal)}.');
      return;
    }
    Navigator.pop(context, _GroupOfferResult(value, _target));
  }

  @override
  Widget build(BuildContext context) {
    final active = widget.product['group_price'] != null;
    return AlertDialog(
      title: const Text('Achat groupé'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Prix normal : ${fcfaText(widget.product['price'])}'),
            const SizedBox(height: 8),
            TextField(
              controller: _price,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'Prix groupé (FCFA)',
                errorText: _error,
              ),
            ),
            const SizedBox(height: 12),
            Text('Acheteurs payés nécessaires : $_target'),
            Slider(
              value: _target.toDouble(),
              min: 2,
              max: 10,
              divisions: 8,
              label: '$_target',
              onChanged: (v) => setState(() => _target = v.round()),
            ),
            const ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.timer_outlined),
              title: Text('Durée : 24 heures'),
              subtitle: Text('Identique pour tous les produits.'),
            ),
            const SizedBox(height: 8),
            const Text(
              'Le groupe démarre au paiement du premier acheteur et dure 24 h. '
              'S’il n’est pas complet, les acheteurs payés sont remboursés '
              'intégralement après validation de l’admin.',
              style: TextStyle(fontSize: 12),
            ),
          ],
        ),
      ),
      actions: [
        if (active)
          TextButton(
            onPressed: () =>
                Navigator.pop(context, _GroupOfferResult(null, _target)),
            child: const Text('Désactiver'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        FilledButton(onPressed: _save, child: const Text('Enregistrer')),
      ],
    );
  }
}

class _WeightDialog extends StatefulWidget {
  const _WeightDialog({this.initialGrams});

  final int? initialGrams;

  @override
  State<_WeightDialog> createState() => _WeightDialogState();
}

class _WeightDialogState extends State<_WeightDialog> {
  late final TextEditingController _value = TextEditingController(
    text: widget.initialGrams == null ? '' : '${widget.initialGrams}',
  );
  bool _kilos = false;
  bool _invalid = false;

  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Poids de l’article'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _value,
                  autofocus: true,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: 'Poids',
                    errorText: _invalid ? 'Poids invalide' : null,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              DropdownButton<bool>(
                value: _kilos,
                items: const [
                  DropdownMenuItem(value: false, child: Text('g')),
                  DropdownMenuItem(value: true, child: Text('kg')),
                ],
                onChanged: (v) => setState(() => _kilos = v ?? false),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Text('Indiquez le poids réel de l’article.'),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: () {
            final grams = parseWeightGrams(_value.text, kilos: _kilos);
            if (grams == null) {
              setState(() => _invalid = true);
              return;
            }
            Navigator.pop(context, grams);
          },
          child: const Text('Enregistrer'),
        ),
      ],
    );
  }
}
