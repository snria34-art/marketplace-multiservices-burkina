import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/format/error_text.dart';
import '../../../core/format/fcfa_text.dart';
import '../../../core/providers/repository_providers.dart';
import '../../../core/security/security_messages.dart';
import '../../../core/theme/app_colors.dart';
import '../../catalog/presentation/widgets/kilo_quantity_bar.dart'
    show kiloQuantityLabel;
import '../../catalog/presentation/widgets/product_grid.dart'
    show cartErrorMessage;
import '../../catalog/presentation/widgets/quick_buy_panel.dart'
    show QuantityStepper, firstAvailableVariant, quickBuyVariants, variantAvailable;
import '../../payment/mobile_money.dart';
import '../../payment/presentation/mobile_money_payment_page.dart'
    show OperatorBadge;
import 'checkout_page.dart'
    show
        AddressDialog,
        codBlockReason,
        codIdentityText,
        codNeedsIdentity,
        defaultCashOnDelivery,
        undoCashOnDeliveryOrder;

/// Fenêtre d'achat en une étape : adresse, taille, quantité, code promo,
/// paiement et « Valider la commande », pour CET article seulement. Le panier
/// du client n'est pas touché (fonctions serveur buy_now_preview et
/// buy_now_checkout).
Future<void> showBuyNowSheet(
  BuildContext context, {
  required String productId,
  required String productName,
  required num basePrice,
  required Map<String, dynamic> buyOptions,
  String? imageUrl,
  int? weightGrams,
  String? handlingText,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => BuyNowSheet(
      productId: productId,
      productName: productName,
      basePrice: basePrice,
      buyOptions: buyOptions,
      imageUrl: imageUrl,
      weightGrams: weightGrams,
      handlingText: handlingText,
    ),
  );
}

/// Quantité minimale à commander (au moins 1).
int buyNowMinQuantity(Map<String, dynamic> options) {
  final min = int.tryParse('${options['min_order_qty']}') ?? 1;
  return min < 1 ? 1 : min;
}

/// « Nom · téléphone » d'une adresse de livraison.
String buyNowAddressTitle(Map<String, dynamic> a) => [
      a['recipient_name'] ?? a['label'],
      a['phone'],
    ]
        .map((e) => e?.toString().trim() ?? '')
        .where((e) => e.isNotEmpty)
        .join(' · ');

/// « Rue, secteur, ville » d'une adresse de livraison.
String buyNowAddressLine(Map<String, dynamic> a) => [
      a['address_line'],
      a['sector'],
      a['city'],
    ]
        .map((e) => e?.toString().trim() ?? '')
        .where((e) => e.isNotEmpty)
        .join(', ');

/// Message clair pour un refus du serveur pendant l'achat direct.
String buyNowErrorText(Object error, {num codMax = 50000}) {
  final security = securityErrorMessage(error);
  if (security != null) return security;
  final text = error.toString();
  const known = {
    'coupon_invalid': 'Ce code promo n’existe pas ou n’est plus actif.',
    'coupon_not_started': 'Ce code promo n’est pas encore valable.',
    'coupon_expired': 'Ce code promo a expiré.',
    'coupon_exhausted': 'Ce code promo a déjà été utilisé le nombre de fois prévu.',
    'coupon_already_used': 'Vous avez déjà utilisé ce code promo.',
    'coupon_not_applicable': 'Ce code promo ne s’applique pas à cet article.',
    'coupon_minimum_not_reached':
        'Le montant minimum de ce code promo n’est pas atteint.',
    'coupon_not_eligible': 'Ce code promo n’est pas valable pour votre compte.',
    'delivery_pricing_not_configured':
        'La livraison n’est pas encore configurée pour cette zone.',
    'delivery_address_not_owned': 'Choisissez une de vos adresses de livraison.',
    'delivery_address_id_required': 'Choisissez une adresse de livraison.',
    'checkout_paused':
        'Les commandes sont temporairement suspendues. Réessayez dans quelques minutes.',
    'min_order_not_reached':
        'La quantité est sous le minimum de commande de ce produit.',
    'invalid_variant': 'Cette taille n’est plus proposée. Choisissez-en une autre.',
    'product_expired': 'Cet article a dépassé sa date limite.',
    'cod_too_many_open':
        'Vous avez déjà des commandes à payer à la livraison en cours. Attendez '
            'qu’elles soient livrées avant d’en passer une autre de cette façon.',
    'cod_identity_required':
        'Pour payer à la livraison, faites d’abord vérifier votre pièce '
            'd’identité (CNIB ou passeport).',
    'cod_blocked_failed_deliveries':
        'Le paiement à la livraison n’est plus proposé sur votre compte après '
            'plusieurs livraisons refusées ou manquées.',
    'cod_disabled': 'Le paiement à la livraison est momentanément indisponible.',
  };
  for (final e in known.entries) {
    if (text.contains(e.key)) return e.value;
  }
  if (text.contains('cod_amount_too_high')) {
    return 'Le paiement à la livraison est limité à ${fcfaText(codMax)} par commande.';
  }
  if (text.contains('shop_on_vacation') ||
      text.contains('insufficient_stock') ||
      text.contains('insufficient_inventory') ||
      text.contains('product_unavailable') ||
      text.contains('variant_required')) {
    return cartErrorMessage(text);
  }
  return 'Commande impossible. ${friendlyError(error)}';
}

