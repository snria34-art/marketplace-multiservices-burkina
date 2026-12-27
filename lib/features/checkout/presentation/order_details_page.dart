import '../../../core/format/address_text.dart';
import '../../../core/format/date_text.dart';
import '../../../core/orders/order_receipt_dialog.dart';
import '../../disputes/presentation/dispute_pages.dart';
import '../../../core/orders/order_refs.dart';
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
import '../../catalog/data/review_tags.dart';
import '../../catalog/presentation/widgets/rating_summary.dart' show StarRatingPicker;
import '../../../core/theme/app_colors.dart';
import '../../../core/format/fcfa_text.dart';
import '../../../core/format/weight_text.dart';
import '../../../core/widgets/app_back_button.dart';
import '../../../core/format/error_text.dart';
import '../../../core/format/input_parse.dart';
import '../../account/presentation/wallet_page.dart' show refundStatusLabel;
import '../../returns/return_labels.dart';
import '../../../core/media/safe_media_picker.dart';

class OrderDetailsPage extends ConsumerStatefulWidget {
  const OrderDetailsPage({required this.orderId, super.key});

  final String orderId;

  @override
  ConsumerState<OrderDetailsPage> createState() => _OrderDetailsPageState();
}

class _OrderDetailsPageState extends ConsumerState<OrderDetailsPage> {
  late Future<_OrderDetails> _future;
  // Articles notés pendant cette visite : le bouton « Noter » disparaît.
  final Set<String> _reviewedProducts = <String>{};
  RealtimeChannel? _orderChannel;
  // Client du canal temps réel, gardé ici : `ref` n'est plus utilisable dans dispose().
  SupabaseClient? _channelClient;

