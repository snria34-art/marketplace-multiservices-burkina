import '../../geo/geo_picker.dart';
import '../../geo/geo_repository.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show SupabaseClient;

import '../../../core/location/device_location_service.dart';
import '../../../core/providers/repository_providers.dart';
import '../../../core/security/security_messages.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/format/fcfa_text.dart';
import '../../../core/format/error_text.dart';
import '../../../core/format/input_parse.dart';
import '../../../core/widgets/app_back_button.dart';
import '../models/group_buy_variants.dart';
import '../../payment/mobile_money.dart';
import '../../cart/domain/cart_line.dart' show CartShopGroup, cartShopGroups;
import '../../catalog/presentation/widgets/product_grid.dart' show ProductThumb, firstProductImagePath;
import '../../payment/presentation/mobile_money_payment_page.dart' show OperatorBadge;
import '../../../core/format/status_text.dart';

class CheckoutPage extends ConsumerStatefulWidget {
  const CheckoutPage({
    super.key,
    required this.cartId,
  }) : groupProductId = null,
       groupBuyId = null;

  /// Paiement d'un achat groupé : rejoindre [groupBuyId] ou lancer un groupe.
  const CheckoutPage.groupBuy({
    super.key,
    required String productId,
    this.groupBuyId,
  }) : cartId = '',
       groupProductId = productId;

  final String cartId;
  final String? groupProductId;
  final String? groupBuyId;

  bool get isGroupBuy => groupProductId != null;

  @override
  ConsumerState<CheckoutPage> createState() => _CheckoutPageState();
}

class _CheckoutPageState extends ConsumerState<CheckoutPage> {
  late Future<List<Map<String, dynamic>>> _addressesFuture;
  String? _selectedAddressId;
  Map<String, dynamic>? _selectedAddress;

  /// Heure de livraison souhaitée (null = dès que possible).
  DateTime? _deliveryAt;