class BuyNowSheet extends ConsumerStatefulWidget {
  const BuyNowSheet({
    super.key,
    required this.productId,
    required this.productName,
    required this.basePrice,
    required this.buyOptions,
    this.imageUrl,
    this.weightGrams,
    this.handlingText,
  });

  final String productId;
  final String productName;
  final num basePrice;
  final Map<String, dynamic> buyOptions;
  final String? imageUrl;

  /// Article vendu au poids : poids d'une part, pour afficher « 1,5 kg ».
  final int? weightGrams;

  /// « Expédié par la boutique sous 24 h », si connu.
  final String? handlingText;

  @override
  ConsumerState<BuyNowSheet> createState() => _BuyNowSheetState();
}

class _BuyNowSheetState extends ConsumerState<BuyNowSheet> {
  List<Map<String, dynamic>> _addresses = const [];
  Map<String, dynamic>? _address;
  bool _addressesLoading = true;

  String? _variantId;
  late int _quantity;

  String? _coupon;
  String? _couponError;

  Map<String, dynamic>? _preview;
  bool _previewLoading = false;
  String? _previewError;
  int _previewRequest = 0;

  Map<String, dynamic> _cod = const {};
  String? _kycStatus;
  MobileMoneyOptions _mm = MobileMoneyOptions.closed;
  bool? _mmReady;
  bool _cashOnDelivery = false;
  MobileMoneyOperator? _operator;

  bool _busy = false;
  late String _idempotencyKey;

  List<Map<String, dynamic>> get _variants =>
      quickBuyVariants(widget.buyOptions);

  Map<String, dynamic>? get _variant {
    for (final v in _variants) {
      if ('${v['id']}' == _variantId) return v;
    }
    return null;
  }

  num get _unitPrice =>
      num.tryParse('${_variant?['price']}') ?? widget.basePrice;

  int get _minQuantity => buyNowMinQuantity(widget.buyOptions);

  int get _maxQuantity {
    final available = int.tryParse('${_variant?['available']}');
    if (available != null && available > 0) return available.clamp(1, 99);
    return 99;
  }

  num get _codMax => num.tryParse('${_cod['max_amount'] ?? 50000}') ?? 50000;
  bool get _codAvailable => _cod['enabled'] == true;
  bool get _codNeedsIdentity => codNeedsIdentity(_cod);

  @override
  void initState() {
    super.initState();
    _newKey();
    _quantity = _minQuantity;
    final first = firstAvailableVariant(_variants, basePrice: widget.basePrice);
    _variantId = first?['id']?.toString();
    _loadAddresses();
    _loadCod();
    _loadMobileMoney();
  }

  void _newKey() => _idempotencyKey =
      'buy-now-${DateTime.now().toUtc().microsecondsSinceEpoch}';