  @override
  void initState() {
    super.initState();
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

      _channelClient = client;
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
    final client = _channelClient;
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

    final groups = await client
        .from('order_groups')
        .select(
          'id,shop_id,status,subtotal,shops(name),order_items(id,product_id,product_name,quantity,unit_price,total_price,weight_grams,restaurant_customizations,kitchen_note,product_image_path,product_description)',
        )
        .eq('order_id', widget.orderId)
        .order('created_at');

    final returns = await client
        .from('returns')
        .select('id,order_item_id,reason,status,resolution,decision_note,created_at')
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
        SnackBar(content: Text(paymentErrorText(error, action: 'Paiement'))),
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
        SnackBar(content: Text(paymentErrorText(error, action: 'Partage'))),
      );
    }
  }

  Future<void> _requestRefund(num maxAmount) async {
    final amountController = TextEditingController(text: maxAmount.floor().toString());
    final reasonController = TextEditingController();
    String? amountError;
    int? amount;
    final values = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setD) => AlertDialog(
          title: const Text('Demander un remboursement'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: amountController,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'Montant (FCFA)',
                  helperText: 'Au plus ${fcfaText(maxAmount)}',
                  errorText: amountError,
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: reasonController,
                maxLines: 4,
                decoration: const InputDecoration(labelText: 'Motif'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Annuler'),
            ),
            FilledButton(
              onPressed: () {
                final parsed = parseFcfa(amountController.text);
                if (parsed == null || parsed <= 0) {
                  setD(() => amountError = 'Indiquez un montant en FCFA, ex. 2 500.');
                  return;
                }
                if (parsed > maxAmount) {
                  setD(() => amountError = 'Au plus ${fcfaText(maxAmount)}.');
                  return;
                }
                amount = parsed;
                Navigator.pop(dialogContext, true);
              },
              child: const Text('Envoyer'),
            ),
          ],
        ),
      ),
    );
    final reason = reasonController.text.trim();
    amountController.dispose();
    reasonController.dispose();
    if (!mounted || values != true || amount == null) return;

    try {
      final client = ref.read(supabaseProvider);
      if (client == null) throw StateError('Service indisponible.');
      await client.rpc('request_refund', params: {
        'p_order_id': widget.orderId,
        'p_amount': amount,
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
        SnackBar(content: Text('Remboursement refusé. ${friendlyError(error)}')),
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
      await client.rpc(
        'open_dispute',
        params: {
          'p_order_id': widget.orderId,
          'p_reason': reason,
          'p_against_user_id': null,
        },
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Litige créé.')),
      );
      setState(() => _future = _load());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Litige refusé. ${friendlyError(error)}')));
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
      await client.rpc(
        'open_return',
        params: {
          'p_order_id': widget.orderId,
          'p_order_item_id': itemId,
          'p_reason': reason,
        },
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Retour demandé.')),
      );
      setState(() => _future = _load());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(returnErrorLabel(error))));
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
      // L'avis existe : on ne propose plus de noter cet article.
      if (mounted) setState(() => _reviewedProducts.add(productId));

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
          : reviewErrorMessage(error);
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
    } catch (e) {
      _showReviewMessage('Annulation impossible. ${friendlyError(e)}');
    }
  }

  /// Commande payée à la livraison, rien n'est parti : le client peut annuler.
  Future<void> _cancelCod() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    final controller = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Annuler cette commande ?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Rien n’est encore parti. La boutique est prévenue et vous n’aurez rien à payer.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              maxLength: 120,
              decoration: const InputDecoration(
                labelText: 'Pourquoi ? (en quelques mots)',
                hintText: 'Ex. : plus besoin, erreur d’article',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Non')),
          FilledButton(
            onPressed: () => Navigator.pop(d, controller.text.trim()),
            child: const Text('Annuler la commande'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (reason == null || !mounted) return;
    if (reason.length < 3) {
      _showReviewMessage('Indiquez en quelques mots pourquoi vous annulez.');
      return;
    }
    try {
      await client.rpc('customer_cancel_order', params: {
        'p_order_id': widget.orderId,
        'p_reason': reason,
      });
      if (!mounted) return;
      setState(() => _future = _load());
      _showReviewMessage('Commande annulée. La boutique est prévenue.');
    } catch (e) {
      _showReviewMessage('Annulation impossible. ${friendlyError(e)}');
    }
  }

  bool _reordering = false;

  Future<void> _reorder() async {
    final client = ref.read(supabaseProvider);
    // Un double appui ne remet pas les articles deux fois dans le panier.
    if (client == null || _reordering) return;
    _reordering = true;
    try {
      final r = await client.rpc('reorder', params: {'p_order_id': widget.orderId});
      final added = r is Map ? (int.tryParse('${r['added']}') ?? 0) : 0;
      final skipped = r is Map ? (int.tryParse('${r['skipped']}') ?? 0) : 0;
      if (!mounted) return;
      // Le routeur est gardé ici : le bouton du message peut être touché
      // après la fermeture de cette page.
      final router = GoRouter.of(context);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(reorderMessage(added, skipped)),
        action: added > 0 ? SnackBarAction(label: 'Panier', onPressed: () => router.push('/cart')) : null,
      ));
    } catch (e) {
      _showReviewMessage('Impossible de recommander. ${friendlyError(e)}');
    } finally {
      _reordering = false;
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
        leading: const AppBackButton(),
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
          // Pendant un rechargement (temps réel, bouton), on garde la page
          // affichée : le code de livraison n'est pas redemandé à chaque fois.
          if (snapshot.connectionState == ConnectionState.waiting &&
              !snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Text(friendlyError(snapshot.error)),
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
          final cod = data.payment?['provider']?.toString() == 'CASH_ON_DELIVERY';
          final totalLabel = orderTotalLabel(data.payment?['status']?.toString());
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
                  title: Text(
                    formatOrderRef(order['order_number']).isNotEmpty
                        ? formatOrderRef(order['order_number'])
                        : 'Commande',
                  ),
                  subtitle: Text(
                    '$displayStatus • ${frDateTime(order['created_at'])}',
                  ),
                  trailing: Text(
                    fcfaText(order['total']),
                  ),
                ),
              ),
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
                              const Icon(Icons.schedule, size: 18, color: AppColors.green),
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
                        (totalLabel, order['total']),
                      ])
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Row(
                            children: [
                              Expanded(child: Text(line.$1)),
                              Text(fcfaText(line.$2),
                                  style: TextStyle(
                                    fontWeight: line.$1 == totalLabel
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
              DeliveryCodeCard(orderId: widget.orderId, orderStatus: status),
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
              if (canCustomerCancelCod(
                orderStatus: status,
                paymentProvider: data.payment?['provider']?.toString(),
                paymentStatus: data.payment?['status']?.toString(),
                groupStatuses: [for (final g in data.groups) g['status']?.toString()],
              )) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _cancelCod,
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
                      '${shopGroupStatusLabel(group['status']?.toString(), cod: cod, fallback: _statusLabel)} • ${fcfaText(group['subtotal'])}',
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
                    subtitle: Text(frDateTime(reviewDeadline)),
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
                  onPressed: () => _requestRefund(
                    num.tryParse(order['total']?.toString() ?? '0') ?? 0,
                  ),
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
                    subtitle: Text(
                      returnStatusWithNote(row['status']?.toString(), row['decision_note']),
                    ),
                    isThreeLine: (row['decision_note']?.toString().trim() ?? '').isNotEmpty,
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
                      '${refundStatusLabel(row['status']?.toString())} • ${row['reason']?.toString() ?? ''}',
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
                style: TextStyle(color: AppColors.textMuted),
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
              Text('Quantité : ${lineQuantityLabel(item['quantity'], item['weight_grams'])}'),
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
          'Quantité : ${lineQuantityLabel(item['quantity'], item['weight_grams'])} • ${fcfaText(item['unit_price'])} l’unité • ${fcfaText(item['total_price'])}'
          '${orderItemDetails(item).isEmpty ? '' : '\n${orderItemDetails(item)}'}',
        ),
        trailing: delivered
            ? Wrap(
                spacing: 4,
                children: [
                  if (reviewOpen && !_reviewedProducts.contains(productId))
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
  });

  final Map<String, dynamic> order;
  final List<Map<String, dynamic>> groups;
  final List<Map<String, dynamic>> returns;
  final List<Map<String, dynamic>> disputes;
  final Map<String, dynamic>? payment;
  final List<Map<String, dynamic>> refunds;
  final List<Map<String, dynamic>> deliveryEvidence;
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
  /// Aucune note par défaut : le client choisit lui-même.
  int? rating;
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
      final picked = await pickImageSafely(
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
        SnackBar(content: Text('Sélection de la photo impossible. ${friendlyError(error)}')),
      );
    }
  }

  Future<void> _pickVideo() async {
    try {
      final picked = await pickVideoSafely(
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
        SnackBar(content: Text('Sélection de la vidéo impossible. ${friendlyError(error)}')),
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
            StarRatingPicker(
              value: rating,
              onChanged: (value) => setState(() => rating = value),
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
          onPressed: rating == null
              ? null
              : () => Navigator.pop(
            context,
            _ReviewForm(
              rating: rating!,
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
          child: const Icon(Icons.image_outlined, color: AppColors.textMuted),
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
/// Couleurs du bandeau d'état d'une commande, comme un feu tricolore :
/// vert = livrée, jaune = en attente, rouge = problème ; gris foncé = en route.
/// Le texte est toujours lisible sur le fond (blanc, ou foncé sur le jaune).
({Color background, Color foreground, IconData icon}) orderBannerLook(String status) {
  switch (status) {
    case 'DELIVERED':
    case 'COMPLETED':
      return (background: AppColors.green, foreground: Colors.white, icon: Icons.check_circle);
    case 'IN_TRANSIT':
    case 'PARTIALLY_FULFILLED':
      return (background: AppColors.info, foreground: Colors.white, icon: Icons.local_shipping);
    case 'CANCELLED':
    case 'REFUNDED':
    case 'DISPUTED':
      return (background: AppColors.red, foreground: Colors.white, icon: Icons.error);
    default:
      return (background: AppColors.yellow, foreground: AppColors.onYellow, icon: Icons.schedule);
  }
}

class _StatusBanner extends StatelessWidget {
  const _StatusBanner({required this.status, required this.label, this.address});

  final String status;
  final String label;
  final String? address;

  @override
  Widget build(BuildContext context) {
    final look = orderBannerLook(status);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: look.background,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(look.icon, color: look.foreground, size: 30),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    style: TextStyle(
                        color: look.foreground,
                        fontSize: 18,
                        fontWeight: FontWeight.w700)),
                if ((address ?? '').isNotEmpty)
                  Text(address!,
                      style: TextStyle(color: look.foreground),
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
    int? stars;
    final comment = TextEditingController();
    final send = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text('Noter ${row['courier_name'] ?? 'le livreur'}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              StarRatingPicker(
                value: stars,
                size: 32,
                onChanged: (i) => setLocal(() => stars = i),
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
              onPressed: stars == null ? null : () => Navigator.pop(dialog, true),
              child: const Text('Envoyer'),
            ),
          ],
        ),
      ),
    );
    final text = comment.text.trim();
    comment.dispose();
    if (send != true || stars == null || !mounted) return;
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

/// Commande payée à la livraison dont rien n'est parti : le client peut
/// l'annuler (le serveur vérifie aussi que le colis n'a pas été remis au livreur).
bool canCustomerCancelCod({
  required String orderStatus,
  required String? paymentProvider,
  required String? paymentStatus,
  required Iterable<String?> groupStatuses,
}) {
  const open = {'PAID', 'CONFIRMED', 'PREPARING', 'READY_FOR_PICKUP'};
  if (paymentProvider != 'CASH_ON_DELIVERY' || paymentStatus != 'PROCESSING') return false;
  if (!open.contains(orderStatus)) return false;
  return groupStatuses.every((s) => s == 'CANCELLED' || open.contains(s));
}

/// Titre du montant total : « payé » seulement quand le paiement a réussi.
String orderTotalLabel(String? paymentStatus) => switch (paymentStatus) {
      'SUCCEEDED' || 'REFUNDED' || 'PARTIALLY_REFUNDED' => 'Total payé',
      _ => 'Total à payer',
    };

/// État d'un colis de boutique. Avec le paiement à la livraison, l'état PAID
/// veut dire « commande acceptée, à payer au livreur », pas « payée ».
String shopGroupStatusLabel(
  String? status, {
  required bool cod,
  required String Function(String?) fallback,
}) {
  if (cod && status == 'PAID') return 'À payer à la livraison';
  return fallback(status);
}
