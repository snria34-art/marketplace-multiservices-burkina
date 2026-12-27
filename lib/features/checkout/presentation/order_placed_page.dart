import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/format/address_text.dart';
import '../../../core/format/error_text.dart';
import '../../../core/format/fcfa_text.dart';
import '../../../core/orders/order_refs.dart';
import '../../../core/providers/repository_providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../catalog/presentation/widgets/product_grid.dart' show ProductThumb;

/// Résumé affiché après une commande (paiement à la livraison ou paiement
/// mobile réussi).
class OrderPlacedSummary {
  const OrderPlacedSummary({
    required this.orderId,
    required this.orderRef,
    required this.total,
    required this.paymentText,
    required this.addressText,
    required this.shopCount,
    required this.itemCount,
    this.images = const [],
  });

  final String orderId;
  final String orderRef;
  final num total;
  final String paymentText;
  final String addressText;
  final int shopCount;
  final int itemCount;

  /// (produit, chemin de l'image) des premiers articles, pour la vignette.
  final List<(String?, String?)> images;
}

/// « À la livraison », « Orange Money (payé) »… selon le paiement enregistré.
String placedPaymentText(String? provider, String? status) {
  final name = switch (provider) {
    'CASH_ON_DELIVERY' => 'À la livraison',
    'ORANGE_MONEY' => 'Orange Money',
    'MOOV_MONEY' => 'Moov Money',
    'WAVE' => 'Wave',
    'CINETPAY' => 'Mobile Money',
    null || '' => 'À payer',
    _ => provider,
  };
  if (provider == 'CASH_ON_DELIVERY') return name;
  return status == 'SUCCEEDED' ? '$name (payé)' : name;
}

/// Phrase sous le titre : une ou plusieurs boutiques.
String placedSubtitle(int shops) => shops > 1
    ? 'Chaque boutique ($shops) confirme de son côté. Nous vous tenons au courant.'
    : 'La boutique confirme votre commande. Nous vous tenons au courant.';

class OrderPlacedPage extends ConsumerStatefulWidget {
  const OrderPlacedPage({super.key, required this.orderId});

  final String orderId;

  @override
  ConsumerState<OrderPlacedPage> createState() => _OrderPlacedPageState();
}

class _OrderPlacedPageState extends ConsumerState<OrderPlacedPage> {
  late Future<OrderPlacedSummary> _future = _load();

  Future<OrderPlacedSummary> _load() async {
    final client = ref.read(supabaseProvider);
    final user = client?.auth.currentUser;
    if (client == null || user == null) throw StateError('Authentification requise.');
    final order = await client
        .from('orders')
        .select('id,order_number,total,delivery_address')
        .eq('id', widget.orderId)
        .eq('customer_id', user.id)
        .single();
    final groups = await client
        .from('order_groups')
        .select('id,order_items(product_id,quantity,product_image_path)')
        .eq('order_id', widget.orderId);
    final payments = await client.rpc('get_customer_payment_status', params: {'p_order_id': widget.orderId});
    final payment = payments is List && payments.isNotEmpty ? Map<String, dynamic>.from(payments.first as Map) : null;

    final images = <(String?, String?)>[];
    var items = 0;
    for (final g in groups as List) {
      final rows = (g as Map)['order_items'];
      if (rows is! List) continue;
      for (final it in rows) {
        final m = it as Map;
        items += int.tryParse('${m['quantity']}') ?? 1;
        if (images.length < 3) images.add((m['product_id']?.toString(), m['product_image_path']?.toString()));
      }
    }
    return OrderPlacedSummary(
      orderId: widget.orderId,
      orderRef: formatOrderRef(order['order_number']),
      total: num.tryParse('${order['total']}') ?? 0,
      paymentText: placedPaymentText(payment?['provider']?.toString(), payment?['status']?.toString()),
      addressText: deliveryAddressText(order['delivery_address']),
      shopCount: groups.length,
      itemCount: items,
      images: images,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: FutureBuilder<OrderPlacedSummary>(
          future: _future,
          builder: (context, snap) {
            if (snap.hasError) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(friendlyError(snap.error), textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: () => setState(() => _future = _load()),
                      child: const Text('Réessayer'),
                    ),
                    TextButton(
                      onPressed: () => context.go('/orders/${widget.orderId}'),
                      child: const Text('Voir ma commande'),
                    ),
                  ]),
                ),
              );
            }
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            return OrderPlacedView(
              summary: snap.data!,
              onTrack: () => context.go('/orders/${widget.orderId}'),
              onContinue: () => context.go('/'),
            );
          },
        ),
      ),
    );
  }
}