  Future<void> _pickDeliveryTime() async {
    final now = DateTime.now();
    final day = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.today),
              title: const Text('Aujourd’hui'),
              onTap: () => Navigator.pop(sheetContext, 0),
            ),
            ListTile(
              leading: const Icon(Icons.event),
              title: const Text('Demain'),
              onTap: () => Navigator.pop(sheetContext, 1),
            ),
            ListTile(
              leading: const Icon(Icons.date_range),
              title: const Text('Après-demain'),
              onTap: () => Navigator.pop(sheetContext, 2),
            ),
          ],
        ),
      ),
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: const TimeOfDay(hour: 12, minute: 0),
      helpText: 'Heure de livraison souhaitée',
    );
    if (time == null || !mounted) return;
    final date = DateTime(now.year, now.month, now.day + day, time.hour, time.minute);
    if (date.isBefore(now.add(const Duration(minutes: 30)))) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Choisissez une heure au moins 30 minutes plus tard.'),
        ),
      );
      return;
    }
    setState(() => _deliveryAt = date);
  }

  String _formatDeliveryAt(DateTime at) {
    final now = DateTime.now();
    final days = DateTime(at.year, at.month, at.day)
        .difference(DateTime(now.year, now.month, now.day))
        .inDays;
    final dayLabel = days == 0
        ? 'aujourd’hui'
        : days == 1
            ? 'demain'
            : 'après-demain';
    final hh = at.hour.toString().padLeft(2, '0');
    final mm = at.minute.toString().padLeft(2, '0');
    return '$hh h $mm, $dayLabel';
  }
  Map<String, dynamic>? _quote;
  final TextEditingController _couponController = TextEditingController();
  String? _couponError;
  bool _loading = false;

  /// Total calculé par le serveur (`checkout_preview`) exactement comme à la
  /// commande : articles, suppléments, livraison, réduction.
  Map<String, dynamic>? _preview;
  bool _previewLoading = false;
  String? _previewError;
  int _previewRequestId = 0;

  /// Code promo demandé au dernier « Appliquer » (null : aucun).
  String? _appliedCoupon;

  /// Achat groupé : options d'achat du produit (tailles, options) et choix.
  Map<String, dynamic> _buyOptions = const {};
  String? _groupVariantId;

  /// Code promo utilisé pour calculer [_preview].
  String? _previewCoupon;

  /// Paiement à la livraison (réglages de l'admin : activé, plafond).
  bool _cashOnDelivery = false;
  Map<String, dynamic> _cod = const {};

  /// Mobile Money prêt côté serveur ? null tant que la vérification n'a pas répondu.
  bool? _mobileMoneyReady;

  /// Opérateurs ouverts (Orange Money, Moov Money, Wave) et choix du client.
  MobileMoneyOptions _mmOptions = MobileMoneyOptions.closed;
  MobileMoneyOperator? _mmOperator;
  bool _quoteLoading = false;
  bool _quoteError = false;
  int _quoteRequestId = 0;

  late String _idempotencyKey;

  /// Articles du panier rangés par boutique, pour « Vos articles ».
  List<CartShopGroup> _shopGroups = const [];

  @override
  void dispose() {
    _couponController.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _idempotencyKey =
        'checkout-${DateTime.now().toUtc().microsecondsSinceEpoch}';

    _addressesFuture = _loadAddresses();
    _loadCod();
    _loadMobileMoney();
    if (widget.isGroupBuy) {
      _loadGroupVariants();
    } else {
      _loadCartLines();
    }
  }

  /// Achat groupé : tailles ou options du produit (le choix est obligatoire
  /// quand il en a ; le serveur le vérifie aussi : variant_required).
  Future<void> _loadGroupVariants() async {
    final catalog = ref.read(catalogRepositoryProvider);
    final productId = widget.groupProductId;
    if (catalog == null || productId == null || productId.isEmpty) return;
    try {
      final options = await catalog.buyOptions(productId);
      if (!mounted) return;
      setState(() => _buyOptions = options);
    } catch (_) {
      // Sans la liste, le serveur demandera la taille si besoin.
    }
  }

  /// Tailles ou options au prix groupé (prix normal du produit d'après le devis).
  List<Map<String, dynamic>> get _groupVariants => groupBuyVariantChoices(
        _buyOptions,
        regularPrice: _quote?['regular_price'],
      );

  /// Variante choisie, si elle est encore proposée.
  String? get _chosenGroupVariantId {
    final id = _groupVariantId;
    if (id == null) return null;
    return _groupVariants.any((v) => '${v['id']}' == id) ? id : null;
  }

  Future<void> _loadCod() async {
    try {
      final client = ref.read(supabaseProvider);
      final r = await client?.rpc('cod_settings');
      if (r is Map && mounted) {
        final settings = Map<String, dynamic>.from(r);
        String? kyc;
        if (codNeedsIdentity(settings)) {
          try {
            final k = await client?.rpc('my_kyc');
            if (k is Map) kyc = k['status']?.toString();
          } catch (_) {}
        }
        if (!mounted) return;
        setState(() {
          _cod = settings;
          _kycStatus = kyc;
          if (_codNeedsIdentity && _cashOnDelivery) _cashOnDelivery = false;
          _applyDefaultPayment();
        });
      }
    } catch (_) {}
  }

  /// État de la pièce d'identité envoyée (PENDING, REJECTED) ou null.
  String? _kycStatus;

  bool get _codNeedsIdentity => codNeedsIdentity(_cod);

  /// Ouvre la vérification d'identité, puis relit les réglages au retour.
  Future<void> _verifyIdentity() async {
    await context.push('/identite');
    if (mounted) await _loadCod();
  }

  /// Articles du panier avec leur boutique et leur photo (affichage seulement :
  /// les montants viennent de l'aperçu du serveur).
  Future<void> _loadCartLines() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    try {
      final rows = await client
          .from('cart_items')
          .select('id,product_id,quantity,products(name,shop_id,shops(id,name),'
              'product_images(storage_path,sort_order,image_role))')
          .eq('cart_id', widget.cartId)
          .order('created_at');
      if (!mounted) return;
      setState(() => _shopGroups = cartShopGroups(rows as List));
    } catch (_) {
      // Sans la liste, le total du serveur reste affiché.
    }
  }

  /// Liste des adresses, pour en choisir une autre ou en ajouter une.
  Future<void> _chooseAddress(List<Map<String, dynamic>> addresses) async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Adresse de livraison',
                  textAlign: TextAlign.center, style: Theme.of(sheet).textTheme.titleLarge),
              const SizedBox(height: 8),
              Flexible(
                child: RadioGroup<String>(
                  groupValue: _selectedAddressId,
                  onChanged: (id) => Navigator.pop(sheet, id),
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final item in addresses)
                        RadioListTile<String>(
                          value: item['id'].toString(),
                          title: Text(_addressTitle(item)),
                          subtitle: Text(_addressLine(item)),
                        ),
                    ],
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: () => Navigator.pop(sheet, '__add__'),
                icon: const Icon(Icons.add),
                label: const Text('Ajouter une adresse'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || picked == null) return;
    if (picked == '__add__') {
      await _addAddress();
      return;
    }
    for (final item in addresses) {
      if (item['id'].toString() == picked) await _selectAddress(item);
    }
  }

  static String _addressTitle(Map<String, dynamic> item) =>
      item['label']?.toString() ?? item['recipient_name']?.toString() ?? 'Adresse';

  static String _addressLine(Map<String, dynamic> item) {
    final place = [
      item['address_line'],
      item['sector'],
      item['city'],
    ].map((e) => e?.toString().trim() ?? '').where((e) => e.isNotEmpty).join(', ');
    final who = [item['recipient_name'], item['phone']]
        .map((e) => e?.toString().trim() ?? '')
        .where((e) => e.isNotEmpty)
        .join(' · ');
    return [place, who].where((e) => e.isNotEmpty).join('\n');
  }

  /// Choix du moyen de paiement dans une feuille, comme sur les grandes applis.
  Future<void> _openPaymentSheet() async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Moyen de paiement',
                  textAlign: TextAlign.center, style: Theme.of(sheet).textTheme.titleLarge),
              const SizedBox(height: 8),
              RadioGroup<String>(
                groupValue: _paymentChoice,
                onChanged: (v) => Navigator.pop(sheet, v),
                child: Column(children: [
                  for (final op in MobileMoneyOperator.values)
                    RadioListTile<String>(
                      key: Key('pay-${op.code}'),
                      value: op.code,
                      enabled: _mmOptions.isAvailable(op),
                      secondary: OperatorBadge(operator: op, dimmed: !_mmOptions.isAvailable(op)),
                      title: Text(op.label),
                      subtitle: Text(_mmOptions.isAvailable(op)
                          ? 'Vous tapez votre numéro à l’étape suivante.'
                          : 'Bientôt disponible'),
                    ),
                  if (_codAvailable)
                    RadioListTile<String>(
                      key: const Key('pay-COD'),
                      value: 'COD',
                      enabled: !_codNeedsIdentity,
                      secondary: const Icon(Icons.payments_outlined),
                      title: const Text('Payer à la livraison'),
                      subtitle: Text(_codNeedsIdentity
                          ? codIdentityText(_kycStatus)
                          : 'En espèces ou Mobile Money au livreur, jusqu’à '
                              '${fcfaText(_codMaxAmount)}, une seule boutique. Pièce d’identité vérifiée.'),
                    ),
                  if (_codAvailable && _codNeedsIdentity && _kycStatus != 'PENDING')
                    TextButton.icon(
                      onPressed: () => Navigator.pop(sheet, '__kyc__'),
                      icon: const Icon(Icons.badge_outlined),
                      label: const Text('Vérifier mon identité'),
                    ),
                ]),
              ),
            ],
          ),
        ),
      ),
    );
    if (picked == '__kyc__') {
      await _verifyIdentity();
      return;
    }
    if (picked != null) _choosePayment(picked);
  }

  /// Opérateurs Mobile Money ouverts, pour ne pas proposer d'office un moyen
  /// qui ne l'est pas. Sans réponse du serveur, aucun n'est proposé.
  Future<void> _loadMobileMoney() async {
    final gateway = ref.read(mobileMoneyProvider);
    if (gateway == null) return;
    final options = await gateway.options();
    if (!mounted) return;
    setState(() {
      _mmOptions = options;
      _mobileMoneyReady = options.anyAvailable;
      if (_mmOperator != null && !options.isAvailable(_mmOperator!)) _mmOperator = null;
      _applyDefaultPayment();
    });
  }

  /// Valeur du choix de paiement : « COD » ou le code de l'opérateur.
  String? get _paymentChoice => _cashOnDelivery ? 'COD' : _mmOperator?.code;

  void _choosePayment(String? value) {
    setState(() {
      if (value == 'COD') {
        if (_codNeedsIdentity) return;
        _cashOnDelivery = true;
      } else {
        final op = MobileMoneyOperator.fromCode(value);
        if (op == null || !_mmOptions.isAvailable(op)) return;
        _cashOnDelivery = false;
        _mmOperator = op;
      }
    });
  }

  num get _codMaxAmount => num.tryParse('${_cod['max_amount'] ?? 50000}') ?? 50000;

  Future<String?> _codBlockReason(num fee, String? couponCode) async {
    final maxAmount = _codMaxAmount;
    if (widget.isGroupBuy) {
      // Achat groupé : une seule boutique ; le devis donne le total exact.
      return codBlockReason(
        items: const [],
        fee: 0,
        discount: 0,
        maxAmount: maxAmount,
        total: num.tryParse('${_quote?['total']}'),
      );
    }
    final client = ref.read(supabaseProvider);
    if (client == null) return null;
    // Total exact (suppléments compris) quand l'aperçu correspond à ce qui
    // sera commandé.
    final previewTotal = _previewCoupon == couponCode
        ? num.tryParse('${_preview?['total']}')
        : null;
    try {
      final rows = await client
          .from('cart_items')
          .select('quantity,unit_price,products(shop_id)')
          .eq('cart_id', widget.cartId);
      return codBlockReason(
        items: [for (final r in rows as List) Map<String, dynamic>.from(r as Map)],
        fee: fee,
        discount: couponCode == null
            ? 0
            : num.tryParse('${_preview?['discount'] ?? 0}') ?? 0,
        maxAmount: maxAmount,
        total: previewTotal,
      );
    } catch (_) {
      // Vérification de confort : le serveur refuse de toute façon.
      return null;
    }
  }

  void _applyDefaultPayment() {
    _cashOnDelivery = defaultCashOnDelivery(
      mobileMoneyReady: _mobileMoneyReady,
      codAvailable: _codAvailable && !_codNeedsIdentity,
      current: _cashOnDelivery,
    );
  }

  // Aussi pour l'achat groupé : choose_cash_on_delivery le gère (groupe
  // encore ouvert vérifié ; groupe incomplet = commande annulée, rien à payer).
  bool get _codAvailable => _cod['enabled'] == true;

  Future<List<Map<String, dynamic>>> _loadAddresses() async {
    final repo = ref.read(checkoutRepositoryProvider);
    if (repo == null) return const [];

    final rows = await repo.addresses();

    if (rows.isNotEmpty && _selectedAddressId == null) {
      final first = rows.first;
      final addressId = first['id']?.toString();
      final requestId = ++_quoteRequestId;
      _selectedAddressId = addressId;
      _selectedAddress = first;
      _quoteLoading = true;
      _quoteError = false;
      _refreshPreview();

      try {
        final quote = await _calculateQuote(first);
        if (mounted &&
            requestId == _quoteRequestId &&
            _selectedAddressId == addressId) {
          _quote = quote;
        }
      } catch (_) {
        if (mounted &&
            requestId == _quoteRequestId &&
            _selectedAddressId == addressId) {
          _quoteError = true;
        }
      } finally {
        if (mounted && requestId == _quoteRequestId) {
          _quoteLoading = false;
        }
      }
    }

    return rows;
  }

  Future<Map<String, dynamic>> _calculateQuote(
    Map<String, dynamic> address,
  ) {
    final repo = ref.read(checkoutRepositoryProvider);
    if (repo == null) {
      return Future.error(StateError('Service indisponible.'));
    }

    if (widget.isGroupBuy) {
      return repo.quoteGroupBuy(
        productId: widget.groupProductId!,
        address: address,
      );
    }

    return repo.calculateDeliveryFee(
      cartId: widget.cartId,
      address: address,
    );
  }

  Future<void> _selectAddress(Map<String, dynamic> address) async {
    final requestId = ++_quoteRequestId;
    final addressId = address['id']?.toString();

    setState(() {
      _selectedAddressId = addressId;
      _selectedAddress = address;
      _quote = null;
      _quoteLoading = true;
      _quoteError = false;
    });
    _refreshPreview();

    try {
      final quote = await _calculateQuote(address);
      if (!mounted ||
          requestId != _quoteRequestId ||
          _selectedAddressId != addressId) {
        return;
      }
      setState(() => _quote = quote);
    } catch (error) {
      if (!mounted ||
          requestId != _quoteRequestId ||
          _selectedAddressId != addressId) {
        return;
      }

      setState(() => _quoteError = true);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de calculer la livraison. ${friendlyError(error)}',
          ),
        ),
      );
    } finally {
      if (mounted && requestId == _quoteRequestId) {
        setState(() => _quoteLoading = false);
      }
    }
  }

  Future<void> _retryQuote() async {
    final address = _selectedAddress;
    if (address == null || _quoteLoading || _loading) return;
    await _selectAddress(address);
  }

  Future<void> _addAddress() async {
    final repo = ref.read(checkoutRepositoryProvider);
    if (repo == null) return;

    // L'adresse est créée depuis la fenêtre : en cas d'échec, elle reste
    // ouverte avec ce qui a été tapé.
    final createdAddress = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => AddressDialog(
        onSave: (result) async {
          final created = await repo.createAddress(
            label: result['label']?.toString(),
            recipientName: result['recipient_name'].toString(),
            phone: result['phone']?.toString(),
            addressLine: result['address_line']?.toString(),
            city: result['city']?.toString(),
            region: result['region']?.toString(),
            province: result['province']?.toString(),
            sector: result['sector']?.toString(),
            latitude: double.tryParse(result['latitude']?.toString() ?? ''),
            longitude: double.tryParse(result['longitude']?.toString() ?? ''),
          );
          final createdId = created['id']?.toString();
          if (createdId == null || createdId.trim().isEmpty) {
            throw StateError(
              'L’adresse a été enregistrée sans identifiant exploitable.',
            );
          }
          return created;
        },
      ),
    );

    if (!mounted || createdAddress == null) return;

    setState(() {
      _selectedAddressId = createdAddress['id']?.toString();
      _selectedAddress = createdAddress;
      _quote = null;
      _quoteError = false;
      _addressesFuture = _loadAddresses();
    });

    await _selectAddress(createdAddress);
  }

  Future<void> _checkout() async {
    final repo = ref.read(checkoutRepositoryProvider);
    final addressId = _selectedAddressId;

    if (repo == null || addressId == null || _quote == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Sélectionnez une adresse et calculez la livraison.',
          ),
        ),
      );
      return;
    }

    if (widget.isGroupBuy &&
        _groupVariants.isNotEmpty &&
        _chosenGroupVariantId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text(groupBuyVariantRequired)),
      );
      return;
    }

    // Code promo : envoyé seulement s'il a été vérifié et qu'il est valable,
    // pour que le client voie la réduction (et le total) avant de commander.
    String? couponCode;
    final typedCoupon = _couponController.text.trim();
    if (!widget.isGroupBuy && typedCoupon.isNotEmpty) {
      if (_appliedCoupon != typedCoupon || _previewCoupon != typedCoupon) {
        await _applyCoupon();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _couponValid
                  ? 'Code promo appliqué : vérifiez le total, puis validez la commande.'
                  : _couponError ?? 'Code promo non valable : corrigez-le ou effacez-le.',
            ),
          ),
        );
        return;
      }
      if (!_couponValid) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${_couponError ?? 'Code promo non valable.'} '
              'Effacez-le pour commander sans réduction.',
            ),
          ),
        );
        return;
      }
      couponCode = typedCoupon;
    }

    setState(() => _loading = true);

    try {
      final fee =
          num.tryParse(_quote!['customer_fee']?.toString() ?? '') ?? 0;

      // Do not create an order or reserve inventory until the chosen provider
      // has all server-side credentials needed for payment and webhooks.
      if (!_cashOnDelivery) {
        final op = _mmOperator;
        if (op == null || !_mmOptions.isAvailable(op)) {
          setState(() => _loading = false);
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Choisissez Orange Money, Moov Money, Wave ou le paiement à la livraison.'),
          ));
          return;
        }
      } else {
        // Même règles que le serveur (une boutique, plafond) vérifiées AVANT de
        // créer la commande : sinon elle resterait « en attente de paiement ».
        final reason = await _codBlockReason(fee, couponCode);
        if (reason != null) {
          if (mounted) {
            setState(() => _loading = false);
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text(reason)));
          }
          return;
        }
      }
      if (!mounted) return;

      final String orderId;
      if (widget.isGroupBuy) {
        final result = await repo.checkoutGroupBuy(
          productId: widget.groupProductId!,
          addressId: addressId,
          idempotencyKey: _idempotencyKey,
          groupBuyId: widget.groupBuyId,
          variantId: _chosenGroupVariantId,
        );
        orderId = result['order_id'].toString();
      } else {
        // Heure souhaitée enregistrée sur le panier, recopiée sur la commande.
        final client = ref.read(supabaseProvider);
        await client?.rpc('set_cart_delivery_time', params: {
          'p_at': _deliveryAt?.toUtc().toIso8601String(),
        });
        orderId = await repo.checkout(
          cartId: widget.cartId,
          addressId: addressId,
          deliveryFee: fee,
          couponCode: couponCode,
          idempotencyKey: _idempotencyKey,
        );
      }
      if (!mounted) return;

      if (_cashOnDelivery) {
        // La commande part en préparation ; le client paie au livreur.
        final client = ref.read(supabaseProvider);
        try {
          await client?.rpc('choose_cash_on_delivery',
              params: {'p_order_id': orderId});
        } catch (error) {
          // Refusé par le serveur (plafond, commandes déjà en cours…) : la
          // commande vient d'être créée et le panier vidé. On l'annule, on
          // remet les articles dans le panier et la prochaine tentative crée
          // une nouvelle commande, au lieu d'en laisser une « à payer ».
          final undone = await undoCashOnDeliveryOrder(
              client, orderId, refillCart: !widget.isGroupBuy);
          _idempotencyKey =
              'checkout-${DateTime.now().toUtc().microsecondsSinceEpoch}';
          if (widget.isGroupBuy) rethrow;
          if (!mounted) return;
          // Les articles sont maintenant dans un NOUVEAU panier : cette page
          // garde l'ancien. On revient au panier, qui se recharge, avec le motif.
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              duration: const Duration(seconds: 8),
              content: Text(
                '${_checkoutError(error)} '
                '${undone ? 'Rien n’a été commandé : vos articles sont de nouveau dans votre panier.' : 'Vérifiez votre panier et « Mes commandes ».'}',
              ),
            ),
          );
          if (context.canPop()) {
            context.pop();
          } else {
            context.go('/cart');
          }
          return;
        }
        if (!mounted) return;
        if (widget.isGroupBuy) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Vous participez à l’achat groupé : vous payerez au livreur, '
                'seulement si le groupe est complet.',
              ),
            ),
          );
        }
        // Achat groupé : détail de la commande (le groupe doit encore se
        // remplir). Commande normale : écran « Commande passée ! ».
        context.pushReplacement(
            widget.isGroupBuy ? '/orders/$orderId' : '/orders/$orderId/merci');
        return;
      }

      // Écran de paiement mobile : numéro, code Orange, attente, résultat.
      final phone = mobileMoneyPhone(_selectedAddress?['phone']?.toString());
      context.pushReplacement(Uri(
        path: '/orders/$orderId/payer',
        queryParameters: {
          'op': _mmOperator!.code,
          'tel': ?phone,
        },
      ).toString());
    } catch (error) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_checkoutError(error))),
      );
      // Panier déjà commandé ou remplacé : cette page ne peut plus servir.
      if (!widget.isGroupBuy &&
          error.toString().contains('cart_not_active_or_not_owned')) {
        if (context.canPop()) {
          context.pop();
        } else {
          context.go('/cart');
        }
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  static const _couponErrors = {
    'coupon_invalid': 'Code inconnu ou désactivé.',
    'coupon_not_started': 'Ce coupon n’est pas encore valable.',
    'coupon_expired': 'Ce coupon a expiré.',
    'coupon_exhausted': 'Ce coupon a atteint son nombre d’utilisations.',
    'coupon_already_used': 'Vous avez déjà utilisé ce coupon.',
    'coupon_not_applicable': 'Ce coupon ne concerne aucun produit de votre panier.',
    'coupon_minimum_not_reached': 'Montant minimum du coupon non atteint.',
    'coupon_first_order_only': 'Ce coupon est réservé à la première commande.',
  };

  /// Le code promo tapé a été vérifié par l'aperçu et il est valable.
  bool get _couponValid {
    final p = _preview;
    return _appliedCoupon != null &&
        p != null &&
        _previewCoupon == _appliedCoupon &&
        p['coupon_error'] == null;
  }

  /// Motif du refus du coupon renvoyé par l'aperçu, en clair.
  String? _previewCouponError(Map<String, dynamic> preview) {
    final code = preview['coupon_error']?.toString();
    if (code == null || code.isEmpty) return null;
    final text = _couponErrors[code] ?? 'Ce code promo ne peut pas être utilisé.';
    final min = preview['coupon_min_amount'];
    if (code == 'coupon_minimum_not_reached' && min != null) {
      return '$text (minimum ${fcfaText(min)} d’achat)';
    }
    return text;
  }

  /// Recalcule le total exact (adresse et code promo actuels).
  Future<void> _refreshPreview() async {
    if (widget.isGroupBuy || !mounted) return;
    final client = ref.read(supabaseProvider);
    final addressId = _selectedAddressId;
    if (client == null || addressId == null) return;
    final code = _appliedCoupon;
    final requestId = ++_previewRequestId;
    setState(() {
      _previewLoading = true;
      _previewError = null;
    });
    try {
      final data = await client.rpc('checkout_preview', params: {
        'p_cart_id': widget.cartId,
        'p_address_id': addressId,
        'p_coupon_code': code,
      });
      if (!mounted || requestId != _previewRequestId) return;
      final preview = data is Map ? Map<String, dynamic>.from(data) : null;
      setState(() {
        _preview = preview;
        _previewCoupon = code;
        _previewError = preview == null ? 'Le total n’a pas pu être calculé.' : null;
        _couponError =
            code == null || preview == null ? null : _previewCouponError(preview);
      });
    } catch (error) {
      if (!mounted || requestId != _previewRequestId) return;
      setState(() {
        _preview = null;
        _previewCoupon = null;
        _previewError = _checkoutError(error);
      });
    } finally {
      if (mounted && requestId == _previewRequestId) {
        setState(() => _previewLoading = false);
      }
    }
  }

  String? _couponMessage(Object error) {
    final text = error.toString();
    for (final e in _couponErrors.entries) {
      if (text.contains(e.key)) {
        final hint = RegExp(r'Minimum [0-9.]+ FCFA').firstMatch(text)?.group(0);
        return e.key == 'coupon_minimum_not_reached' && hint != null
            ? '${e.value} ($hint)'
            : e.value;
      }
    }
    return null;
  }

  Future<void> _applyCoupon() async {
    final code = _couponController.text.trim();
    if (code.isNotEmpty && _selectedAddressId == null) {
      setState(() => _couponError = 'Choisissez d’abord une adresse de livraison.');
      return;
    }
    setState(() {
      _appliedCoupon = code.isEmpty ? null : code;
      _couponError = null;
    });
    await _refreshPreview();
  }

  static const _groupErrors = {
    'group_buy_unavailable':
        'Cet achat groupé vient de se terminer. Revenez à la fiche produit pour en rejoindre ou en lancer un autre.',
    'group_buy_already_joined': 'Vous faites déjà partie de cet achat groupé.',
    'group_buy_payment_pending':
        'Un paiement est déjà en attente pour ce groupe : terminez-le depuis Mes commandes.',
    'group_buy_not_offered': 'Ce produit n’est pas proposé en achat groupé.',
    'group_buy_variant_not_eligible':
        'Cette variante n’est pas disponible au prix groupé.',
    'invalid_variant': 'Cette taille ou option n’est plus proposée. Choisissez-en une autre.',
    'insufficient_inventory': 'Stock insuffisant pour ce produit.',
    'shop_on_vacation': 'Une boutique de votre panier est en pause. Retirez ses produits pour continuer.',
    'cart_not_active_or_not_owned':
        'Ce panier a déjà été commandé ou a changé : retournez au panier.',
    'product_unavailable': 'Un article du panier n’est plus disponible : retirez-le pour continuer.',
    'product_expired': 'Un article du panier a dépassé sa date limite : retirez-le pour continuer.',
    'variant_required': 'Choisissez la taille ou le modèle d’un produit du panier.',
    'delivery_pricing_not_configured':
        'La livraison n’est pas encore configurée pour cette zone.',
  };

  /// Refus du paiement à la livraison (codes de choose_cash_on_delivery).
  String? _codError(String text) {
    if (text.contains('cod_amount_too_high')) {
      return 'Le paiement à la livraison est limité à ${fcfaText(_codMaxAmount)} '
          'par commande (suppléments et livraison compris). Retirez des articles '
          'pour passer sous ce montant.';
    }
    if (text.contains('cod_too_many_open')) {
      final open = _cod['max_open_orders'] ?? 2;
      return 'Vous avez déjà ${countText(open, 'commande(s)')} à payer à la livraison en cours. '
          'Attendez qu’elles soient livrées avant d’en passer une autre de cette façon.';
    }
    if (text.contains('cod_single_shop_only')) {
      return 'Le paiement à la livraison n’est possible que pour une seule boutique : '
          'passez une commande par boutique.';
    }
    if (text.contains('cod_identity_required')) {
      return 'Pour payer à la livraison, faites d’abord vérifier votre pièce '
          'd’identité (CNIB ou passeport).';
    }
    if (text.contains('cod_blocked_failed_deliveries')) {
      return 'Le paiement à la livraison n’est plus proposé sur votre compte après '
          'plusieurs livraisons refusées ou manquées.';
    }
    if (text.contains('cod_disabled')) {
      return 'Le paiement à la livraison est momentanément indisponible.';
    }
    if (text.contains('order_not_payable')) {
      return 'Cette commande ne peut plus être payée à la livraison.';
    }
    return null;
  }

  String _checkoutError(Object error) {
    final security = securityErrorMessage(error);
    if (security != null) return security;
    final text = error.toString();
    final cod = _codError(text);
    if (cod != null) return cod;
    if (text.contains('invalid_delivery_time')) {
      return 'Heure de livraison trop proche ou trop lointaine : choisissez '
          'au moins 30 minutes plus tard (7 jours au maximum).';
    }
    if (text.contains('min_order_not_reached')) {
      return 'Un produit du panier n’atteint pas son minimum de commande. '
          'Augmentez la quantité dans le panier.';
    }
    if (text.contains('checkout_paused')) {
      return 'Les commandes sont temporairement suspendues. Réessayez dans quelques minutes.';
    }
    final coupon = _couponMessage(error);
    if (coupon != null) return coupon;
    if (widget.isGroupBuy && text.contains('variant_required')) {
      return groupBuyVariantRequired;
    }
    for (final entry in _groupErrors.entries) {
      if (text.contains(entry.key)) return entry.value;
    }
    return 'Commande impossible. ${friendlyError(error)}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: const AppBackButton(),
        centerTitle: true,
        title: Text(
          widget.isGroupBuy ? 'Achat groupé' : 'Finaliser la commande',
        ),
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _addressesFuture,
        builder: (context, snapshot) {
          // Read the latest selection and quote each time FutureBuilder rebuilds.
          final address = _selectedAddress;
          final fee = _quote?['customer_fee']?.toString();
          final distance = _quote?['distance_km']?.toString();
          final stops = _quote?['stop_count']?.toString();

          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }

          if (snapshot.hasError) {
            return Center(
              child: Text(
                friendlyError(snapshot.error),
              ),
            );
          }

          final addresses =
              snapshot.data ?? const <Map<String, dynamic>>[];

          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              if (widget.isGroupBuy) _GroupBuyNotice(
                joining: widget.groupBuyId != null,
                cashOnDelivery: _cashOnDelivery,
                unitPrice: _quote?['unit_price'],
                total: _quote?['total'],
              ),
              if (widget.isGroupBuy && _groupVariants.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  'Taille ou option',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final v in _groupVariants)
                      ChoiceChip(
                        label: Text(v['name']?.toString() ?? 'Option'),
                        selected: _chosenGroupVariantId == '${v['id']}',
                        onSelected: _loading
                            ? null
                            : (on) => setState(
                                  () => _groupVariantId = on ? '${v['id']}' : null,
                                ),
                      ),
                  ],
                ),
                if (_chosenGroupVariantId == null)
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Text(
                      groupBuyVariantRequired,
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                const SizedBox(height: 12),
              ],
              const _SectionTitle('Livraison'),
              if (addresses.isEmpty)
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.add_location_alt_outlined),
                    title: const Text('Ajoutez une adresse pour continuer.'),
                    trailing: TextButton(onPressed: _addAddress, child: const Text('Ajouter')),
                  ),
                )
              else
                _AddressCard(
                  title: address == null ? 'Choisir une adresse' : _addressTitle(address),
                  isDefault: address?['is_default'] == true,
                  line: address == null ? '' : _addressLine(address),
                  onChange: () => _chooseAddress(addresses),
                ),
              if (_shopGroups.length > 1)
                const _YellowStrip(
                  icon: Icons.storefront_outlined,
                  text: 'Vous payez une fois. Chaque boutique livre séparément.',
                ),
              if (!widget.isGroupBuy && _shopGroups.isNotEmpty) ...[
                const SizedBox(height: 14),
                const _SectionTitle('Vos articles'),
                Card(
                  child: Column(children: [
                    for (var i = 0; i < _shopGroups.length; i++) ...[
                      if (i > 0) const Divider(height: 1),
                      _ShopReviewRow(group: _shopGroups[i]),
                    ],
                  ]),
                ),
              ],
              if (!widget.isGroupBuy) ...[
                const SizedBox(height: 18),
                Text(
                  'Quand livrer ?',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                RadioGroup<bool>(
                  groupValue: _deliveryAt != null,
                  onChanged: (scheduled) {
                    if (scheduled == true) {
                      _pickDeliveryTime();
                    } else {
                      setState(() => _deliveryAt = null);
                    }
                  },
                  child: Card(
                  child: Column(
                    children: [
                      const RadioListTile<bool>(
                        value: false,
                        title: Text('Dès que possible'),
                      ),
                      RadioListTile<bool>(
                        value: true,
                        title: const Text('Programmer une heure'),
                        subtitle: Text(
                          _deliveryAt == null
                              ? 'Ex. : vers 12 h au bureau ou à la maison'
                              : 'Vers ${_formatDeliveryAt(_deliveryAt!)}',
                        ),
                        secondary: _deliveryAt == null
                            ? null
                            : IconButton(
                                tooltip: 'Changer l’heure',
                                onPressed: _pickDeliveryTime,
                                icon: const Icon(Icons.edit_calendar_outlined),
                              ),
                      ),
                    ],
                  ),
                ),
                ),
              ],
              const SizedBox(height: 18),
              Text(
                'Frais de livraison',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Card(
                child: ListTile(
                  title: Text(
                    fee == null ? 'Devis non calculé' : fcfaOrDash(fee),
                  ),
                  subtitle: Text(
                    distance == null
                        ? (fee == null
                            ? 'Sélectionnez une adresse'
                            : 'Livraison depuis la boutique')
                        : 'Distance : $distance km • ${countText(stops ?? '1', 'point(s)')}',
                  ),
                  trailing: _quoteLoading
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : _quote == null
                          ? const Icon(Icons.calculate_outlined)
                          : const Icon(Icons.check_circle_outline),
                ),
              ),
              if (address != null && _quote == null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: _quoteLoading || _loading ? null : _retryQuote,
                    icon: const Icon(Icons.refresh),
                    label: Text(
                      _quoteLoading
                          ? 'Calcul du devis…'
                          : _quoteError
                              ? 'Réessayer le calcul de livraison'
                              : 'Calculer la livraison',
                    ),
                  ),
                ),
              if (!widget.isGroupBuy) ...[
              const SizedBox(height: 18),
              Text(
                'Code promotionnel',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _couponController,
                enabled: !_loading,
                textCapitalization: TextCapitalization.characters,
                onChanged: (text) {
                  if (_appliedCoupon != null && text.trim() != _appliedCoupon) {
                    // Code modifié : la réduction précédente ne compte plus.
                    setState(() {
                      _appliedCoupon = null;
                      _couponError = null;
                    });
                    _refreshPreview();
                  } else if (_couponError != null) {
                    setState(() => _couponError = null);
                  }
                },
                onSubmitted: (_) => _applyCoupon(),
                decoration: InputDecoration(
                  labelText: 'Code coupon (optionnel)',
                  hintText: 'Ex. PROMO10',
                  prefixIcon: const Icon(Icons.local_offer_outlined),
                  errorText: _couponError,
                  suffixIcon: TextButton(
                    onPressed: _loading || _previewLoading ? null : _applyCoupon,
                    child: Text(_previewLoading && _appliedCoupon != null ? '…' : 'Appliquer'),
                  ),
                ),
              ),
              if (_couponValid)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(
                    children: [
                      const Icon(Icons.check_circle, color: AppColors.green),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Remise ${_preview!['coupon_scope'] == 'PLATFORM' ? 'plateforme' : 'boutique'} : '
                          '−${fcfaText(_preview!['discount'])}',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 18),
              const _SectionTitle('Paiement'),
              _PaymentCard(
                choice: _paymentChoice,
                checking: _mobileMoneyReady == null,
                onChange: _loading ? null : _openPaymentSheet,
              ),
              if (_codAvailable && _codNeedsIdentity)
                Container(
                  margin: const EdgeInsets.only(top: 6),
                  padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                  decoration: BoxDecoration(color: AppColors.infoSoft, borderRadius: BorderRadius.circular(10)),
                  child: Row(children: [
                    const Icon(Icons.badge_outlined, size: 20, color: AppColors.info),
                    const SizedBox(width: 8),
                    Expanded(child: Text(codIdentityText(_kycStatus), style: const TextStyle(fontSize: 13))),
                    if (_kycStatus != 'PENDING')
                      TextButton(
                        key: const Key('checkout-verify-identity'),
                        onPressed: _verifyIdentity,
                        child: const Text('Vérifier'),
                      ),
                  ]),
                ),
              if (_mmOptions.testMode)
                Container(
                  margin: const EdgeInsets.only(top: 8),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.yellow,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Text(
                    'MODE TEST : les paiements mobiles sont simulés, aucun argent ne bouge.',
                    style: TextStyle(color: AppColors.onYellow, fontWeight: FontWeight.w600),
                  ),
                ),
              if (!widget.isGroupBuy) ...[
                const SizedBox(height: 18),
                _OrderSummary(
                  itemCount: _shopGroups.fold<int>(0, (n, g) => n + g.items.fold<int>(
                      0, (m, it) => m + (int.tryParse('${it['quantity']}') ?? 1))),
                  preview: _preview,
                  loading: _previewLoading,
                  error: _previewError,
                  onRetry: _previewLoading || _loading || address == null
                      ? null
                      : _refreshPreview,
                ),
              ],
              const SizedBox(height: 18),
              FilledButton.icon(
                key: const Key('checkout-confirm'),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.yellow,
                  foregroundColor: AppColors.onYellow,
                  disabledBackgroundColor: AppColors.border,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: const StadiumBorder(),
                  textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                ),
                onPressed: _loading ||
                        address == null ||
                        _quote == null ||
                        // Pas de commande sans total exact affiché.
                        (!widget.isGroupBuy && (_preview == null || _previewLoading)) ||
                        (!_cashOnDelivery && _mmOperator == null)
                    ? null
                    : _checkout,
                icon: const Icon(Icons.lock_outline),
                label: Text(
                  _loading
                      ? 'Traitement…'
                      : widget.isGroupBuy
                          ? _cashOnDelivery
                              ? 'Participer · payer à la livraison'
                              : 'Payer et participer'
                          : _mmOperator == null && !_cashOnDelivery
                              ? 'Choisissez un moyen de paiement'
                              : _preview?['total'] == null
                                  ? 'Confirmer et payer'
                                  : 'Confirmer et payer · ${fcfaText(_preview!['total'])}',
                ),
              ),
              const SizedBox(height: 8),
              const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.verified_user_outlined, size: 16, color: AppColors.textMuted),
                  SizedBox(width: 6),
                  Text('Paiement sécurisé · aucune donnée de carte gardée',
                      style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Rappel des règles de l'achat groupé avant le paiement.
class _GroupBuyNotice extends StatelessWidget {
  const _GroupBuyNotice({
    required this.joining,
    required this.cashOnDelivery,
    required this.unitPrice,
    required this.total,
  });

  final bool joining;
  final bool cashOnDelivery;
  final Object? unitPrice;
  final Object? total;

  @override
  Widget build(BuildContext context) {
    final price = unitPrice == null ? null : '$unitPrice FCFA';
    return Card(
      color: AppColors.yellowSoft,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              joining ? 'Vous rejoignez un achat groupé' : 'Achat groupé',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
            const SizedBox(height: 6),
            if (price != null) Text('Prix groupé : $price'),
            if (total != null) Text('Total avec livraison : $total FCFA'),
            const SizedBox(height: 6),
            Text(
              cashOnDelivery
                  ? (joining
                      ? 'Vous comptez dans le groupe dès que votre commande est confirmée.'
                      : 'S’il n’y a pas de groupe ouvert, vous en lancez un : '
                          'partagez-le après la commande.')
                  : joining
                      ? 'Vous comptez dans le groupe dès que votre paiement est confirmé.'
                      : 'S’il n’y a pas de groupe ouvert, vous en lancez un : '
                          'partagez-le après le paiement. Seuls les acheteurs '
                          'qui ont payé comptent.',
            ),
            Text(
              cashOnDelivery
                  ? 'Le groupe dure 24 heures. S’il n’est pas complet, la commande '
                      'est annulée et vous ne payez rien. S’il l’est, vous payez au livreur.'
                  : 'Le groupe dure 24 heures. S’il n’est pas complet, vous êtes '
                      'remboursé intégralement.',
            ),
          ],
        ),
      ),
    );
  }
}

