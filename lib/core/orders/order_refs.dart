import 'package:supabase_flutter/supabase_flutter.dart';

/// Format lisible d'un numéro de commande : CMD-000123.
String formatOrderRef(Object? number) {
  final n = int.tryParse('$number');
  if (n == null) return '';
  return 'CMD-${n.toString().padLeft(6, '0')}';
}

/// Ajoute `order_ref` (CMD-000123) à chaque ligne, d'après sa clé de commande.
/// En cas d'échec, les lignes sont rendues telles quelles.
Future<void> attachOrderRefs(
  SupabaseClient client,
  List<Map<String, dynamic>> rows, {
  String key = 'order_id',
}) async {
  final ids = {
    for (final r in rows)
      if (r[key] != null) r[key].toString(),
  }.toList();
  if (ids.isEmpty) return;
  try {
    final refs = await client.rpc('order_refs', params: {'p_order_ids': ids});
    if (refs is! Map) return;
    for (final r in rows) {
      final ref = refs[r[key]?.toString()];
      if (ref != null) r['order_ref'] = ref.toString();
    }
  } catch (_) {
    // Le numéro court est un confort : la liste reste affichée sans lui.
  }
}
