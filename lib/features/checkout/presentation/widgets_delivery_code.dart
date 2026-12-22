import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/repository_providers.dart';
import '../../delivery/delivery_qr.dart';
import '../../delivery/qr_code_view.dart';
import '../../../core/theme/app_colors.dart';

const _green = AppColors.green;

/// Code QR de livraison du client : apparaît quand le colis est en route avec un
/// livreur (ou arrivé au point relais). Il change toutes les 10 minutes, ne sert
/// qu'une fois et seul le livreur désigné peut le valider. Aucun code n'est
/// affiché en clair, sauf le code de secours si le client le demande.
class DeliveryCodeCard extends ConsumerStatefulWidget {
  const DeliveryCodeCard({
    super.key,
    required this.orderId,
    this.orderStatus,
  });

  final String orderId;
  final String? orderStatus;

  @override
  ConsumerState<DeliveryCodeCard> createState() => _DeliveryCodeCardState();
}

class _DeliveryCodeCardState extends ConsumerState<DeliveryCodeCard> {
  DeliveryQrBatch? _batch;
  String? _error;
  bool _loading = false;
  Timer? _tick;
  Timer? _refresh;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant DeliveryCodeCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.orderStatus != widget.orderStatus ||
        oldWidget.orderId != widget.orderId) {
      _load();
    }
  }

  @override
  void dispose() {
    _stopTimers();
    super.dispose();
  }

  Future<void> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null || _loading) return;
    if (widget.orderStatus != null && !orderAwaitsDeliveryQr(widget.orderStatus)) {
      _stopTimers();
      if (mounted) setState(() => _batch = null);
      return;
    }
    _loading = true;
    try {
      final raw = await client.rpc(
        'my_delivery_qr',
        params: {'p_order_id': widget.orderId},
      );
      if (!mounted) return;
      final batch = DeliveryQrBatch.fromResponse(raw);
      setState(() {
        _batch = batch;
        _error = null;
      });
      _schedule(batch);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString().contains('delivery_qr_rate_limited')
            ? 'Trop de codes demandés. Réessayez dans quelques minutes.'
            : 'Le code QR n’a pas pu être chargé. Vérifiez la connexion puis actualisez.';
      });
    } finally {
      _loading = false;
    }
  }

  void _stopTimers() {
    _tick?.cancel();
    _refresh?.cancel();
    _tick = null;
    _refresh = null;
  }

  void _schedule(DeliveryQrBatch batch) {
    _stopTimers();
    if (batch.tickets.isEmpty) return;
    final now = DateTime.now();
    final delay = batch.tickets
        .map((t) => deliveryQrRefreshDelay(t, now: now, clockOffset: batch.clockOffset))
        .reduce((a, b) => a < b ? a : b);
    _refresh = Timer(delay, _load);
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    final batch = _batch;
    if (_error != null && (batch == null || batch.tickets.isEmpty)) {
      return Card(
        child: ListTile(
          leading: const Icon(Icons.qr_code_2, color: _green),
          title: const Text('Code QR de livraison'),
          subtitle: Text(_error!),
          trailing: IconButton(
            tooltip: 'Actualiser',
            icon: const Icon(Icons.refresh),
            onPressed: _load,
          ),
        ),
      );
    }
    if (batch == null) return const SizedBox.shrink();
    if (batch.tickets.isEmpty) {
      if (!orderAwaitsDeliveryQr(widget.orderStatus)) {
        return const SizedBox.shrink();
      }
      return const DeliveryQrPendingCard();
    }
    final now = DateTime.now();
    return Column(
      children: [
        for (final ticket in batch.tickets)
          DeliveryQrTicketCard(
            ticket: ticket,
            remaining: deliveryQrRemaining(
              ticket,
              now: now,
              clockOffset: batch.clockOffset,
            ),
            showShopName: batch.tickets.length > 1,
            onRefresh: _load,
          ),
      ],
    );
  }
}

/// La commande n'est pas encore en route : on annonce le code QR, sans code.
class DeliveryQrPendingCard extends StatelessWidget {
  const DeliveryQrPendingCard({super.key});

  @override
  Widget build(BuildContext context) {
    return const Card(
      color: Color(0xFFF3F6F4),
      child: ListTile(
        leading: Icon(Icons.qr_code_2, color: _green),
        title: Text('Code QR de livraison'),
        subtitle: Text(
          'Il apparaîtra ici quand le livreur sera en route vers vous. '
          'Montrez-le seulement au livreur, quand il vous remet le colis.',
        ),
      ),
    );
  }
}

/// Un code QR, son compte à rebours et le code de secours (caché).
class DeliveryQrTicketCard extends StatelessWidget {
  const DeliveryQrTicketCard({
    super.key,
    required this.ticket,
    required this.remaining,
    required this.onRefresh,
    this.showShopName = false,
  });

  final DeliveryQrTicket ticket;
  final Duration remaining;
  final VoidCallback onRefresh;
  final bool showShopName;

  Future<void> _showBackupCode(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Code de secours'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Donnez-le seulement si le livreur est devant vous avec le colis '
              'et que son téléphone ne lit pas le code QR. Il ne sert qu’une fois '
              'et change avec le code QR.',
            ),
            const SizedBox(height: 16),
            Center(
              child: SelectableText(
                ticket.backupCode,
                key: const ValueKey('delivery-backup-code'),
                style: const TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 4,
                ),
              ),
            ),
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Fermer'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final expired = remaining == Duration.zero;
    final who = ticket.atRelay ? 'au point relais' : 'au livreur';
    return Card(
      color: AppColors.greenSoft,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        child: Column(
          children: [
            Row(
              children: [
                const Icon(Icons.qr_code_2, color: _green),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    showShopName && ticket.shopName.isNotEmpty
                        ? 'Code QR de livraison · ${ticket.shopName}'
                        : 'Code QR de livraison',
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Montrez ce code $who seulement quand vous recevez le colis. '
              'Il ne sert qu’une fois.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            Opacity(
              opacity: expired ? 0.25 : 1,
              child: QrCodeView(data: ticket.qr),
            ),
            const SizedBox(height: 8),
            Text(
              expired
                  ? 'Code expiré : actualisez pour en avoir un nouveau.'
                  : 'Valable encore ${formatDeliveryQrRemaining(remaining)}, il se renouvelle tout seul',
              style: TextStyle(
                color: expired ? AppColors.danger : const Color(0xFF44524A),
                fontSize: 13,
              ),
              textAlign: TextAlign.center,
            ),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 4,
              children: [
                TextButton.icon(
                  onPressed: onRefresh,
                  icon: const Icon(Icons.refresh, size: 18),
                  label: const Text('Actualiser'),
                ),
                if (ticket.backupCode.isNotEmpty)
                  TextButton(
                    onPressed: expired ? null : () => _showBackupCode(context),
                    child: Text(
                      ticket.atRelay
                          ? 'Le relais ne peut pas scanner ?'
                          : 'Le livreur ne peut pas scanner ?',
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