/// Écran « Commande passée ! » : vignettes, message, récapitulatif, boutons.
class OrderPlacedView extends StatelessWidget {
  const OrderPlacedView({
    super.key,
    required this.summary,
    required this.onTrack,
    required this.onContinue,
  });

  final OrderPlacedSummary summary;
  final VoidCallback onTrack;
  final VoidCallback onContinue;

  @override
  Widget build(BuildContext context) {
    final s = summary;
    final theme = Theme.of(context);
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [AppColors.yellowSoft, AppColors.background],
        ),
      ),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 32, 20, 24),
        children: [
          _ThumbStack(images: s.images),
          const SizedBox(height: 20),
          Text.rich(
            TextSpan(children: [
              const TextSpan(text: 'Commande passée ! '),
              const WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: Icon(Icons.celebration, color: AppColors.yellowText),
              ),
            ]),
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          Text(placedSubtitle(s.shopCount),
              textAlign: TextAlign.center, style: const TextStyle(color: AppColors.textMuted)),
          const SizedBox(height: 20),
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
              child: Column(children: [
                Text('Récapitulatif', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                const Divider(height: 20),
                _Row('Total', fcfaText(s.total), bold: true),
                _Row('Paiement', s.paymentText),
                _Row('N° de commande', s.orderRef),
                _Row('Adresse', s.addressText),
                _Row(s.shopCount > 1 ? 'Boutiques' : 'Boutique', '${s.shopCount}'),
                _Row('Articles', '${s.itemCount}'),
              ]),
            ),
          ),
          const SizedBox(height: 24),
          Center(
            child: FilledButton.icon(
              key: const Key('placed-track'),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.yellow,
                foregroundColor: AppColors.onYellow,
                padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 14),
                shape: const StadiumBorder(),
              ),
              onPressed: onTrack,
              icon: const Icon(Icons.local_shipping_outlined),
              label: const Text('Suivre ma commande', style: TextStyle(fontWeight: FontWeight.w700)),
            ),
          ),
          const SizedBox(height: 12),
          Center(
            child: OutlinedButton(
              key: const Key('placed-continue'),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.ink,
                side: const BorderSide(color: AppColors.ink),
                padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 14),
                shape: const StadiumBorder(),
              ),
              onPressed: onContinue,
              child: const Text('Continuer mes achats'),
            ),
          ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row(this.label, this.value, {this.bold = false});

  final String label;
  final String value;
  final bool bold;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: const TextStyle(color: AppColors.textMuted)),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: bold ? FontWeight.w800 : FontWeight.w600),
            ),
          ),
        ]),
      );
}

/// Jusqu'à 3 vignettes d'articles, légèrement tournées, comme un éventail.
class _ThumbStack extends StatelessWidget {
  const _ThumbStack({required this.images});

  final List<(String?, String?)> images;

  @override
  Widget build(BuildContext context) {
    if (images.isEmpty) {
      return const Center(child: Icon(Icons.check_circle, color: AppColors.green, size: 80));
    }
    const angles = [-0.14, 0.0, 0.14];
    const offsets = [-64.0, 0.0, 64.0];
    final shown = images.take(3).toList();
    return SizedBox(
      height: 130,
      child: Stack(
        alignment: Alignment.center,
        children: [
          for (var i = 0; i < shown.length; i++)
            Transform.translate(
              offset: Offset(shown.length == 1 ? 0 : offsets[shown.length == 2 ? i * 2 : i] * 0.8, 0),
              child: Transform.rotate(
                angle: shown.length == 1 ? 0 : angles[shown.length == 2 ? i * 2 : i],
                child: Container(
                  padding: const EdgeInsets.all(5),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: const [BoxShadow(color: Color(0x22000000), blurRadius: 10, offset: Offset(0, 4))],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: ProductThumb(
                      productId: shown[i].$1,
                      imagePath: shown[i].$2,
                      fallback: Icons.shopping_bag_outlined,
                      size: 96,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
