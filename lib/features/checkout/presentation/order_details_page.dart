import '../../../core/orders/order_receipt_dialog.dart';
import '../../disputes/presentation/dispute_pages.dart';
import '../../../core/orders/order_refs.dart';
import '../../../core/format/fcfa_text.dart';
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/media/video_preview_controller_factory.dart';
import '../../../core/providers/repository_providers.dart';
import '../../relay/presentation/relay_picker.dart';
import 'widgets_delivery_code.dart';
import 'unpaid_countdown.dart';
import 'cod_confirm_card.dart';
import 'cancel_reason_banner.dart';
import '../friend_payment_share.dart';
import '../../shop_chat/presentation/shop_chat_pages.dart' show contactShop;
import 'package:flutter/services.dart';
import '../../cart/domain/cart_line.dart';
import '../models/delivery_address_format.dart';
import '../models/item_refund_selection.dart';
import '../../catalog/data/review_tags.dart';

class OrderDetailsPage extends ConsumerStatefulWidget {
  const OrderDetailsPage({required this.orderId, super.key});

  final String orderId;

  @override
  ConsumerState<OrderDetailsPage> createState() => _OrderDetailsPageState();
}

class _OrderDetailsPageState extends ConsumerState<OrderDetailsPage> {
  late Future<_OrderDetails> _future;
  RealtimeChannel? _orderChannel;
  // Client mémorisé à l'ouverture : dispose() ne doit pas relire `ref`.
  SupabaseClient? _client;

  @override
  void initState() {
    super.initState();
    _client = ref.read(supabaseProvider);
    _future = _load();
    _startRealtime();
  }