/// Récapitulatif du total à payer, calculé par le serveur comme à la commande.
class _OrderSummary extends StatelessWidget {
  const _OrderSummary({
    required this.preview,
    required this.loading,
    required this.error,
    required this.onRetry,
    this.itemCount = 0,
  });

  final int itemCount;
  final Map<String, dynamic>? preview;
  final bool loading;
  final String? error;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final p = preview;
    final extras = num.tryParse('${p?['extras_total']}') ?? 0;
    final discount = num.tryParse('${p?['discount']}') ?? 0;
    final fee = num.tryParse('${p?['delivery_fee']}') ?? 0;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Récapitulatif',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
            const SizedBox(height: 8),
            if (p == null && loading)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(8),
                  child: CircularProgressIndicator(),
                ),
              )
            else if (p == null) ...[
              Text(error ?? 'Choisissez une adresse pour voir le total à payer.'),
              if (error != null && onRetry != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Recalculer le total'),
                  ),
                ),
            ] else ...[
              _SummaryRow(
                label: 'Sous-total',
                badge: itemCount > 0 ? '$itemCount article${itemCount > 1 ? 's' : ''}' : null,
                value: fcfaText(p['items_total']),
              ),
              if (extras > 0)
                _SummaryRow(label: 'Suppléments', value: fcfaText(extras)),
              _SummaryRow(
                label: 'Livraison',
                value: fee > 0 ? fcfaText(fee) : 'Gratuite',
              ),
              if (discount > 0)
                _SummaryRow(label: 'Réduction', value: fcfaText(-discount)),
              const Divider(),
              _SummaryRow(
                label: 'Total à payer',
                value: fcfaText(p['total']),
                bold: true,
              ),
              if (loading) const LinearProgressIndicator(),
            ],
          ],
        ),
      ),
    );
  }
}

