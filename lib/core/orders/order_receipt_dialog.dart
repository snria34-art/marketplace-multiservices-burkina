import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/repository_providers.dart';
import '../../core/format/error_text.dart';
import '../format/weight_text.dart';

String _f(Object? v) {
  final s = (num.tryParse('$v') ?? 0).round().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(' ');
    b.write(s[i]);
  }
  return '$b FCFA';
}

/// Texte du reçu d'une commande en ligne (client : complet ; boutique : sa part).
String orderReceiptText(Map<String, dynamic> r) {
  final b = StringBuffer()
    ..writeln('Marketplace Burkina — Reçu ${r['ref']}')
    ..writeln('Date : ${DateTime.tryParse('${r['created_at']}')?.toLocal().toString().substring(0, 16) ?? ''}')
    ..writeln('Client : ${r['customer_name'] ?? '—'}${r['city'] == null ? '' : ' (${r['city']})'}');
  for (final s in (r['shops'] as List? ?? const []).whereType<Map>()) {
    b.writeln('');
    b.writeln('${s['shop_name']}');
    for (final i in (s['items'] as List? ?? const []).whereType<Map>()) {
      b.writeln('  ${receiptLineLabel(i['quantity'], i['name'], i['weight_grams'])} : ${_f(i['total'])}');
    }
    b.writeln('  Sous-total : ${_f(s['subtotal'])}');
    if ((num.tryParse('${s['discount']}') ?? 0) > 0) b.writeln('  Remise : −${_f(s['discount'])}');
  }
  if (r['total'] != null) {
    b
      ..writeln('')
      ..writeln('Articles : ${_f(r['subtotal'])}')
      ..writeln('Livraison : ${_f(r['delivery_fee'])}');
    if ((num.tryParse('${r['discount']}') ?? 0) > 0) b.writeln('Remise coupon : −${_f(r['discount'])}');
    b.writeln('TOTAL PAYÉ : ${_f(r['total'])}');
  }
  final p = r['payment'];
  if (p is Map) {
    b.writeln('Paiement ${p['provider']} réf. ${p['reference'] ?? '—'}');
  } else {
    b.writeln('Paiement : non encore confirmé');
  }
  return b.toString();
}

Future<void> showOrderReceipt(BuildContext context, WidgetRef ref, String orderId) async {
  final client = ref.read(supabaseProvider);
  if (client == null) return;
  try {
    final r = await client.rpc('order_receipt', params: {'p_order_id': orderId});
    if (!context.mounted) return;
    final text = orderReceiptText(Map<String, dynamic>.from(r as Map));
    await showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Reçu'),
        content: SingleChildScrollView(child: SelectableText(text)),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: text));
              if (d.mounted) Navigator.pop(d);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Reçu copié : collez-le dans WhatsApp, un SMS ou un e-mail.')));
              }
            },
            child: const Text('Copier'),
          ),
          FilledButton(onPressed: () => Navigator.pop(d), child: const Text('Fermer')),
        ],
      ),
    );
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Reçu indisponible. ${friendlyError(e)}')));
    }
  }
}