  Future<void> _startRealtime() async {
    final client = ref.read(supabaseProvider);
    if (client == null || client.auth.currentUser == null) return;

    // Packages are linked to an order through order_groups. Resolve the group
    // IDs once so package events can be scoped to this order, not every order
    // visible to the current customer.
    final orderGroupIds = <String>[];
    try {
      final rows = await client
          .from('order_groups')
          .select('id')
          .eq('order_id', widget.orderId);
      for (final row in rows as List) {
        final id = (row as Map)['id']?.toString();
        if (id != null && id.isNotEmpty) orderGroupIds.add(id);
      }
    } catch (_) {
      // The order and payment subscriptions below remain useful even if the
      // optional package subscription cannot be prepared.
    }

    if (!mounted) return;

    String? groupBuyId;
    try {
      final groupBuyRows = await client.rpc(
        'get_my_group_buy_order_status',
        params: {'p_order_id': widget.orderId},
      );
      if (groupBuyRows is List &&
          groupBuyRows.isNotEmpty &&
          groupBuyRows.first is Map) {
        groupBuyId =
            (groupBuyRows.first as Map)['group_buy_id']?.toString();
      }
    } catch (_) {
      // The order page remains usable if the optional group-buy RPC is absent.
    }

    if (!mounted) return;

    try {
      var channel = client
          .channel('order-payment-${widget.orderId}')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'payments',
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'order_id',
              value: widget.orderId,
            ),
            callback: (_) {
              if (!mounted) return;
              setState(() => _future = _load());
            },
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'orders',
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'id',
              value: widget.orderId,
            ),
            callback: (_) {
              if (!mounted) return;
              setState(() => _future = _load());
            },
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'order_groups',
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'order_id',
              value: widget.orderId,
            ),
            callback: (_) {
              if (!mounted) return;
              setState(() => _future = _load());
            },
          );

      if (groupBuyId != null && groupBuyId.isNotEmpty) {
        channel = channel.onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'group_buys',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'id',
            value: groupBuyId,
          ),
          callback: (_) {
            if (!mounted) return;
            setState(() => _future = _load());
          },
        );
      }

      for (final groupId in orderGroupIds) {
        channel = channel.onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'order_packages',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'order_group_id',
            value: groupId,
          ),
          callback: (_) {
            if (!mounted) return;
            setState(() => _future = _load());
          },
        );
      }

      _orderChannel = channel.subscribe();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Actualisation instantanée indisponible : $error. Utilisez Actualiser pour vérifier l’état.',
          ),
        ),
      );
    }
  }

  Future<void> _removeOrderChannelSafely(
    SupabaseClient client,
    RealtimeChannel channel,
  ) async {
    try {
      await client.removeChannel(channel);
    } catch (_) {
      // Channel cleanup is best-effort during navigation/disposal.
    }
  }

  @override
  void dispose() {
    final client = _client;
    final channel = _orderChannel;
    _orderChannel = null;
    if (client != null && channel != null) {
      unawaited(_removeOrderChannelSafely(client, channel));
    }
    super.dispose();
  }

  Future<_OrderDetails> _load() async {
    final client = ref.read(supabaseProvider);
    final user = client?.auth.currentUser;
    if (client == null || user == null) {
      throw StateError('Authentification requise.');
    }

    final order = await client
        .from('orders')
        .select(
          'id,order_number,status,subtotal,delivery_fee,discount_total,total,currency,delivery_address,created_at,review_deadline_at,completed_at,requested_delivery_at',
        )
        .eq('id', widget.orderId)
        .eq('customer_id', user.id)
        .single();

    Map<String, dynamic>? groupBuy;
    try {
      final groupBuyRows = await client.rpc(
        'get_my_group_buy_order_status',
        params: {'p_order_id': widget.orderId},
      );
      if (groupBuyRows is List &&
          groupBuyRows.isNotEmpty &&
          groupBuyRows.first is Map) {
        groupBuy = Map<String, dynamic>.from(groupBuyRows.first as Map);
      }
    } catch (_) {
      // Older databases without the optional group-buy migration still
      // keep the normal order-details screen usable.
    }

    final groups = await client
        .from('order_groups')
        .select(
          'id,shop_id,status,subtotal,shops(name),order_items(id,product_id,product_name,quantity,unit_price,total_price,restaurant_customizations,kitchen_note,product_image_path,product_description)',
        )
        .eq('order_id', widget.orderId)
        .order('created_at');

    var canCancel = false;
    try {
      canCancel = await client.rpc(
        'get_my_order_cancel_eligibility',
        params: {'p_order_id': widget.orderId},
      ) == true;
    } catch (_) {
      // Keep order details available on databases without the cancellation migration.
    }

    final returns = await client
        .from('returns')
        .select('id,order_item_id,reason,status,resolution,created_at')
        .eq('order_id', widget.orderId)
        .order('created_at', ascending: false);

    final disputes = await client
        .from('disputes')
        .select('id,reason,status,resolution,created_at,resolved_at')
        .eq('order_id', widget.orderId)
        .order('created_at', ascending: false);

    final refundRows = await client.rpc(
      'get_customer_refunds',
      params: {'p_order_id': widget.orderId},
    );

    final refunds = refundRows is List
        ? refundRows
            .map((row) => Map<String, dynamic>.from(row as Map))
            .toList()
        : const <Map<String, dynamic>>[];

    final paymentRows = await client.rpc(
      'get_customer_payment_status',
      params: {'p_order_id': widget.orderId},
    );

    final payment = paymentRows is List && paymentRows.isNotEmpty
        ? Map<String, dynamic>.from(paymentRows.first as Map)
        : null;

    final evidenceRaw = await client.rpc(
      'get_customer_delivery_evidence',
      params: {'p_order_id': widget.orderId},
    );
    final deliveryEvidence = <Map<String, dynamic>>[];
    if (evidenceRaw is List) {
      for (final rawEvidence in evidenceRaw) {
        final evidence = Map<String, dynamic>.from(rawEvidence as Map);
        final path = evidence['storage_path']?.toString();
        if (path != null && path.isNotEmpty) {
          try {
            evidence['signed_url'] = await client.storage
                .from('order-feedback-media')
                .createSignedUrl(path, 300);
          } catch (_) {}
        }
        deliveryEvidence.add(evidence);
      }
    }

    return _OrderDetails(
      order: Map<String, dynamic>.from(order),
      groups: (groups as List)
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList(),
      returns: (returns as List)
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList(),
      disputes: (disputes as List)
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList(),
      refunds: refunds,
      payment: payment,
      deliveryEvidence: deliveryEvidence,
      groupBuy: groupBuy,
      canCancel: canCancel,
    );
  }

  Future<void> _cancelOrder() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;

    final reasons = <String>[
      'Je n’ai pas réussi à compléter le regroupement',
      'J’ai changé d’avis',
      'J’ai commandé par erreur',
      'Le délai de préparation est trop long',
      'Je ne souhaite plus acheter cet article',
      'Autre motif',
    ];
    var selectedReason = reasons.first;
    final commentController = TextEditingController();

    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Annuler ma commande'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Pourquoi souhaitez-vous annuler cette commande ?'),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: selectedReason,
                  isExpanded: true,
                  items: reasons
                      .map((reason) => DropdownMenuItem(
                            value: reason,
                            child: Text(reason),
                          ))
                      .toList(),
                  onChanged: (value) {
                    if (value != null) {
                      setDialogState(() => selectedReason = value);
                    }
                  },
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: commentController,
                  maxLines: 3,
                  maxLength: 500,
                  decoration: const InputDecoration(
                    labelText: 'Commentaire (facultatif)',
                    hintText: 'Expliquez votre situation…',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'L’annulation est possible uniquement avant la récupération du colis par le livreur. Le remboursement sera suivi séparément.',
                  style: TextStyle(fontSize: 12),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Retour'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, {
                'reason': selectedReason,
                'comment': commentController.text.trim(),
              }),
              child: const Text('Confirmer l’annulation'),
            ),
          ],
        ),
      ),
    );
    commentController.dispose();
    if (!mounted || result == null) return;

    final fullReason = [
      result['reason'] ?? '',
      if ((result['comment'] ?? '').isNotEmpty) result['comment']!,
    ].where((part) => part.isNotEmpty).join(' — ');

    try {
      await client.rpc(
        'cancel_customer_order_before_pickup',
        params: {
          'p_order_id': widget.orderId,
          'p_reason': fullReason,
        },
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Commande annulée. Le remboursement éventuel est en cours de traitement.',
          ),
        ),
      );
      setState(() => _future = _load());
    } catch (error) {
      if (!mounted) return;
      final message = error.toString().contains('order_already_picked_up')
          ? 'Le colis a déjà été récupéré par le livreur. L’annulation n’est plus possible.'
          : 'Annulation impossible. Vérifiez le statut de la commande et réessayez.';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    }
  }

  Future<void> _shareGroupBuy(Map<String, dynamic> groupBuy) async {
    final productId = groupBuy['product_id']?.toString();
    if (productId == null || productId.isEmpty) return;

    final origin = Uri.base.origin;
    final base = origin.startsWith('http')
        ? origin
        : 'https://marketplace-multiservices-burkina.vercel.app';
    final link = Uri.parse(base).replace(path: '/products/$productId').toString();
    final title = groupBuy['group_title']?.toString() ?? 'cet produit';
    final price = groupBuy['group_price']?.toString() ?? '';
    final message =
        'Un regroupement est en cours pour $title au prix de $price XOF sur Marketplace Burkina : $link';

    await Clipboard.setData(ClipboardData(text: message));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Lien copié. Vous pouvez partager le regroupement.')),
    );

    try {
      final whatsapp = Uri.https('wa.me', '/', {'text': message});
      await launchUrl(whatsapp, mode: LaunchMode.externalApplication);
    } catch (_) {
      // The invitation text stays available in the clipboard.
    }
  }

  Widget _groupBuyCard(Map<String, dynamic> groupBuy) {
    final buyers = int.tryParse(groupBuy['paid_buyers']?.toString() ?? '') ?? 0;
    final minimum = int.tryParse(groupBuy['minimum_buyers']?.toString() ?? '') ?? 4;
    final missing = (minimum - buyers).clamp(0, minimum);
    final status = groupBuy['group_status']?.toString() ?? 'OPEN';
    final orderStatus = groupBuy['order_status']?.toString() ?? '';
    final success = status == 'SUCCESS' || buyers >= minimum;
    final cancelled = orderStatus == 'CANCELLED';
    final failed = status == 'FAILED';
    final deadline = DateTime.tryParse(
      groupBuy['group_deadline_at']?.toString() ?? '',
    );
    final activityRaw = groupBuy['activity'];
    final activity = activityRaw is List
        ? activityRaw.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList()
        : const <Map<String, dynamic>>[];

    final title = orderStatus == 'PENDING_PAYMENT'
        ? 'Paiement du regroupement en attente'
        : cancelled
            ? 'Commande groupée annulée'
            : success
                ? 'Regroupement réussi'
                : failed
                    ? 'Regroupement terminé'
                    : 'Votre commande groupée est en attente';

    return Card(
      color: Theme.of(context).colorScheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  success ? Icons.check_circle : failed ? Icons.info_outline : Icons.groups_outlined,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (orderStatus == 'PENDING_PAYMENT')
              const Text('Finalisez le paiement pour confirmer votre achat groupé.')
            else if (cancelled)
              const Text('Cette commande a été annulée. Consultez la section Remboursements pour suivre la restitution du paiement.')
            else if (success)
              const Text('Le minimum de quatre acheteurs payants est atteint. Votre commande groupée est validée.')
            else if (failed)
              const Text('Le regroupement n’a pas atteint le minimum. Le remboursement est suivi dans la section Remboursements.')
            else ...[
              Text('Il manque $missing acheteur(s). Objectif : $minimum acheteurs payants.'),
              const SizedBox(height: 8),
              LinearProgressIndicator(
                value: minimum <= 0 ? 0 : (buyers / minimum).clamp(0, 1).toDouble(),
                minHeight: 8,
                borderRadius: BorderRadius.circular(8),
              ),
              const SizedBox(height: 8),
              Text(
                deadline == null
                    ? 'Le délai de 48 heures commence au premier paiement confirmé.'
                    : 'Échéance : ${deadline.toLocal()}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (activity.isNotEmpty) ...[
                const Divider(height: 18),
                const Text('Activité des acheteurs'),
                for (final entry in activity.take(4))
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const CircleAvatar(
                      radius: 15,
                      child: Icon(Icons.person_outline, size: 17),
                    ),
                    title: Text(entry['label']?.toString() ?? 'Acheteur confirmé'),
                    subtitle: Text(entry['paid_at']?.toString() ?? ''),
                    trailing: const Icon(Icons.check_circle, color: Colors.green, size: 18),
                  ),
              ],
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () => _shareGroupBuy(groupBuy),
                  icon: const Icon(Icons.share_outlined),
                  label: const Text('Partager le produit'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<String?> _pickProvider(Map<String, dynamic>? payment) async {
    final provider = payment?['provider']?.toString();
    if (provider == 'WAVE' || provider == 'CINETPAY') return provider;
    return showDialog<String>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: const Text('Choisir le paiement'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialogContext, 'CINETPAY'),
            child: const Text('Orange Money / Moov Money'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialogContext, 'WAVE'),
            child: const Text('Wave'),
          ),
        ],
      ),
    );
  }

  Future<void> _resumePayment(Map<String, dynamic>? payment) async {
    final selected = await _pickProvider(payment);
    if (!mounted || selected == null) return;

    try {
      final repo = ref.read(checkoutRepositoryProvider);
      if (repo == null) throw StateError('Service de paiement indisponible.');
      final session = await repo.createPaymentSession(
        orderId: widget.orderId,
        provider: selected,
      );
      if (!mounted) return;

      final url = session['checkout_url']?.toString().trim();
      if (url == null || url.isEmpty) {
        throw StateError('Lien de paiement indisponible.');
      }
      final paymentUri = Uri.tryParse(url);
      if (paymentUri == null ||
          paymentUri.scheme.toLowerCase() != 'https' ||
          paymentUri.host.isEmpty ||
          paymentUri.userInfo.isNotEmpty) {
        throw StateError(
          'Adresse de paiement invalide : une URL HTTPS sécurisée est requise.',
        );
      }
      final opened = await launchUrl(
        paymentUri,
        mode: LaunchMode.externalApplication,
      );
      if (!opened) throw StateError('Impossible d’ouvrir le guichet.');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Guichet de paiement ouvert.')),
      );
      setState(() => _future = _load());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Paiement impossible : $error')),
      );
    }
  }

  /// Copie un message avec le lien de paiement de la commande, puis ouvre
  /// WhatsApp : l'acheteur choisit lui-même l'ami, l'app ne voit aucun numéro.
  Future<void> _shareForFriend(
    Map<String, dynamic>? payment,
    String orderRef,
  ) async {
    final selected = await _pickProvider(payment);
    if (!mounted || selected == null) return;

    try {
      final repo = ref.read(checkoutRepositoryProvider);
      if (repo == null) throw StateError('Service de paiement indisponible.');
      final session = await repo.createPaymentSession(
        orderId: widget.orderId,
        provider: selected,
      );
      if (!mounted) return;

      final paymentUri = safePaymentUri(session['checkout_url']?.toString());
      if (paymentUri == null) {
        throw StateError('Lien de paiement indisponible.');
      }
      final message = friendPaymentMessage(
        orderRef: orderRef,
        paymentUri: paymentUri,
      );
      await Clipboard.setData(ClipboardData(text: message));
      if (!mounted) return;

      final opened = await launchUrl(
        whatsappShareUri(message),
        mode: LaunchMode.externalApplication,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            opened
                ? 'Message prêt dans WhatsApp : choisissez votre ami.'
                : 'Message copié : envoyez-le à votre ami pour qu’il paye.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Partage impossible : $error')),
      );
    }
  }

  Future<void> _requestRefund(List<Map<String, dynamic>> groups) async {
    final selection = ItemRefundSelection(RefundableItem.fromGroups(groups));
    if (selection.items.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Aucun article remboursable sur cette commande.'),
        ),
      );
      return;
    }
    final reasonController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Demander un remboursement'),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView(
              shrinkWrap: true,
              children: [
                const Text('Choisissez les articles et quantités concernés.'),
                const SizedBox(height: 8),
                for (final item in selection.items)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(item.name),
                    subtitle: Text(
                      '${item.shopName != null ? '${item.shopName} • ' : ''}'
                      '${item.quantity} acheté(s) • ${item.lineTotal} F',
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Retirer',
                          onPressed: selection.quantityOf(item.orderItemId) > 0
                              ? () => setDialogState(() => selection.setQuantity(
                                    item.orderItemId,
                                    selection.quantityOf(item.orderItemId) - 1,
                                  ))
                              : null,
                          icon: const Icon(Icons.remove_circle_outline),
                        ),
                        Text('${selection.quantityOf(item.orderItemId)}'),
                        IconButton(
                          tooltip: 'Ajouter',
                          onPressed: selection.quantityOf(item.orderItemId) < item.quantity
                              ? () => setDialogState(() => selection.setQuantity(
                                    item.orderItemId,
                                    selection.quantityOf(item.orderItemId) + 1,
                                  ))
                              : null,
                          icon: const Icon(Icons.add_circle_outline),
                        ),
                      ],
                    ),
                  ),
                const Divider(),
                Text(
                  'Montant estimé : ${selection.estimatedTotal} F',
                  style: Theme.of(dialogContext).textTheme.titleMedium,
                ),
                const Text(
                  'Le montant exact est calculé par la plateforme. '
                  'Les frais de livraison sont traités par le support si besoin.',
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: reasonController,
                  maxLines: 3,
                  maxLength: 1000,
                  decoration: const InputDecoration(labelText: 'Motif'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Annuler'),
            ),
            FilledButton(
              onPressed: selection.isEmpty ? null : () => Navigator.pop(dialogContext, true),
              child: const Text('Envoyer'),
            ),
          ],
        ),
      ),
    );
    final reason = reasonController.text.trim();
    reasonController.dispose();
    if (!mounted || confirmed != true || selection.isEmpty) return;

    try {
      final client = ref.read(supabaseProvider);
      if (client == null) throw StateError('Service indisponible.');
      await client.rpc('request_item_refund', params: {
        'p_order_id': widget.orderId,
        'p_items': selection.toPayload(),
        'p_reason': reason.isEmpty ? null : reason,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Demande de remboursement envoyée.')),
      );
      setState(() => _future = _load());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Remboursement refusé : $error')),
      );
    }
  }

  Future<void> _openDispute() async {
    final controller = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Ouvrir un litige'),
        content: TextField(
          controller: controller,
          maxLines: 5,
          decoration: const InputDecoration(
            labelText: 'Motif',
            hintText: 'Expliquez le problème rencontré...',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () {
              if (controller.text.trim().isNotEmpty) {
                Navigator.pop(dialogContext, controller.text.trim());
              }
            },
            child: const Text('Ouvrir'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (!mounted || reason == null) return;

    try {
      final client = ref.read(supabaseProvider);
      if (client == null) throw StateError('Service indisponible.');
      final id = await client.rpc(
        'open_dispute',
        params: {
          'p_order_id': widget.orderId,
          'p_reason': reason,
          'p_against_user_id': null,
        },
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Litige créé : $id')),
      );
      setState(() => _future = _load());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Litige refusé : $error')));
    }
  }

  Future<void> _openReturn(String itemId) async {
    final controller = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Demander un retour'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Retour possible dans les 7 jours suivant la livraison, si l’article est en bon état. '
              'Un article en mauvais état n’est pas accepté. Les frais de retour sont à votre charge.',
              style: TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              maxLines: 5,
              decoration: const InputDecoration(
                labelText: 'Motif du retour',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () {
              if (controller.text.trim().isNotEmpty) {
                Navigator.pop(dialogContext, controller.text.trim());
              }
            },
            child: const Text('Envoyer'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (!mounted || reason == null) return;

    try {
      final client = ref.read(supabaseProvider);
      if (client == null) throw StateError('Service indisponible.');
      final id = await client.rpc(
        'open_return',
        params: {
          'p_order_id': widget.orderId,
          'p_order_item_id': itemId,
          'p_reason': reason,
        },
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Retour demandé : $id')),
      );
      setState(() => _future = _load());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(returnErrorLabel(error))));
    }
  }

  Future<void> _confirmReceipt() async {
    final client = ref.read(supabaseProvider);
    if (client == null) {
      _showReviewMessage('Service indisponible. Réessayez plus tard.');
      return;
    }

    try {
      await client.rpc(
        'confirm_customer_order_received',
        params: {'p_order_id': widget.orderId},
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Réception confirmée. Vous pouvez maintenant évaluer vos articles.',
          ),
        ),
      );
      setState(() => _future = _load());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Impossible de confirmer la réception : $error'),
        ),
      );
    }
  }

  Future<void> _review(String productId, String shopId) async {
    final form = await showDialog<_ReviewForm>(
      context: context,
      builder: (_) => const _ReviewDialog(),
    );
    if (!mounted || form == null) return;

    final client = ref.read(supabaseProvider);
    final user = client?.auth.currentUser;
    if (client == null || user == null) {
      _showReviewMessage('Session indisponible. Votre avis n’a pas été envoyé.');
      return;
    }

    Uint8List? mediaBytes;
    if (form.media != null) {
      final maxBytes = form.mediaType == 'VIDEO'
          ? 20 * 1024 * 1024
          : 5 * 1024 * 1024;
      final fileSize = await form.media!.length();
      if (fileSize <= 0 || fileSize > maxBytes) {
        _showReviewMessage(
          form.mediaType == 'VIDEO'
              ? 'La vidéo doit faire au maximum 20 Mo.'
              : 'La photo doit faire au maximum 5 Mo.',
        );
        return;
      }
      mediaBytes = await form.media!.readAsBytes();
      if (mediaBytes.isEmpty || mediaBytes.length > maxBytes) {
        _showReviewMessage(
          form.mediaType == 'VIDEO'
              ? 'La vidéo doit faire au maximum 20 Mo.'
              : 'La photo doit faire au maximum 5 Mo.',
        );
        return;
      }
    }

    dynamic createdReviewId;
    String? uploadedPath;
    try {
      createdReviewId = await client.rpc(
        'create_review',
        params: {
          'p_product_id': productId,
          'p_shop_id': shopId,
          'p_rating': form.rating,
          'p_body': form.body,
          'p_issue_codes': form.issueCodes,
        },
      );

      if (form.praiseTags.isNotEmpty && createdReviewId != null) {
        try {
          await client.rpc('set_review_praise_tags', params: {
            'p_review_id': createdReviewId.toString(),
            'p_tags': form.praiseTags,
          });
        } catch (_) {
          // Les points forts sont un plus : l'avis reste envoyé sans eux.
        }
      }

      if (form.media != null && mediaBytes != null) {
        final sourceExtension = form.media!.name.contains('.')
            ? form.media!.name.split('.').last.toLowerCase()
            : '';
        const mimeByExtension = {
          'jpg': 'image/jpeg',
          'jpeg': 'image/jpeg',
          'png': 'image/png',
          'webp': 'image/webp',
          'heic': 'image/heic',
          'mp4': 'video/mp4',
          'mov': 'video/quicktime',
        };
        const extensionByMime = {
          'image/jpeg': 'jpg',
          'image/png': 'png',
          'image/webp': 'webp',
          'image/heic': 'heic',
          'video/mp4': 'mp4',
          'video/quicktime': 'mov',
        };
        final mime = form.media!.mimeType?.toLowerCase() ??
            mimeByExtension[sourceExtension];
        final allowedMimes = form.mediaType == 'VIDEO'
            ? const {'video/mp4', 'video/quicktime'}
            : const {
                'image/jpeg',
                'image/png',
                'image/webp',
                'image/heic',
              };
        if (mime == null || !allowedMimes.contains(mime)) {
          throw StateError('Format du média non pris en charge.');
        }
        final extension = extensionByMime[mime]!;
        uploadedPath =
            '${user.id}/reviews/${createdReviewId}_${DateTime.now().microsecondsSinceEpoch}.$extension';
        await client.storage.from('order-feedback-media').uploadBinary(
          uploadedPath,
          mediaBytes,
          fileOptions: FileOptions(contentType: mime, upsert: false),
        );
        await client.rpc('attach_review_media', params: {
          'p_review_id': createdReviewId.toString(),
          'p_storage_path': uploadedPath,
          'p_media_type': form.mediaType,
          'p_duration_seconds': form.durationSeconds,
        });
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Avis envoyé pour modération${form.media == null ? '.' : ' avec média.'}',
          ),
        ),
      );
    } catch (error) {
      if (uploadedPath != null) {
        try {
          await client.storage.from('order-feedback-media').remove([uploadedPath]);
        } catch (_) {}
      }
      if (!mounted) return;
      final message = createdReviewId != null
          ? 'Avis enregistré, mais le média n’a pas pu être associé. Contactez le support si nécessaire.'
          : 'Avis non envoyé : $error';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    }
  }

  String _statusLabel(String? raw) {
    switch (raw) {
      case 'PENDING_PAYMENT':
        return 'Paiement en attente';
      case 'PAID':
        return 'Paiement confirmé';
      case 'CONFIRMED':
        return 'Commande confirmée';
      case 'PREPARING':
        return 'En cours de préparation';
      case 'READY_FOR_PICKUP':
        return 'Prête à être récupérée';
      case 'PARTIALLY_FULFILLED':
        return 'Commande partiellement traitée';
      case 'IN_TRANSIT':
        return 'En cours de livraison';
      case 'DELIVERED':
        return 'Livrée';
      case 'CANCELLED':
        return 'Annulée';
      case 'REFUNDED':
        return 'Remboursée';
      case 'DISPUTED':
        return 'En litige';
      default:
        return (raw ?? 'Statut inconnu').replaceAll('_', ' ');
    }
  }

  Future<void> _cancelUnpaid() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Annuler cette commande ?'),
        content: const Text(
          'Elle n’est pas encore payée. Les articles seront remis en stock.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Non')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Annuler la commande')),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    try {
      await client.rpc('cancel_unpaid_order', params: {'p_order_id': widget.orderId});
      if (!mounted) return;
      setState(() => _future = _load());
      _showReviewMessage('Commande annulée.');
    } catch (_) {
      _showReviewMessage('Annulation impossible : un paiement est peut-être en cours.');
    }
  }

  Future<void> _reorder() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    try {
      final r = await client.rpc('reorder', params: {'p_order_id': widget.orderId});
      final added = r is Map ? (int.tryParse('${r['added']}') ?? 0) : 0;
      final skipped = r is Map ? (int.tryParse('${r['skipped']}') ?? 0) : 0;
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(reorderMessage(added, skipped)),
        action: added > 0 ? SnackBarAction(label: 'Panier', onPressed: () => context.push('/cart')) : null,
      ));
    } catch (e) {
      _showReviewMessage('Impossible de recommander : $e');
    }
  }

  void _showReviewMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Détail de la commande'),
        actions: [
          IconButton(
            tooltip: 'Commander à nouveau',
            onPressed: _reorder,
            icon: const Icon(Icons.replay),
          ),
          IconButton(
            tooltip: 'Reçu',
            onPressed: () => showOrderReceipt(context, ref, widget.orderId),
            icon: const Icon(Icons.receipt_long_outlined),
          ),
          IconButton(
            onPressed: () => setState(() => _future = _load()),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: FutureBuilder<_OrderDetails>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Text('Erreur : ${snapshot.error}'),
              ),
            );
          }

          final data = snapshot.data;
          if (data == null) return const SizedBox.shrink();

          final order = data.order;
          final status = order['status']?.toString() ?? '-';
          final delivered = status == 'DELIVERED';
          final reviewDeadline = DateTime.tryParse(order['review_deadline_at']?.toString() ?? '');
          final reviewOpen = delivered && reviewDeadline != null && DateTime.now().isBefore(reviewDeadline);
          final canConfirmReceipt = reviewOpen && order['completed_at'] == null;
          final cod = data.payment?['provider']?.toString() == 'CASH_ON_DELIVERY';
          final displayStatus = order['completed_at'] != null
              ? 'Commande terminée'
              : cod && status == 'PAID'
                  ? 'En attente de paiement · à payer à la livraison'
                  : _statusLabel(status);

          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              _StatusBanner(
                status: order['completed_at'] != null ? 'COMPLETED' : status,
                label: displayStatus,
                address: order['delivery_address'] is Map
                    ? (order['delivery_address'] as Map)['address_line']?.toString()
                    : order['delivery_address']?.toString(),
              ),
              if (cod && status == 'PAID') CodConfirmCard(orderId: widget.orderId),
              const SizedBox(height: 8),
              Card(
                child: ListTile(
                  leading: const CircleAvatar(
                    child: Icon(Icons.receipt_long_outlined),
                  ),
                  title: Text(widget.orderId),
                  subtitle: Text(
                    '$displayStatus • ${order['created_at']?.toString() ?? ''}',
                  ),
                  trailing: Text(
                    fcfaText(order['total']),
                  ),
                ),
              ),
              if (canConfirmReceipt) ...[
                const SizedBox(height: 10),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Votre colis est indiqué comme livré.',
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'Confirmez sa réception pour accéder à l’évaluation de vos articles.',
                        ),
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            onPressed: _confirmReceipt,
                            icon: const Icon(Icons.check_circle_outline),
                            label: const Text('Confirmer la réception'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              if (data.groupBuy != null) _groupBuyCard(data.groupBuy!),
              if (data.canCancel) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _cancelOrder,
                  icon: const Icon(Icons.cancel_outlined),
                  label: const Text('Annuler ma commande'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.error,
                  ),
                ),
              ],
              Card(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                  child: Column(
                    children: [
                      if (order['order_number'] != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Row(
                            children: [
                              const Expanded(child: Text('Numéro')),
                              SelectableText(formatOrderRef(order['order_number']),
                                  style: const TextStyle(fontWeight: FontWeight.w700)),
                              IconButton(
                                tooltip: 'Copier le numéro',
                                visualDensity: VisualDensity.compact,
                                icon: const Icon(Icons.copy, size: 18),
                                onPressed: () async {
                                  await Clipboard.setData(ClipboardData(
                                      text: formatOrderRef(order['order_number'])));
                                  if (!context.mounted) return;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(content: Text('Numéro copié.')));
                                },
                              ),
                            ],
                          ),
                        ),
                      if (order['requested_delivery_at'] != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Row(
                            children: [
                              const Icon(Icons.schedule, size: 18, color: Color(0xFF1A9A3C)),
                              const SizedBox(width: 6),
                              const Expanded(child: Text('Livraison souhaitée')),
                              Text(
                                formatRequestedDelivery(order['requested_delivery_at']),
                                style: const TextStyle(fontWeight: FontWeight.w700),
                              ),
                            ],
                          ),
                        ),
                      for (final line in [
                        ('Articles', order['subtotal']),
                        ('Livraison', order['delivery_fee']),
                        if ((num.tryParse('${order['discount_total']}') ?? 0) > 0)
                          ('Remise coupon', -(num.tryParse('${order['discount_total']}') ?? 0)),
                        ('Total payé', order['total']),
                      ])
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Row(
                            children: [
                              Expanded(child: Text(line.$1)),
                              Text(fcfaText(line.$2),
                                  style: TextStyle(
                                    fontWeight: line.$1 == 'Total payé'
                                        ? FontWeight.w700
                                        : FontWeight.normal,
                                  )),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              DeliveryQrCard(orderId: widget.orderId),
              if (data.payment != null)
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.payment_outlined),
                    title: const Text('Paiement'),
                    subtitle: Text(paymentLabel(
                      data.payment!['provider']?.toString(),
                      data.payment!['status']?.toString(),
                    )),
                    trailing: Text(
                      fcfaText(data.payment!['amount']),
                    ),
                  ),
                ),
              if (status == 'CANCELLED') ...[
                const SizedBox(height: 8),
                CancelReasonBanner(orderId: widget.orderId),
              ],
              if (status == 'PENDING_PAYMENT') ...[
                if (DateTime.tryParse(order['created_at']?.toString() ?? '') != null) ...[
                  const SizedBox(height: 8),
                  UnpaidCountdown(
                    createdAt:
                        DateTime.parse(order['created_at'].toString()).toLocal(),
                    onExpired: () {
                      if (!mounted) return;
                      Future<void>.delayed(const Duration(minutes: 6), () {
                        if (mounted) setState(() => _future = _load());
                      });
                    },
                  ),
                ],
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: () => _resumePayment(data.payment),
                  icon: const Icon(Icons.payment_outlined),
                  label: const Text('Reprendre le paiement'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () => _shareForFriend(
                    data.payment,
                    formatOrderRef(order['order_number']),
                  ),
                  icon: const Icon(Icons.group_add_outlined),
                  label: const Text('Faire payer un ami'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _cancelUnpaid,
                  icon: const Icon(Icons.cancel_outlined),
                  label: const Text('Annuler la commande'),
                ),
              ],
              if ((order['delivery_address'] as dynamic) != null)
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.location_on_outlined),
                    title: const Text('Adresse de livraison'),
                    subtitle: Text(deliveryAddressText(order['delivery_address'])),
                  ),
                ),
              for (final group in data.groups) ...[
                const SizedBox(height: 8),
                Card(
                  child: ExpansionTile(
                    title: InkWell(
                      onTap: (group['shop_id']?.toString() ?? '').isEmpty
                          ? null
                          : () => context.push('/boutique/${group['shop_id']}'),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.storefront_outlined, size: 18),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              group['shops'] is Map
                                  ? (group['shops']['name']?.toString() ?? 'Boutique')
                                  : 'Boutique',
                              style: const TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                          const Icon(Icons.chevron_right, size: 18),
                        ],
                      ),
                    ),
                    subtitle: Text(
                      '${_statusLabel(group['status']?.toString())} • ${fcfaText(group['subtotal'])}',
                    ),
                    children: [
                      if ((group['shop_id']?.toString() ?? '').isNotEmpty)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            icon: const Icon(Icons.chat_bubble_outline),
                            label: const Text('Contacter la boutique'),
                            onPressed: () => contactShop(
                              context,
                              ref,
                              shopId: group['shop_id'].toString(),
                              shopName: group['shops'] is Map
                                  ? (group['shops']['name']?.toString() ?? 'la boutique')
                                  : 'la boutique',
                            ),
                          ),
                        ),
                      ..._items(
                        group: group,
                        delivered: group['status']?.toString() == 'DELIVERED',
                        reviewOpen: reviewOpen,
                        onReturn: _openReturn,
                        onReview: _review,
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 12),
              if (status != 'CANCELLED' && status != 'REFUNDED' && !delivered)
                RelayPickerCard(orderId: widget.orderId),
              if (status != 'CANCELLED' &&
                  status != 'REFUNDED' &&
                  status != 'PENDING_PAYMENT')
                OutlinedButton.icon(
                  onPressed: () =>
                      context.push('/delivery/${widget.orderId}'),
                  icon: const Icon(Icons.local_shipping_outlined),
                  label: const Text('Suivre la livraison'),
                ),
              if (reviewDeadline != null && delivered) ...[
                const SizedBox(height: 8),
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.star_outline),
                    title: Text(reviewOpen ? 'Avis possible jusqu’au' : 'Délai d’avis terminé'),
                    subtitle: Text(reviewDeadline.toLocal().toString()),
                  ),
                ),
              ],
              if (delivered || order['completed_at'] != null)
                _CourierRatingPrompt(orderId: widget.orderId),
              if (data.deliveryEvidence.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  'Preuve de remise du colis',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                ...data.deliveryEvidence.map((evidence) {
                  final url = evidence['signed_url']?.toString();
                  return Card(
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Photo du colis livré'),
                          if (url != null && url.isNotEmpty)
                            ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: Image.network(
                                url,
                                height: 180,
                                width: double.infinity,
                                fit: BoxFit.contain,
                                errorBuilder: (_, _, _) =>
                                    const Text('Photo indisponible.'),
                              ),
                            )
                          else
                            const Text('Photo indisponible.'),
                          Text(evidence['created_at']?.toString() ?? ''),
                        ],
                      ),
                    ),
                  );
                }),
              ],
              if (delivered) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _openDispute,
                  icon: const Icon(Icons.gavel_outlined),
                  label: const Text('Ouvrir un litige'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () => _requestRefund(data.groups),
                  icon: const Icon(Icons.currency_exchange_outlined),
                  label: const Text('Demander un remboursement'),
                ),
              ],
              if (data.returns.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(
                  'Retours',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                ...data.returns.map(
                  (row) => ListTile(
                    leading: const Icon(Icons.assignment_return_outlined),
                    title: Text(row['reason']?.toString() ?? '-'),
                    subtitle: Text(row['status']?.toString() ?? '-'),
                  ),
                ),
              ],
              if (data.refunds.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(
                  'Remboursements',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                ...data.refunds.map(
                  (row) => ListTile(
                    leading: const Icon(Icons.currency_exchange_outlined),
                    title: Text(
                      fcfaText(row['amount']),
                    ),
                    subtitle: Text(
                      '${row['status']?.toString() ?? '-'} • ${row['reason']?.toString() ?? ''}',
                    ),
                  ),
                ),
              ],
              if (data.disputes.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(
                  'Litiges',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                ...data.disputes.map(
                  (row) => ListTile(
                    leading: const Icon(Icons.gavel_outlined),
                    title: Text(row['reason']?.toString() ?? '-'),
                    subtitle: Text(
                      (disputeStatusLabels[row['status']] ?? row['status']?.toString() ?? '-') +
                          (row['resolution'] == null ? '' : '\nDécision : ${row['resolution']}'),
                    ),
                    trailing: const Icon(Icons.forum_outlined),
                    onTap: () => context.push('/litiges/${row['id']}'),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Future<String?> _imageFuture(String? path) {
    if (path == null || path.isEmpty) return Future.value(null);
    final catalog = ref.read(catalogRepositoryProvider);
    return catalog == null ? Future.value(null) : catalog.productImageUrl(path);
  }

  /// Fiche de l'article telle qu'au moment de l'achat : preuve en cas de litige.
  void _showSnapshot(Map<String, dynamic> item) {
    final description = item['product_description']?.toString() ?? '';
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Fiche de l’article à l’achat',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              const Text(
                'Cette fiche est conservée telle qu’elle était au moment de votre achat. '
                'Elle sert de preuve en cas de litige.',
                style: TextStyle(color: Color(0xFF8C8C8C)),
              ),
              const SizedBox(height: 12),
              Center(
                child: _SnapshotImage(
                  path: item['product_image_path']?.toString(),
                  future: _imageFuture(item['product_image_path']?.toString()),
                  size: 180,
                ),
              ),
              const SizedBox(height: 12),
              Text(item['product_name']?.toString() ?? 'Article',
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Text('Prix payé : ${fcfaText(item['unit_price'])} l’unité'),
              Text('Quantité : ${item['quantity'] ?? 0}'),
              Text('Total : ${fcfaText(item['total_price'])}'),
              if (description.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(description),
              ],
              if (orderItemDetails(item).isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(orderItemDetails(item)),
              ],
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _items({
    required Map<String, dynamic> group,
    required bool delivered,
    required bool reviewOpen,
    required Future<void> Function(String itemId) onReturn,
    required Future<void> Function(String productId, String shopId) onReview,
  }) {
    final raw = group['order_items'];
    final items = raw is List
        ? raw
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .toList()
        : const <Map<String, dynamic>>[];

    final shopId = group['shop_id']?.toString() ?? '';

    return items.map((item) {
      final itemId = item['id']?.toString() ?? '';
      final productId = item['product_id']?.toString() ?? '';

      return ListTile(
        onTap: () => _showSnapshot(item),
        leading: _SnapshotImage(
          path: item['product_image_path']?.toString(),
          future: _imageFuture(item['product_image_path']?.toString()),
        ),
        title: Text(item['product_name']?.toString() ?? 'Article'),
        subtitle: Text(
          'Quantité : ${item['quantity']?.toString() ?? '0'} • ${fcfaText(item['unit_price'])} l’unité • ${fcfaText(item['total_price'])}'
          '${orderItemDetails(item).isEmpty ? '' : '\n${orderItemDetails(item)}'}',
        ),
        trailing: delivered
            ? Wrap(
                spacing: 4,
                children: [
                  if (reviewOpen)
                    TextButton.icon(
                      onPressed: productId.isNotEmpty && shopId.isNotEmpty
                          ? () => onReview(productId, shopId)
                          : null,
                      icon: const Icon(Icons.star_outline, size: 18),
                      label: const Text('Noter'),
                    ),
                  PopupMenuButton<String>(
                    onSelected: (value) {
                      if (value == 'return' && itemId.isNotEmpty) {
                        onReturn(itemId);
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: 'return',
                        child: Text('Demander un retour'),
                      ),
                    ],
                  ),
                ],
              )
            : null,
      );
    }).toList();
  }
}

class _OrderDetails {
  const _OrderDetails({
    required this.order,
    required this.groups,
    required this.returns,
    required this.disputes,
    required this.payment,
    required this.refunds,
    required this.deliveryEvidence,
    this.groupBuy,
    required this.canCancel,
  });

  final Map<String, dynamic> order;
  final List<Map<String, dynamic>> groups;
  final List<Map<String, dynamic>> returns;
  final List<Map<String, dynamic>> disputes;
  final Map<String, dynamic>? payment;
  final List<Map<String, dynamic>> refunds;
  final List<Map<String, dynamic>> deliveryEvidence;
  final Map<String, dynamic>? groupBuy;
  final bool canCancel;
}

class _ReviewForm {
  const _ReviewForm({
    required this.rating,
    required this.body,
    this.media,
    this.mediaType,
    this.durationSeconds,
    required this.issueCodes,
    this.praiseTags = const [],
  });

  final int rating;
  final List<String> praiseTags;
  final String body;
  final List<String> issueCodes;
  final XFile? media;
  final String? mediaType;
  final num? durationSeconds;
}

class _ReviewDialog extends StatefulWidget {
  const _ReviewDialog();

  @override
  State<_ReviewDialog> createState() => _ReviewDialogState();
}

class _ReviewDialogState extends State<_ReviewDialog> {
  int rating = 5;
  final body = TextEditingController();
  XFile? media;
  String? mediaType;
  num? durationSeconds;
  final Set<String> issueCodes = {};
  final Set<String> praiseTags = {};

  void _togglePraise(String code, bool selected) {
    if (selected && praiseTags.length >= maxPraiseTags) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Choisissez au maximum 4 points forts.')),
      );
      return;
    }
    setState(() {
      selected ? praiseTags.add(code) : praiseTags.remove(code);
    });
  }

  void _toggleIssue(String code, bool selected) {
    if (selected && issueCodes.length >= 5) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Vous pouvez signaler au maximum 5 problèmes.')),
      );
      return;
    }
    setState(() {
      selected ? issueCodes.add(code) : issueCodes.remove(code);
    });
  }

  Future<void> _pickPhoto() async {
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        imageQuality: 75,
        maxWidth: 1600,
      );
      if (!mounted || picked == null) return;
      setState(() {
        media = picked;
        mediaType = 'IMAGE';
        durationSeconds = null;
      });
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Sélection de la photo impossible : $error')),
      );
    }
  }

  Future<void> _pickVideo() async {
    try {
      final picked = await ImagePicker().pickVideo(
        source: ImageSource.gallery,
        maxDuration: const Duration(seconds: 10),
      );
      if (!mounted || picked == null) return;

      final videoController = createVideoPreviewController(picked);
      try {
        await videoController.initialize();
        if (!mounted) return;
        final seconds =
            videoController.value.duration.inMilliseconds / 1000;
        if (seconds <= 0 || seconds > 10) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('La vidéo doit durer 10 secondes maximum.'),
            ),
          );
          return;
        }
        setState(() {
          media = picked;
          mediaType = 'VIDEO';
          durationSeconds = seconds;
        });
      } finally {
        await videoController.dispose();
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Sélection de la vidéo impossible : $error')),
      );
    }
  }

  @override
  void dispose() {
    body.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Votre avis'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<int>(
              initialValue: rating,
              items: const [
                DropdownMenuItem(value: 5, child: Text('5 étoiles')),
                DropdownMenuItem(value: 4, child: Text('4 étoiles')),
                DropdownMenuItem(value: 3, child: Text('3 étoiles')),
                DropdownMenuItem(value: 2, child: Text('2 étoiles')),
                DropdownMenuItem(value: 1, child: Text('1 étoile')),
              ],
              onChanged: (value) {
                if (value != null) setState(() => rating = value);
              },
            ),
            const SizedBox(height: 8),
            const Text(
              'Les avis honnêtes, même négatifs, sont autorisés. Les insultes, menaces et données personnelles ne le sont pas.',
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Ce qui vous a plu (facultatif)',
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final entry in reviewPraiseTags.entries)
                  FilterChip(
                    label: Text(entry.value),
                    selected: praiseTags.contains(entry.key),
                    onSelected: (selected) => _togglePraise(entry.key, selected),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Signaler un problème (facultatif)',
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                FilterChip(
                  label: const Text('Différent de l’image'),
                  selected: issueCodes.contains('NOT_AS_DESCRIBED'),
                  onSelected: (selected) => _toggleIssue('NOT_AS_DESCRIBED', selected),
                ),
                FilterChip(
                  label: const Text('Endommagé'),
                  selected: issueCodes.contains('DAMAGED'),
                  onSelected: (selected) => _toggleIssue('DAMAGED', selected),
                ),
                FilterChip(
                  label: const Text('Mauvais article'),
                  selected: issueCodes.contains('WRONG_ITEM'),
                  onSelected: (selected) => _toggleIssue('WRONG_ITEM', selected),
                ),
                FilterChip(
                  label: const Text('Pièce manquante'),
                  selected: issueCodes.contains('MISSING_PARTS'),
                  onSelected: (selected) => _toggleIssue('MISSING_PARTS', selected),
                ),
                FilterChip(
                  label: const Text('Qualité insuffisante'),
                  selected: issueCodes.contains('QUALITY_ISSUE'),
                  onSelected: (selected) => _toggleIssue('QUALITY_ISSUE', selected),
                ),
                FilterChip(
                  label: const Text('Emballage abîmé'),
                  selected: issueCodes.contains('PACKAGING_ISSUE'),
                  onSelected: (selected) => _toggleIssue('PACKAGING_ISSUE', selected),
                ),
                FilterChip(
                  label: const Text('Autre'),
                  selected: issueCodes.contains('OTHER'),
                  onSelected: (selected) => _toggleIssue('OTHER', selected),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: body,
              maxLines: 4,
              maxLength: 2000,
              decoration: const InputDecoration(
                labelText: 'Commentaire (optionnel)',
                helperText: 'Critiquez le produit sans insultes ni propos haineux.',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _pickPhoto,
                  icon: const Icon(Icons.photo_outlined),
                  label: const Text('Photo'),
                ),
                OutlinedButton.icon(
                  onPressed: _pickVideo,
                  icon: const Icon(Icons.videocam_outlined),
                  label: const Text('Vidéo (10 s max.)'),
                ),
              ],
            ),
            if (media != null)
              Text('Média sélectionné : ${media!.name}'),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(
            context,
            _ReviewForm(
              rating: rating,
              body: body.text.trim(),
              media: media,
              mediaType: mediaType,
              durationSeconds: durationSeconds,
              issueCodes: issueCodes.toList(),
              praiseTags: praiseTags.toList(),
            ),
          ),
          child: const Text('Envoyer'),
        ),
      ],
    );
  }
}