class _SummaryRow extends StatelessWidget {
  const _SummaryRow({
    required this.label,
    required this.value,
    this.bold = false,
    this.badge,
  });

  final String label;
  final String value;
  final bool bold;
  final String? badge;

  @override
  Widget build(BuildContext context) {
    final style = bold
        ? const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)
        : null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Text(label, style: style),
          if (badge != null) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(color: AppColors.yellowSoft, borderRadius: BorderRadius.circular(8)),
              child: Text(badge!, style: const TextStyle(fontSize: 12, color: AppColors.yellowText)),
            ),
          ],
          const Spacer(),
          Text(value, style: style),
        ],
      ),
    );
  }
}

class AddressDialog extends StatefulWidget {
  const AddressDialog({super.key, required this.onSave});

  /// Enregistre l'adresse et renvoie la ligne créée.
  final Future<Map<String, dynamic>> Function(Map<String, dynamic> values) onSave;

  @override
  State<AddressDialog> createState() => _AddressDialogState();
}

class _AddressDialogState extends State<AddressDialog> {
  final _label = TextEditingController();
  final _recipient = TextEditingController();
  final _phone = TextEditingController();
  final _address = TextEditingController();
  final _city = TextEditingController();
  GeoSelection? _geo;
  final _latitude = TextEditingController();
  final _longitude = TextEditingController();
  String? _error;
  String? _phoneError;
  bool _saving = false;

