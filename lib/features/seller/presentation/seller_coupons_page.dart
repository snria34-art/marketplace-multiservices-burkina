import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/format/error_text.dart';
import '../../../core/format/fcfa_text.dart';
import '../../../core/format/input_parse.dart';
import '../../../core/widgets/coupon_edit_dialog.dart';
import '../../../core/format/status_text.dart';

/// « 26/01/2027 » ; chaîne vide si la date est absente ou illisible.
String _shortDate(Object? value) {
  final date = DateTime.tryParse('${value ?? ''}')?.toLocal();
  if (date == null) return '';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(date.day)}/${two(date.month)}/${date.year}';
}

class SellerCouponsPage extends ConsumerStatefulWidget {
  const SellerCouponsPage({super.key});

  @override
  ConsumerState<SellerCouponsPage> createState() => _SellerCouponsPageState();
}

class _SellerCouponsPageState extends ConsumerState<SellerCouponsPage> {
  late Future<List<Map<String, dynamic>>> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<List<Map<String, dynamic>>> _load() async {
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
      throw StateError('Vendeur introuvable.');
    }

    final sellerId = (sellers.first as Map)['id'].toString();
    final rows = await client
        .from('coupons')
        .select(
          'id,code,discount_type,discount_value,min_order_amount,max_uses,used_count,starts_at,ends_at,active,visibility,first_order_only',
        )
        .eq('seller_id', sellerId)
        .order('ends_at', ascending: false)
        .limit(100);