  Future<void> _loadAddresses() async {
    final repo = ref.read(checkoutRepositoryProvider);
    if (repo == null) {
      setState(() => _addressesLoading = false);
      return;
    }
    try {
      final rows = await repo.addresses();
      if (!mounted) return;
      setState(() {
        _addresses = rows;
        _address ??= rows.isEmpty ? null : rows.first;
        _addressesLoading = false;
      });
      _refreshPreview();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _addressesLoading = false;
        _previewError = 'Adresses introuvables. ${friendlyError(error)}';
      });
    }
  }

  Future<void> _loadCod() async {
    final client = ref.read(supabaseProvider);
    try {
      final r = await client?.rpc('cod_settings');
      if (r is! Map || !mounted) return;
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
        _applyDefaultPayment();
      });
    } catch (_) {}
  }

  Future<void> _loadMobileMoney() async {
    final gateway = ref.read(mobileMoneyProvider);
    if (gateway == null) return;
    try {
      final options = await gateway.options();
      if (!mounted) return;
      setState(() {
        _mm = options;
        _mmReady = options.anyAvailable;
        if (_operator != null && !options.isAvailable(_operator!)) _operator = null;
        _operator ??= MobileMoneyOperator.values
            .where(options.isAvailable)
            .firstOrNull;
        _applyDefaultPayment();
      });
    } catch (_) {}
  }

  void _applyDefaultPayment() {
    _cashOnDelivery = defaultCashOnDelivery(
      mobileMoneyReady: _mmReady,
      codAvailable: _codAvailable && !_codNeedsIdentity,
      current: _cashOnDelivery,
    );
  }

  /// Total exact du serveur pour l'adresse, la taille, la quantité et le code.
  Future<void> _refreshPreview() async {
    final client = ref.read(supabaseProvider);
    final address = _address;
    if (client == null || address == null) return;
    final request = ++_previewRequest;
    final code = _coupon;
    setState(() {
      _previewLoading = true;
      _previewError = null;
    });
    try {
      final data = await client.rpc('buy_now_preview', params: {
        'p_product_id': widget.productId,
        'p_variant_id': _variantId,
        'p_quantity': _quantity,
        'p_address_id': address['id'],
        'p_coupon_code': code,
      });
      if (!mounted || request != _previewRequest) return;
      final preview = data is Map ? Map<String, dynamic>.from(data) : null;
      final couponError = preview?['coupon_error']?.toString();
      setState(() {
        _preview = preview;
        _previewError =
            preview == null ? 'Le total n’a pas pu être calculé.' : null;
        _couponError = code == null || couponError == null
            ? null
            : buyNowErrorText(couponError);
      });
    } catch (error) {
      if (!mounted || request != _previewRequest) return;
      setState(() {
        _preview = null;
        _previewError = buyNowErrorText(error, codMax: _codMax);
      });
    } finally {
      if (mounted && request == _previewRequest) {
        setState(() => _previewLoading = false);
      }
    }
  }

  void _setVariant(String id) {
    if (id == _variantId) return;
    setState(() {
      _variantId = id;
      if (_quantity > _maxQuantity) _quantity = _maxQuantity;
    });
    _refreshPreview();
  }

  void _setQuantity(int value) {
    if (value < _minQuantity || value == _quantity) return;
    setState(() => _quantity = value);
    _refreshPreview();
  }

  Future<void> _chooseAddress() async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Adresse de livraison',
                textAlign: TextAlign.center,
                style: Theme.of(sheet).textTheme.titleLarge),
            const SizedBox(height: 8),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final a in _addresses)
                    ListTile(
                      leading: Icon(
                        '${a['id']}' == '${_address?['id']}'
                            ? Icons.radio_button_checked
                            : Icons.radio_button_off,
                        color: AppColors.red,
                      ),
                      title: Text(buyNowAddressTitle(a)),
                      subtitle: Text(buyNowAddressLine(a)),
                      onTap: () => Navigator.pop(sheet, '${a['id']}'),
                    ),
                ],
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
    );
    if (!mounted || picked == null) return;
    if (picked == '__add__') {
      await _addAddress();
      return;
    }
    for (final a in _addresses) {
      if ('${a['id']}' == picked) {
        setState(() => _address = a);
        _refreshPreview();
      }
    }
  }

  Future<void> _addAddress() async {
    final repo = ref.read(checkoutRepositoryProvider);
    if (repo == null) return;
    final created = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => AddressDialog(
        onSave: (r) => repo.createAddress(
          label: r['label']?.toString(),
          recipientName: r['recipient_name'].toString(),
          phone: r['phone']?.toString(),
          addressLine: r['address_line']?.toString(),
          city: r['city']?.toString(),
          region: r['region']?.toString(),
          province: r['province']?.toString(),
          sector: r['sector']?.toString(),
          latitude: double.tryParse(r['latitude']?.toString() ?? ''),
          longitude: double.tryParse(r['longitude']?.toString() ?? ''),
        ),
      ),
    );
    if (!mounted || created == null) return;
    setState(() {
      _addresses = [created, ..._addresses];
      _address = created;
    });
    _refreshPreview();
  }

  Future<void> _enterCoupon() async {
    final controller = TextEditingController(text: _coupon ?? '');
    final code = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Code promo'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.characters,
          decoration: const InputDecoration(hintText: 'Tapez le code'),
          onSubmitted: (v) => Navigator.pop(dialog, v),
        ),
        actions: [
          if (_coupon != null)
            TextButton(
              onPressed: () => Navigator.pop(dialog, ''),
              child: const Text('Retirer'),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, controller.text),
            child: const Text('Appliquer'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (!mounted || code == null) return;
    final trimmed = code.trim();
    setState(() {
      _coupon = trimmed.isEmpty ? null : trimmed;
      _couponError = null;
    });
    _refreshPreview();
  }

  Future<void> _choosePayment() async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Moyen de paiement',
                textAlign: TextAlign.center,
                style: Theme.of(sheet).textTheme.titleLarge),
            const SizedBox(height: 8),
            for (final op in MobileMoneyOperator.values)
              ListTile(
                key: Key('buy-now-pay-${op.code}'),
                enabled: _mm.isAvailable(op),
                leading: OperatorBadge(operator: op, dimmed: !_mm.isAvailable(op)),
                title: Text(op.label),
                subtitle: Text(_mm.isAvailable(op)
                    ? 'Vous tapez votre numéro à l’étape suivante.'
                    : 'Bientôt disponible'),
                trailing: !_cashOnDelivery && _operator == op
                    ? const Icon(Icons.check, color: AppColors.green)
                    : null,
                onTap: () => Navigator.pop(sheet, op.code),
              ),
            if (_codAvailable)
              ListTile(
                key: const Key('buy-now-pay-COD'),
                enabled: !_codNeedsIdentity,
                leading: const Icon(Icons.payments_outlined),
                title: const Text('Payer à la livraison'),
                subtitle: Text(_codNeedsIdentity
                    ? codIdentityText(_kycStatus)
                    : 'En espèces ou Mobile Money au livreur, jusqu’à '
                        '${fcfaText(_codMax)}.'),
                trailing: _cashOnDelivery
                    ? const Icon(Icons.check, color: AppColors.green)
                    : null,
                onTap: () => Navigator.pop(sheet, 'COD'),
              ),
            if (_codAvailable && _codNeedsIdentity && _kycStatus != 'PENDING')
              TextButton.icon(
                onPressed: () => Navigator.pop(sheet, '__kyc__'),
                icon: const Icon(Icons.badge_outlined),
                label: const Text('Vérifier mon identité'),
              ),
          ],
        ),
      ),
    );
    if (!mounted || picked == null) return;
    if (picked == '__kyc__') {
      await context.push('/identite');
      if (mounted) await _loadCod();
      return;
    }
    setState(() {
      if (picked == 'COD') {
        if (!_codNeedsIdentity) _cashOnDelivery = true;
      } else {
        final op = MobileMoneyOperator.fromCode(picked);
        if (op != null && _mm.isAvailable(op)) {
          _cashOnDelivery = false;
          _operator = op;
        }
      }
    });
  }

  String get _paymentText {
    if (_cashOnDelivery) {
      return 'À la livraison (espèces ou Mobile Money)';
    }
    if (_operator != null) return _operator!.label;
    return 'À choisir';
  }

  num? get _total => num.tryParse('${_preview?['total']}');

  bool get _paymentChosen => _cashOnDelivery || _operator != null;

  bool get _canSubmit =>
      !_busy &&
      _address != null &&
      _preview != null &&
      !_previewLoading &&
      _paymentChosen &&
      _couponError == null &&
      (_variants.isEmpty || _variant != null);

  Future<void> _submit() async {
    if (!_canSubmit) {
      final why = _address == null
          ? 'Ajoutez une adresse de livraison.'
          : !_paymentChosen
              ? 'Choisissez un moyen de paiement.'
              : _variants.isNotEmpty && _variant == null
                  ? 'Choisissez une taille.'
                  : _couponError != null
                      ? 'Corrigez ou retirez le code promo.'
                      : null;
      if (why != null) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(why)));
      }
      return;
    }
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    if (_cashOnDelivery) {
      final reason = codBlockReason(
          items: const [], fee: 0, discount: 0, maxAmount: _codMax, total: _total);
      if (reason != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(reason)));
        return;
      }
    }
    setState(() => _busy = true);
    final router = GoRouter.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    try {
      final raw = await client.rpc('buy_now_checkout', params: {
        'p_product_id': widget.productId,
        'p_variant_id': _variantId,
        'p_quantity': _quantity,
        'p_address_id': _address!['id'],
        'p_coupon_code': _coupon,
        'p_idempotency_key': _idempotencyKey,
      });
      final orderId = raw.toString();
      if (_cashOnDelivery) {
        try {
          await client.rpc('choose_cash_on_delivery',
              params: {'p_order_id': orderId});
        } catch (error) {
          // Refusé : la commande vient d'être créée ; on l'annule. Le panier
          // du client n'a pas bougé.
          final undone =
              await undoCashOnDeliveryOrder(client, orderId, refillCart: false);
          _newKey();
          if (!mounted) return;
          messenger.showSnackBar(SnackBar(
            duration: const Duration(seconds: 8),
            content: Text('${buyNowErrorText(error, codMax: _codMax)} '
                '${undone ? 'Rien n’a été commandé.' : 'Vérifiez « Mes commandes ».'}'),
          ));
          return;
        }
        navigator.pop();
        router.push('/orders/$orderId/merci');
        return;
      }
      final phone = mobileMoneyPhone(_address?['phone']?.toString());
      navigator.pop();
      router.push(Uri(
        path: '/orders/$orderId/payer',
        queryParameters: {'op': _operator!.code, 'tel': ?phone},
      ).toString());
    } catch (error) {
      if (!mounted) return;
      messenger.showSnackBar(
          SnackBar(content: Text(buyNowErrorText(error, codMax: _codMax))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final variant = _variant;
    final grams = widget.weightGrams;
    final chosen = [
      if (variant != null) variant['name']?.toString() ?? '',
      if (grams != null && grams > 0) kiloQuantityLabel(_quantity, grams),
    ].where((e) => e.isNotEmpty).join(' · ');
    final discount = num.tryParse('${_preview?['discount']}') ?? 0;
    final fee = num.tryParse('${_preview?['delivery_fee']}');
    final items = (num.tryParse('${_preview?['items_total']}') ?? 0) +
        (num.tryParse('${_preview?['extras_total']}') ?? 0);
    final total = _total;
    final divider = Divider(height: 1, color: AppColors.border);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // ---- En-tête
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 4, 0),
          child: Row(children: [
            const Icon(Icons.check, color: AppColors.green, size: 20),
            const SizedBox(width: 8),
            const Expanded(
              child: Text('Livraison suivie · Retour sous 7 jours',
                  style: TextStyle(
                      color: AppColors.green, fontWeight: FontWeight.w700)),
            ),
            IconButton(
              tooltip: 'Fermer',
              icon: const Icon(Icons.close),
              onPressed: () => Navigator.pop(context),
            ),
          ]),
        ),
        divider,
        Flexible(
          child: ListView(
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            children: [
              // ---- Adresse
              _addressesLoading
                  ? const Padding(
                      padding: EdgeInsets.all(16),
                      child: LinearProgressIndicator(),
                    )
                  : _address == null
                      ? ListTile(
                          key: const Key('buy-now-add-address'),
                          leading: const Icon(Icons.add_location_alt_outlined,
                              color: AppColors.red),
                          title: const Text('Ajouter une adresse de livraison',
                              style: TextStyle(fontWeight: FontWeight.w700)),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: _addAddress,
                        )
                      : ListTile(
                          key: const Key('buy-now-address'),
                          leading: const Icon(Icons.location_on_outlined),
                          title: Text(buyNowAddressTitle(_address!),
                              style: const TextStyle(fontWeight: FontWeight.w700)),
                          subtitle: Text(buyNowAddressLine(_address!)),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: _chooseAddress,
                        ),
              if (widget.handlingText != null)
                Container(
                  color: AppColors.greenSoft,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Text('${widget.handlingText} · livré par un livreur suivi',
                      style: const TextStyle(
                          color: AppColors.greenDark,
                          fontWeight: FontWeight.w600)),
                ),
              // ---- Article
              Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: SizedBox(
                        width: 96,
                        height: 96,
                        child: widget.imageUrl == null
                            ? const ColoredBox(
                                color: AppColors.background,
                                child: Icon(Icons.image_outlined,
                                    color: AppColors.textMuted))
                            : Image.network(widget.imageUrl!,
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) => const ColoredBox(
                                    color: AppColors.background,
                                    child: Icon(Icons.image_outlined,
                                        color: AppColors.textMuted))),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(widget.productName,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 14)),
                          const SizedBox(height: 4),
                          Text(fcfaText(_unitPrice),
                              key: const Key('buy-now-unit-price'),
                              style: const TextStyle(
                                  color: AppColors.red,
                                  fontSize: 22,
                                  fontWeight: FontWeight.w800)),
                          if (chosen.isNotEmpty)
                            Text('Choisi : $chosen',
                                style:
                                    const TextStyle(color: AppColors.textMuted)),
                          const SizedBox(height: 8),
                          QuantityStepper(
                            value: _quantity,
                            max: _maxQuantity,
                            min: _minQuantity,
                            onChanged: _setQuantity,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (_minQuantity > 1)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text('Minimum de commande : $_minQuantity',
                      style: const TextStyle(color: AppColors.textMuted)),
                ),
              Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: divider),
              // ---- Code promo
              ListTile(
                key: const Key('buy-now-coupon'),
                title: Text(
                  _coupon == null
                      ? 'Code promo'
                      : _couponError == null && discount > 0
                          ? 'Code promo : −${fcfaText(discount)}'
                          : 'Code promo : $_coupon',
                  style: TextStyle(
                    color: _coupon != null && _couponError == null
                        ? AppColors.red
                        : null,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                subtitle: _couponError == null
                    ? null
                    : Text(_couponError!,
                        style: const TextStyle(color: AppColors.red)),
                trailing: const Icon(Icons.chevron_right),
                onTap: _enterCoupon,
              ),
              // ---- Taille
              if (_variants.isNotEmpty) ...[
                Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: divider),
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: Text('Taille',
                      style:
                          TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      for (final v in _variants)
                        _SizeChip(
                          key: Key('buy-now-size-${v['id']}'),
                          label:
                              '${v['name'] ?? ''} · ${fcfaText(num.tryParse('${v['price']}') ?? widget.basePrice)}',
                          selected: '${v['id']}' == _variantId,
                          enabled: variantAvailable(v),
                          onTap: () => _setVariant('${v['id']}'),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],
              Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: divider),
              // ---- Paiement
              ListTile(
                key: const Key('buy-now-payment'),
                title: Text('Paiement : $_paymentText'),
                trailing: const Icon(Icons.chevron_right),
                onTap: _choosePayment,
              ),
              // ---- Montants
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: _previewError != null
                    ? Text(_previewError!,
                        style: const TextStyle(color: AppColors.red))
                    : Column(children: [
                        _AmountRow('Article', _preview == null ? null : items),
                        _AmountRow('Livraison', fee,
                            zeroText: 'Offerte'),
                        if (discount > 0) _AmountRow('Réduction', -discount),
                        _AmountRow('Total', total, strong: true),
                      ]),
              ),
            ],
          ),
        ),
        // ---- Bouton
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: SizedBox(
              width: double.infinity,
              height: 54,
              child: FilledButton(
                key: const Key('buy-now-submit'),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.red,
                  shape: const StadiumBorder(),
                ),
                onPressed: _busy || _previewLoading ? null : _submit,
                child: _busy
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                            strokeWidth: 2.5, color: Colors.white))
                    : Text(
                        total == null
                            ? 'Valider la commande'
                            : 'Valider la commande · ${fcfaText(total)}',
                        style: const TextStyle(
                            fontSize: 17, fontWeight: FontWeight.w800)),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _SizeChip extends StatelessWidget {
  const _SizeChip({
    super.key,
    required this.label,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: enabled ? onTap : null,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? AppColors.redSoft : AppColors.background,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? AppColors.red : Colors.transparent,
            width: 1.5,
          ),
        ),
        child: Text(
          enabled ? label : '$label · épuisé',
          style: TextStyle(
            color: !enabled
                ? AppColors.textMuted
                : selected
                    ? AppColors.redDark
                    : AppColors.ink,
            fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
            decoration: enabled ? null : TextDecoration.lineThrough,
          ),
        ),
      ),
    );
  }
}

class _AmountRow extends StatelessWidget {
  const _AmountRow(this.label, this.value,
      {this.strong = false, this.zeroText});

  final String label;
  final num? value;
  final bool strong;
  final String? zeroText;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontSize: strong ? 18 : 15,
      fontWeight: strong ? FontWeight.w800 : FontWeight.w400,
      color: strong ? AppColors.ink : AppColors.textMuted,
    );
    final v = value;
    final text = v == null
        ? '…'
        : v == 0 && zeroText != null
            ? zeroText!
            : v < 0
                ? '−${fcfaText(-v)}'
                : fcfaText(v);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(children: [
        Expanded(child: Text(label, style: style)),
        Text(text, style: style),
      ]),
    );
  }
}