  Future<void> _submit() async {
    if (_saving) return;
    final recipient = _recipient.text.trim();
    final address = _address.text.trim();
    final city = _geo?.commune.name ?? _city.text.trim();
    final phone = normalizeBurkinaPhone(_phone.text);
    if (recipient.length < 2 || address.isEmpty || city.isEmpty || phone == null) {
      setState(() {
        _phoneError = phone == null ? phoneHelpText : null;
        _error = recipient.length < 2 || address.isEmpty || city.isEmpty
            ? 'Destinataire, téléphone, adresse et ville sont obligatoires.'
            : null;
      });
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
      _phoneError = null;
    });
    try {
      final label = _label.text.trim();
      final created = await widget.onSave(<String, dynamic>{
        'label': label.isEmpty ? null : label,
        'recipient_name': recipient,
        'phone': phone,
        'address_line': address,
        'city': city,
        'region': _geo?.region.name,
        'province': _geo?.province.name,
        'sector': _geo?.sector?.name,
        'latitude': _latitude.text.trim(),
        'longitude': _longitude.text.trim(),
      });
      if (!mounted) return;
      Navigator.pop(context, created);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Création de l’adresse impossible. ${friendlyError(error)}';
      });
    }
  }

  @override
  void dispose() {
    _label.dispose();
    _recipient.dispose();
    _phone.dispose();
    _address.dispose();
    _city.dispose();
    _latitude.dispose();
    _longitude.dispose();
    super.dispose();
  }

  Future<void> _useCurrentLocation() async {
    try {
      final position = await DeviceLocationService.current();
      if (!mounted) return;
      setState(() {
        _latitude.text = position.latitude.toStringAsFixed(6);
        _longitude.text = position.longitude.toStringAsFixed(6);
      });
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Position indisponible. ${friendlyError(error)}')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Nouvelle adresse'),
      content: SingleChildScrollView(
        child: Column(
          children: [
            TextField(
              controller: _label,
              decoration: const InputDecoration(
                labelText: 'Libellé (Maison, Bureau…)',
              ),
            ),
            Wrap(
              spacing: 8,
              children: [
                for (final label in const ['Maison', 'Bureau', 'Travail'])
                  ActionChip(
                    label: Text(label),
                    onPressed: () => _label.text = label,
                  ),
              ],
            ),
            TextField(
              controller: _recipient,
              decoration: const InputDecoration(
                labelText: 'Nom du destinataire',
              ),
            ),
            TextField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration: InputDecoration(
                labelText: 'Téléphone',
                errorText: _phoneError,
              ),
            ),
            TextField(
              controller: _address,
              decoration: const InputDecoration(labelText: 'Adresse (rue, repère)'),
            ),
            GeoPicker(onChanged: (value) => setState(() => _geo = value)),
            if (_geo == null)
              TextField(
                controller: _city,
                decoration: const InputDecoration(
                    labelText: 'Ville (si absente de la liste)'),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: _useCurrentLocation,
                icon: const Icon(Icons.my_location_outlined),
                label: const Text('Utiliser ma position actuelle'),
              ),
            ),
            TextField(
              controller: _latitude,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Latitude (optionnel)',
              ),
            ),
            TextField(
              controller: _longitude,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Longitude (optionnel)',
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_error!, style: const TextStyle(color: AppColors.red)),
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
          onPressed: _saving ? null : _submit,
          child: const Text('Enregistrer'),
        ),
      ],
    );
  }
}