/// Libellé lisible du paiement (moyen et état).
String paymentLabel(String? provider, String? status) {
  final p = switch (provider) {
    'CASH_ON_DELIVERY' => 'Paiement à la livraison',
    'CINETPAY' => 'Mobile Money (CinetPay)',
    'WAVE' => 'Wave',
    'ORANGE_MONEY' => 'Orange Money',
    'MOOV_MONEY' => 'Moov Money',
    _ => provider ?? '-',
  };
  final s = switch (status) {
    'PENDING' => 'en attente',
    'PROCESSING' => provider == 'CASH_ON_DELIVERY' ? 'à payer au livreur' : 'en cours',
    'SUCCEEDED' => 'payé',
    'FAILED' => 'échoué',
    'CANCELLED' => 'annulé',
    'REFUNDED' => 'remboursé',
    'PARTIALLY_REFUNDED' => 'remboursé en partie',
    _ => status ?? '-',
  };
  return '$p • $s';
}


/// Photo de l'article au moment de l'achat.
class _SnapshotImage extends StatelessWidget {
  const _SnapshotImage({required this.path, required this.future, this.size = 52});

  final String? path;
  final Future<String?> future;
  final double size;

  @override
  Widget build(BuildContext context) {
    Widget placeholder() => Container(
          width: size,
          height: size,
          color: const Color(0xFFEFEFEF),
          child: const Icon(Icons.image_outlined, color: Color(0xFF8C8C8C)),
        );
    if (path == null || path!.isEmpty) return placeholder();
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: FutureBuilder<String?>(
        future: future,
        builder: (context, snapshot) {
          final url = snapshot.data;
          if (url == null) return placeholder();
          return Image.network(url,
              width: size,
              height: size,
              fit: BoxFit.cover,
              cacheWidth: (size * 4).round(),
              errorBuilder: (_, _, _) => placeholder());
        },
      ),
    );
  }
}