    return (rows as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<void> _create() async {
    final form = await showDialog<_CouponForm>(
      context: context,
      builder: (_) => const _CouponDialog(),
    );
    if (!mounted || form == null) return;

    final client = ref.read(supabaseProvider);
    if (client == null) return;

    try {
      await client.rpc(
        'create_seller_coupon',
        params: {
          'p_code': form.code,
          'p_discount_type': form.type,
          'p_discount_value': form.value,
          'p_min_order_amount': form.minOrderAmount,
          'p_max_uses': form.maxUses,
          'p_starts_at': form.startsAt.toUtc().toIso8601String(),
          'p_ends_at': form.endsAt.toUtc().toIso8601String(),
        },
      );

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Coupon créé.')),
      );
      setState(() => _future = _load());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Coupon refusé. ${friendlyError(error)}')),
      );
    }
  }

  Future<void> _setOptions(Map<String, dynamic> coupon,
      {String? visibility, bool? firstOrder}) async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    try {
      await client.rpc('set_coupon_options', params: {
        'p_coupon_id': coupon['id'],
        'p_visibility': visibility ?? coupon['visibility'] ?? 'PUBLIC',
        'p_first_order_only': firstOrder ?? coupon['first_order_only'] == true,
      });
      if (mounted) setState(() => _future = _load());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Modification refusée. ${friendlyError(error)}')),
      );
    }
  }

  Future<void> _grant(Map<String, dynamic> coupon) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Offrir ${coupon['code']} à mes clients ?'),
        content: const Text(
          'Tous les clients qui ont déjà acheté dans votre boutique recevront '
          'le coupon et une notification. La remise sera à votre charge.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Offrir'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    try {
      final n = await client.rpc('seller_grant_coupon',
          params: {'p_coupon_id': coupon['id']});
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(n == 0
            ? 'Aucun nouveau client à qui l’offrir.'
            : 'Coupon offert à ${countText(n, 'client(s)')}.'),
      ));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Envoi impossible. ${friendlyError(error)}')),
      );
    }
  }

  /// Modifie la remise, le minimum, le maximum d'utilisations et les dates.
  Future<void> _edit(Map<String, dynamic> coupon) async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    final saved = await showCouponEditDialog(
      context,
      coupon: coupon,
      onSave: (values) async {
        await client.rpc('update_seller_coupon', params: values.toParams(coupon['id']));
      },
    );
    if (saved != true || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Coupon modifié.')),
    );
    setState(() => _future = _load());
  }

  Future<void> _toggle(Map<String, dynamic> coupon, bool active) async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;

    try {
      await client.rpc(
        'set_seller_coupon_active',
        params: {'p_coupon_id': coupon['id'], 'p_active': active},
      );
      if (mounted) setState(() => _future = _load());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Modification refusée. ${friendlyError(error)}')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Coupons'),
        actions: [
          IconButton(
            onPressed: () => setState(() => _future = _load()),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _create,
        icon: const Icon(Icons.add),
        label: const Text('Nouveau coupon'),
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(child: Text(friendlyError(snapshot.error)));
          }

          final coupons = snapshot.data ?? const <Map<String, dynamic>>[];
          if (coupons.isEmpty) {
            return const Center(
              child: Text('Aucun coupon pour votre boutique.'),
            );
          }

          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 88),
            itemCount: coupons.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (_, index) {
              final coupon = coupons[index];
              final type = coupon['discount_type']?.toString() ?? 'FIXED';
              final value = type == 'PERCENT'
                  ? '${percentText(coupon['discount_value'])} % de réduction'
                  : '${fcfaText(coupon['discount_value'])} de réduction';
              final ends = _shortDate(coupon['ends_at']);
              final used = coupon['used_count']?.toString() ?? '0';
              final max = coupon['max_uses']?.toString() ?? '∞';

              final private = coupon['visibility'] == 'PRIVATE';
              return Card(
                child: Column(
                  children: [
                    SwitchListTile(
                  title: Text(coupon['code']?.toString() ?? 'COUPON'),
                  subtitle: Text(
                    '$value • utilisations $used/$max\nExpire le ${ends.isEmpty ? '-' : ends}',
                  ),
                  value: coupon['active'] == true,
                  onChanged: (value) => _toggle(coupon, value),
                ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          FilterChip(
                            label: const Text('Privé'),
                            tooltip: 'Réservé aux clients à qui vous l’offrez',
                            selected: private,
                            onSelected: (v) => _setOptions(coupon,
                                visibility: v ? 'PRIVATE' : 'PUBLIC'),
                          ),
                          FilterChip(
                            label: const Text('1re commande'),
                            selected: coupon['first_order_only'] == true,
                            onSelected: (v) => _setOptions(coupon, firstOrder: v),
                          ),
                          ActionChip(
                            avatar: const Icon(Icons.edit_outlined, size: 18),
                            label: const Text('Modifier'),
                            onPressed: () => _edit(coupon),
                          ),
                          if (coupon['active'] == true)
                            ActionChip(
                              avatar: const Icon(Icons.send, size: 18),
                              label: const Text('Offrir à mes clients'),
                              onPressed: () => _grant(coupon),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _CouponForm {
  const _CouponForm({
    required this.code,
    required this.type,
    required this.value,
    required this.minOrderAmount,
    required this.maxUses,
    required this.startsAt,
    required this.endsAt,
  });

  final String code;
  final String type;
  final num value;
  final num minOrderAmount;
  final int? maxUses;
  final DateTime startsAt;
  final DateTime endsAt;
}

class _CouponDialog extends StatefulWidget {
  const _CouponDialog();

  @override
  State<_CouponDialog> createState() => _CouponDialogState();
}

class _CouponDialogState extends State<_CouponDialog> {
  final code = TextEditingController();
  final value = TextEditingController();
  final min = TextEditingController(text: '0');
  final max = TextEditingController();
  String type = 'PERCENT';
  String? error;

  @override
  void dispose() {
    code.dispose();
    value.dispose();
    min.dispose();
    max.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Nouveau coupon'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: code,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(labelText: 'Code'),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: type,
              decoration: const InputDecoration(labelText: 'Type'),
              items: const [
                DropdownMenuItem(
                  value: 'PERCENT',
                  child: Text('Pourcentage'),
                ),
                DropdownMenuItem(
                  value: 'FIXED',
                  child: Text('Montant fixe'),
                ),
              ],
              onChanged: (next) {
                if (next != null) setState(() => type = next);
              },
            ),
            const SizedBox(height: 8),
            TextField(
              controller: value,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Valeur de réduction',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: min,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Commande minimale (FCFA)',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: max,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Nombre maximal d’utilisations',
              ),
            ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  error!,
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
          onPressed: () async {
            final parsedValue = type == 'FIXED'
                ? parseFcfa(value.text)
                : num.tryParse(value.text.trim().replaceAll(',', '.'));
            final parsedMin = parseOptionalFcfa(min.text, empty: 0);
            final parsedMax = parseWholeNumber(max.text, min: 1);

            String? problem;
            if (code.text.trim().length < 3) {
              problem = 'Le code doit contenir au moins 3 caractères.';
            } else if (parsedValue == null || parsedValue <= 0) {
              problem = type == 'FIXED'
                  ? 'Réduction invalide. Indiquez un montant en FCFA, ex. 1 000.'
                  : 'Réduction invalide. Indiquez un pourcentage, ex. 10.';
            } else if (type == 'PERCENT' && parsedValue > 100) {
              problem = 'Le pourcentage ne peut pas dépasser 100.';
            } else if (parsedMin == null || parsedMin < 0) {
              problem = 'Commande minimale invalide. Indiquez un montant en FCFA, ex. 5 000.';
            } else if (max.text.trim().isNotEmpty && parsedMax == null) {
              problem = 'Nombre maximal d’utilisations invalide.';
            }
            if (problem != null) {
              setState(() => error = problem);
              return;
            }
            setState(() => error = null);

            final ends = await showDatePicker(
              context: context,
              firstDate: DateTime.now().add(const Duration(days: 1)),
              lastDate: DateTime.now().add(const Duration(days: 3650)),
              initialDate: DateTime.now().add(const Duration(days: 30)),
            );
            if (ends == null || !context.mounted) return;

            Navigator.pop(
              context,
              _CouponForm(
                code: code.text.trim(),
                type: type,
                value: parsedValue!,
                minOrderAmount: parsedMin!,
                maxUses: parsedMax,
                startsAt: DateTime.now(),
                endsAt: DateTime(ends.year, ends.month, ends.day, 23, 59, 59),
              ),
            );
          },
          child: const Text('Créer'),
        ),
      ],
    );
  }
}