/// Paiement choisi d'office : à la livraison quand Mobile Money n'est pas
/// branché et que la livraison le permet ; sinon le choix du client reste.
bool defaultCashOnDelivery({
  required bool? mobileMoneyReady,
  required bool codAvailable,
  required bool current,
}) {
  if (mobileMoneyReady == false && codAvailable) return true;
  if (!codAvailable) return false;
  return current;
}

/// Raison pour laquelle ce panier ne peut pas être payé à la livraison
/// (mêmes règles que `choose_cash_on_delivery`), ou null s'il le peut.
///
/// [total] : total exact à payer quand il est connu (aperçu du serveur,
/// suppléments compris, ou devis de l'achat groupé) ; sinon il est estimé
/// avec les articles, la livraison et la réduction.
String? codBlockReason({
  required List<Map<String, dynamic>> items,
  required num fee,
  required num discount,
  required num maxAmount,
  num? total,
}) {
  final shops = <String>{};
  num subtotal = 0;
  for (final item in items) {
    final product = item['products'];
    final shop = product is Map ? product['shop_id']?.toString() : null;
    if (shop != null && shop.isNotEmpty) shops.add(shop);
    subtotal += (num.tryParse('${item['quantity']}') ?? 0) *
        (num.tryParse('${item['unit_price']}') ?? 0);
  }
  if (shops.length > 1) {
    return 'Le paiement à la livraison n’est possible que pour une seule boutique. '
        'Passez une commande par boutique.';
  }
  final amount = total ?? subtotal + fee - discount;
  if (amount > maxAmount) {
    return 'Le paiement à la livraison est limité à $maxAmount FCFA par commande. '
        'Retirez des articles pour passer sous ce montant.';
  }
  return null;
}