/// Bandeau d'état en haut de la commande (livrée, en route, annulée…).
class _StatusBanner extends StatelessWidget {
  const _StatusBanner({required this.status, required this.label, this.address});

  final String status;
  final String label;
  final String? address;

  static ({Color color, IconData icon}) style(String status) {
    switch (status) {
      case 'DELIVERED':
      case 'COMPLETED':
        return (color: const Color(0xFF1A9A3C), icon: Icons.check_circle);
      case 'IN_TRANSIT':
      case 'PARTIALLY_FULFILLED':
        return (color: const Color(0xFF1F6FEB), icon: Icons.local_shipping);
      case 'CANCELLED':
      case 'REFUNDED':
      case 'DISPUTED':
        return (color: const Color(0xFFE5322D), icon: Icons.error);
      default:
        return (color: const Color(0xFFE08A00), icon: Icons.schedule);
    }
  }

  @override
  Widget build(BuildContext context) {
    final look = style(status);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: look.color,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(look.icon, color: Colors.white, size: 30),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w700)),
                if ((address ?? '').isNotEmpty)
                  Text(address!,
                      style: const TextStyle(color: Colors.white70),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
        ],
      ),
    );
  }
}


/// Invite à noter le livreur une fois le colis livré.
class _CourierRatingPrompt extends ConsumerStatefulWidget {
  const _CourierRatingPrompt({required this.orderId});

  final String orderId;

  @override
  ConsumerState<_CourierRatingPrompt> createState() =>
      _CourierRatingPromptState();
}

class _CourierRatingPromptState extends ConsumerState<_CourierRatingPrompt> {
  late Future<List<Map<String, dynamic>>> _future = _load();

  Future<List<Map<String, dynamic>>> _load() async {
    try {
      final rows = await ref
          .read(supabaseProvider)
          ?.rpc('order_rateable_packages', params: {'p_order_id': widget.orderId});
      return [
        if (rows is List)
          for (final r in rows)
            if (r is Map && r['rated'] != true) Map<String, dynamic>.from(r),
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<void> _rate(Map<String, dynamic> row) async {
    var stars = 5;
    final comment = TextEditingController();
    final send = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text('Noter ${row['courier_name'] ?? 'le livreur'}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 1; i <= 5; i++)
                    IconButton(
                      onPressed: () => setLocal(() => stars = i),
                      icon: Icon(
                        i <= stars ? Icons.star : Icons.star_border,
                        color: const Color(0xFFF5A623),
                        size: 32,
                      ),
                    ),
                ],
              ),
              TextField(
                controller: comment,
                maxLength: 300,
                minLines: 1,
                maxLines: 3,
                decoration: const InputDecoration(labelText: 'Commentaire (facultatif)'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Plus tard'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Envoyer'),
            ),
          ],
        ),
      ),
    );
    final text = comment.text.trim();
    comment.dispose();
    if (send != true || !mounted) return;
    try {
      await ref.read(supabaseProvider)?.rpc('rate_courier', params: {
        'p_package_id': row['package_id'],
        'p_stars': stars,
        'p_comment': text.isEmpty ? null : text,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Merci pour votre avis.')));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Avis impossible pour le moment.')));
    }
    setState(() => _future = _load());
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _future,
      builder: (context, snapshot) {
        final rows = snapshot.data ?? const [];
        if (rows.isEmpty) return const SizedBox.shrink();
        return Column(
          children: [
            for (final row in rows)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.delivery_dining),
                  title: const Text('Comment s’est passée la livraison ?'),
                  subtitle: Text('Noter ${row['courier_name'] ?? 'le livreur'}'),
                  trailing: FilledButton(
                    onPressed: () => _rate(row),
                    child: const Text('Noter'),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}


/// Message lisible pour une demande de retour refusée.
String returnErrorLabel(Object error) {
  final t = error.toString();
  if (t.contains('standard_return_window_expired')) {
    return 'Le délai de retour de 7 jours après la livraison est dépassé.';
  }
  if (t.contains('return_already_open')) return 'Une demande de retour est déjà en cours pour cet article.';
  if (t.contains('delivered_item_not_found')) return 'Cet article n’a pas encore été livré.';
  if (t.contains('reason_required')) return 'Indiquez le motif du retour.';
  return 'Retour impossible pour le moment. Réessayez ou contactez l’assistance.';
}