/// Annule une commande dont le paiement à la livraison a été refusé et remet
/// ses articles dans le panier (un nouveau panier). Ne lève jamais d'erreur :
/// le client voit le motif du refus. Renvoie false si l'annulation ou la
/// remise au panier n'a pas pu se faire.
Future<bool> undoCashOnDeliveryOrder(SupabaseClient? client, String orderId, {bool refillCart = true}) async {
  if (client == null) return false;
  try {
    await client.rpc('cancel_unpaid_order', params: {'p_order_id': orderId});
    if (refillCart) await client.rpc('reorder', params: {'p_order_id': orderId});
    return true;
  } catch (_) {
    // La commande reste visible dans « Mes commandes », annulable à la main.
    return false;
  }
}


class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 6, left: 2),
        child: Text(text, style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.textMuted)),
      );
}

/// Adresse choisie, avec « Changer » (comme sur les grandes applis).
class _AddressCard extends StatelessWidget {
  const _AddressCard({required this.title, required this.isDefault, required this.line, required this.onChange});

  final String title;
  final bool isDefault;
  final String line;
  final VoidCallback onChange;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 4, 12),
          child: Row(children: [
            const Icon(Icons.location_on_outlined),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text.rich(TextSpan(children: [
                  TextSpan(text: title, style: const TextStyle(fontWeight: FontWeight.w700)),
                  if (isDefault)
                    const TextSpan(text: '  · Par défaut', style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
                ])),
                if (line.isNotEmpty)
                  Text(line, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
              ]),
            ),
            TextButton(key: const Key('checkout-change-address'), onPressed: onChange, child: const Text('Changer')),
          ]),
        ),
      );
}

class _YellowStrip extends StatelessWidget {
  const _YellowStrip({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(top: 6),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(color: AppColors.yellowSoft, borderRadius: BorderRadius.circular(10)),
        child: Row(children: [
          Icon(icon, size: 18, color: AppColors.yellowText),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 13, color: AppColors.yellowText))),
        ]),
      );
}

/// Une boutique du panier : photo du 1er article, nom, nombre d'articles.
class _ShopReviewRow extends StatelessWidget {
  const _ShopReviewRow({required this.group});

  final CartShopGroup group;

  @override
  Widget build(BuildContext context) {
    final first = group.items.first;
    final product = first['products'] is Map ? Map<String, dynamic>.from(first['products'] as Map) : <String, dynamic>{};
    final count = group.items.fold<int>(0, (n, it) => n + (int.tryParse('${it['quantity']}') ?? 1));
    final names = group.items
        .map((it) => it['products'] is Map ? '${(it['products'] as Map)['name'] ?? ''}' : '')
        .where((n) => n.isNotEmpty)
        .join(', ');
    return Padding(
      padding: const EdgeInsets.all(10),
      child: Row(children: [
        Stack(children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: ProductThumb(
              productId: first['product_id']?.toString(),
              imagePath: firstProductImagePath(product),
              fallback: Icons.shopping_bag_outlined,
              size: 56,
            ),
          ),
          if (group.items.length > 1)
            Positioned(
              right: 2,
              bottom: 2,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(color: const Color(0xAA000000), borderRadius: BorderRadius.circular(6)),
                child: Text('+${group.items.length - 1}',
                    style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
              ),
            ),
        ]),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(group.shopName, style: const TextStyle(fontWeight: FontWeight.w700)),
            Text(names, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
            Text('$count article${count > 1 ? 's' : ''}',
                style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
          ]),
        ),
      ]),
    );
  }
}

/// Moyen de paiement choisi, avec « Changer ».
class _PaymentCard extends StatelessWidget {
  const _PaymentCard({required this.choice, required this.checking, required this.onChange});

  final String? choice;
  final bool checking;
  final VoidCallback? onChange;

  @override
  Widget build(BuildContext context) {
    final op = MobileMoneyOperator.fromCode(choice);
    final Widget leading = op != null
        ? OperatorBadge(operator: op)
        : Icon(choice == 'COD' ? Icons.payments_outlined : Icons.account_balance_wallet_outlined);
    final title = op?.label ?? (choice == 'COD' ? 'Payer à la livraison' : 'Choisir un moyen de paiement');
    final subtitle = op != null
        ? 'Numéro à l’étape suivante'
        : choice == 'COD'
            ? 'En espèces ou Mobile Money au livreur'
            : checking
                ? 'Vérification…'
                : 'Orange Money, Moov Money, Wave ou à la livraison';
    return Card(
      child: ListTile(
        key: const Key('checkout-payment'),
        onTap: onChange,
        leading: leading,
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(subtitle),
        trailing: TextButton(onPressed: onChange, child: Text(choice == null ? 'Choisir' : 'Changer')),
      ),
    );
  }
}


/// Le serveur demande une pièce d'identité vérifiée pour payer à la
/// livraison, et le client ne l'a pas encore. Ancien serveur sans le
/// réglage : rien n'est demandé.
bool codNeedsIdentity(Map<String, dynamic> settings) =>
    settings['require_kyc'] == true && settings['identity_verified'] != true;

/// Phrase sous « Payer à la livraison » quand l'identité manque.
String codIdentityText(String? kycStatus) => switch (kycStatus) {
      'PENDING' => 'Pièce d’identité en cours de vérification : le paiement à la livraison '
          's’ouvrira dès qu’elle sera validée.',
      'REJECTED' => 'Pièce d’identité refusée : envoyez-la de nouveau pour payer à la livraison.',
      _ => 'Pour payer à la livraison, faites vérifier votre pièce d’identité (CNIB ou passeport).',
    };
