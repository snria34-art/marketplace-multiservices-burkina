import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/security/personal_code.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/format/error_text.dart';
import '../../../core/format/fcfa_text.dart';
import '../../../core/format/input_parse.dart';
import '../../../core/widgets/coupon_edit_dialog.dart';
import '../../../core/format/status_text.dart';

/// Coupons plateforme : la remise est payée par la plateforme (charge),
/// utilisable dans toutes les boutiques.
class AdminCouponsPage extends ConsumerStatefulWidget {
  const AdminCouponsPage({super.key});

  @override
  ConsumerState<AdminCouponsPage> createState() => _AdminCouponsPageState();
}

class _AdminCouponsPageState extends ConsumerState<AdminCouponsPage> {
  late Future<List<Map<String, dynamic>>> _future = _load();
  Map<String, dynamic>? _referral;
  Object? _referralError;

  @override
  void initState() {
    super.initState();
    _loadReferral();
  }

  Future<void> _loadReferral() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    if (_referralError != null && mounted) setState(() => _referralError = null);
    try {
      final d = await client.rpc('admin_referral_overview');
      if (!mounted) return;
      setState(() {
        if (d is Map) {
          _referral = Map<String, dynamic>.from(d);
        } else {
          _referral = null;
          _referralError = 'Réglages du parrainage introuvables.';
        }
      });
    } catch (e) {
      if (mounted) setState(() => _referralError = e);
    }
  }

  Future<void> _editReferral() async {
    // Sans réglages chargés, on n'ouvre pas le formulaire : il écraserait
    // les vrais réglages avec des valeurs par défaut.
    if (_referral == null || _referralError != null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Réglages du parrainage non chargés. Réessayez.')));
      await _loadReferral();
      return;
    }
    final s = _referral?['settings'] is Map
        ? Map<String, dynamic>.from(_referral!['settings'] as Map)
        : <String, dynamic>{};
    String v(String k) => '${(num.tryParse('${s[k]}') ?? 0).round()}';
    final fields = {
      'referee_amount': TextEditingController(text: v('referee_amount')),
      'referee_min_order': TextEditingController(text: v('referee_min_order')),
      'referrer_amount': TextEditingController(text: v('referrer_amount')),
      'referrer_min_order': TextEditingController(text: v('referrer_min_order')),
      'max_rewards': TextEditingController(text: '${s['max_rewards_per_referrer'] ?? 50}'),
    };
    var active = s['active'] == true;
    String? formError;
    Map<String, num>? readValues() {
      final out = <String, num>{};
      for (final e in fields.entries) {
        final value = e.key == 'max_rewards'
            ? parseWholeNumber(e.value.text)
            : parseFcfa(e.value.text, allowZero: true);
        if (value == null) return null;
        out[e.key] = value;
      }
      return out;
    }

    const labels = {
      'referee_amount': 'Coupon du filleul (FCFA)',
      'referee_min_order': 'Achat minimum du filleul (FCFA)',
      'referrer_amount': 'Coupon du parrain (FCFA)',
      'referrer_min_order': 'Achat minimum du parrain (FCFA)',
      'max_rewards': 'Récompenses max par parrain',
    };
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setLocal) => AlertDialog(
          title: const Text('Programme de parrainage'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: active,
                  onChanged: (x) => setLocal(() => active = x),
                  title: const Text('Programme ouvert'),
                ),
                for (final e in fields.entries)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: TextField(
                      controller: e.value,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(labelText: labels[e.key]),
                    ),
                  ),
                if (formError != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(formError!,
                        style: TextStyle(color: Theme.of(dialogContext).colorScheme.error)),
                  ),
                const SizedBox(height: 8),
                const Text('Les coupons de parrainage sont payés par la plateforme.',
                    style: TextStyle(fontSize: 12, color: Colors.black54)),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Annuler'),
            ),
            FilledButton(
              onPressed: () {
                if (readValues() == null) {
                  setLocal(() => formError =
                      'Montants invalides : indiquez des nombres en FCFA, ex. 1 000.');
                  return;
                }
                Navigator.pop(dialogContext, true);
              },
              child: const Text('Enregistrer'),
            ),
          ],
        ),
      ),
    );
    final values = readValues() ?? const <String, num>{};
    for (final c in fields.values) {
      c.dispose();
    }
    if (ok != true || !mounted || values.isEmpty) return;
    final confirmed = await confirmWithPersonalCode(context, ref,
        reason: 'Réglage du parrainage : confirmez avec votre code.');
    if (!confirmed || !mounted) return;
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    try {
      await client.rpc('admin_set_referral_program', params: {
        'p_active': active,
        'p_referee_amount': values['referee_amount'],
        'p_referee_min_order': values['referee_min_order'],
        'p_referrer_amount': values['referrer_amount'],
        'p_referrer_min_order': values['referrer_min_order'],
        'p_max_rewards': values['max_rewards']!.toInt(),
      });
      await _loadReferral();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Parrainage enregistré.')));
    } catch (e) {
      if (!mounted) return;
      final t = e.toString();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(t.contains('referral_amounts_required')
            ? 'Indiquez au moins un montant de coupon.'
            : _message(e)),
      ));
    }
  }

  Future<List<Map<String, dynamic>>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    final data = await client.rpc('admin_list_platform_coupons');
    return [
      for (final c in (data is List ? data : const []))
        if (c is Map) Map<String, dynamic>.from(c),
    ];
  }

  static const _errors = {
    'coupon_code_invalid': 'Code : 3 à 32 lettres, chiffres, - ou _.',
    'coupon_code_taken': 'Ce code existe déjà.',
    'percent_too_high': 'Remise en % : 90 % maximum.',
    'discount_above_minimum': 'La remise doit être inférieure au minimum d’achat.',
    'coupon_dates_invalid': 'La date de fin doit être après la date de début.',
    'max_uses_below_used': 'Le maximum ne peut pas être inférieur aux utilisations déjà faites.',
    'coupon_not_found': 'Coupon introuvable. Actualisez la page.',
    'personal_code_required': 'Code personnel requis.',
    'admin_required': 'Réservé aux administrateurs.',
  };

  String _message(Object e) {
    final t = e.toString();
    for (final x in _errors.entries) {
      if (t.contains(x.key)) return x.value;
    }
    return friendlyError(e);
  }

  Future<void> _create() async {
    final form = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const _CouponForm(),
    );
    if (form == null || !mounted) return;
    final ok = await confirmWithPersonalCode(context, ref,
        reason: 'Un coupon plateforme est payé par la plateforme. Confirmez avec votre code.');
    if (!ok || !mounted) return;
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    try {
      await client.rpc('admin_create_platform_coupon', params: {
        'p_code': form['code'],
        'p_discount_type': form['type'],
        'p_discount_value': form['value'],
        'p_min_order_amount': form['min'],
        'p_max_uses': form['max'],
        'p_starts_at': DateTime.now().toUtc().toIso8601String(),
        'p_ends_at': DateTime.now()
            .toUtc()
            .add(Duration(days: form['days'] as int))
            .toIso8601String(),
      });
      if (!mounted) return;
      setState(() => _future = _load());
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Coupon créé.')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(_message(e))));
    }
  }

  /// Modifie la remise, le minimum, le maximum d'utilisations et les dates.
  /// Le code personnel est demandé au moment d'enregistrer.
  Future<void> _edit(Map<String, dynamic> c) async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    final saved = await showCouponEditDialog(
      context,
      coupon: c,
      maxPercent: 90,
      fixedBelowMinimum: true,
      onSave: (values) async {
        final ok = await confirmWithPersonalCode(context, ref,
            reason: 'Un coupon plateforme est payé par la plateforme. Confirmez avec votre code.');
        if (!ok) throw StateError('personal_code_required');
        await client.rpc('admin_update_platform_coupon', params: values.toParams(c['id']));
      },
    );
    if (saved != true || !mounted) return;
    setState(() => _future = _load());
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Coupon modifié.')));
  }

  Future<void> _toggle(Map<String, dynamic> c, bool active) async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    try {
      await client.rpc('admin_set_platform_coupon_active',
          params: {'p_coupon_id': c['id'], 'p_active': active});
      if (mounted) setState(() => _future = _load());
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(_message(e))));
    }
  }

  Future<void> _setOptions(Map<String, dynamic> c,
      {String? visibility, bool? firstOrder}) async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    try {
      await client.rpc('set_coupon_options', params: {
        'p_coupon_id': c['id'],
        'p_visibility': visibility ?? c['visibility'] ?? 'PUBLIC',
        'p_first_order_only': firstOrder ?? c['first_order_only'] == true,
      });
      if (mounted) setState(() => _future = _load());
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(_message(e))));
    }
  }

  Future<void> _grant(Map<String, dynamic> c) async {
    final phone = TextEditingController();
    final choice = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Offrir ${c['code']}'),
        content: TextField(
          controller: phone,
          keyboardType: TextInputType.phone,
          decoration: const InputDecoration(
            labelText: 'Téléphone du client',
            hintText: 'Ex. 70 00 00 00',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, 'all'),
            child: const Text('À tous les clients'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, 'one'),
            child: const Text('À ce client'),
          ),
        ],
      ),
    );
    final number = phone.text.trim();
    phone.dispose();
    if (choice == null || !mounted) return;
    if (choice == 'all') {
      final ok = await confirmWithPersonalCode(context, ref,
          reason: 'Offrir ce coupon à tous les clients : confirmez avec votre code.');
      if (!ok || !mounted) return;
    }
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    try {
      final n = await client.rpc('admin_grant_coupon', params: {
        'p_coupon_id': c['id'],
        'p_phone': choice == 'one' ? number : null,
        'p_all': choice == 'all',
      });
      if (!mounted) return;
      setState(() => _future = _load());
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Coupon offert à ${countText(n, 'client(s)')}.')));
    } catch (e) {
      if (!mounted) return;
      final t = e.toString();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(t.contains('customer_not_found')
            ? 'Aucun client avec ce numéro.'
            : t.contains('phone_required')
                ? 'Saisissez un numéro de téléphone.'
                : _message(e)),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Coupons plateforme')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _create,
        icon: const Icon(Icons.add),
        label: const Text('Nouveau coupon'),
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(child: Text(_message(snap.error!)));
          }
          final list = snap.data ?? const [];
          return RefreshIndicator(
            onRefresh: () async => setState(() => _future = _load()),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
              children: [
                const Card(
                  color: AppColors.yellowSoft,
                  child: Padding(
                    padding: EdgeInsets.all(12),
                    child: Text(
                      'La remise d’un coupon plateforme est payée par la plateforme : '
                      'les vendeurs reçoivent leur prix complet. Les coupons de boutique, '
                      'eux, sont payés par le vendeur.',
                    ),
                  ),
                ),
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.card_giftcard),
                    title: Text(
                      _referralError != null
                          ? 'Parrainage : réglages non chargés'
                          : 'Parrainage : ${(_referral?['settings'] is Map && (_referral!['settings'] as Map)['active'] == true) ? 'ouvert' : 'fermé'}',
                    ),
                    subtitle: Text(
                      _referralError != null
                          ? friendlyError(_referralError)
                          : _referral == null
                              ? 'Chargement…'
                              : 'Filleuls ${_referral?['referrals'] ?? 0} • récompensés '
                                  '${_referral?['rewarded'] ?? 0} • coût ${fcfaText(_referral?['cost'] ?? 0)}',
                    ),
                    trailing: Icon(_referralError != null ? Icons.refresh : Icons.edit_outlined),
                    onTap: _referralError != null
                        ? _loadReferral
                        : _referral == null
                            ? null
                            : _editReferral,
                  ),
                ),
                const SizedBox(height: 8),
                if (list.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('Aucun coupon plateforme.', textAlign: TextAlign.center),
                  ),
                for (final c in list)
                  Card(
                    child: Column(
                      children: [
                        SwitchListTile(
                      value: c['active'] == true,
                      onChanged: (v) => _toggle(c, v),
                      title: Text('${c['code']}'),
                      subtitle: Text(
                        '${c['discount_type'] == 'PERCENT' ? '−${c['discount_value']} %' : '−${fcfaText(c['discount_value'])}'}'
                        ' • min ${fcfaText(c['min_order_amount'])}'
                        '\nUtilisé ${c['used_count']}/${c['max_uses'] ?? '∞'}'
                        ' • Coût ${fcfaText(c['cost'])}'
                        '\nFin : ${(c['ends_at'] ?? '').toString().split('T').first}',
                      ),
                      isThreeLine: true,
                    ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            children: [
                              FilterChip(
                                label: const Text('Privé'),
                                selected: c['visibility'] == 'PRIVATE',
                                onSelected: (v) => _setOptions(c,
                                    visibility: v ? 'PRIVATE' : 'PUBLIC'),
                              ),
                              FilterChip(
                                label: const Text('1re commande'),
                                selected: c['first_order_only'] == true,
                                onSelected: (v) => _setOptions(c, firstOrder: v),
                              ),
                              ActionChip(
                                avatar: const Icon(Icons.edit_outlined, size: 18),
                                label: const Text('Modifier'),
                                onPressed: () => _edit(c),
                              ),
                              if (c['active'] == true)
                                ActionChip(
                                  avatar: const Icon(Icons.send, size: 18),
                                  label: Text('Offrir (${c['recipients'] ?? 0})'),
                                  onPressed: () => _grant(c),
                                ),
                            ],
                          ),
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
  }
}

class _CouponForm extends StatefulWidget {
  const _CouponForm();

  @override
  State<_CouponForm> createState() => _CouponFormState();
}

class _CouponFormState extends State<_CouponForm> {
  final _code = TextEditingController();
  final _value = TextEditingController();
  final _min = TextEditingController(text: '0');
  final _max = TextEditingController();
  final _days = TextEditingController(text: '30');
  String _type = 'FIXED';
  String? _error;

  @override
  void dispose() {
    for (final c in [_code, _value, _min, _max, _days]) {
      c.dispose();
    }
    super.dispose();
  }

  void _save() {
    final code = _code.text.trim().toUpperCase();
    final value = _type == 'FIXED'
        ? parseFcfa(_value.text)
        : num.tryParse(_value.text.trim().replaceAll(',', '.'));
    final min = parseOptionalFcfa(_min.text, empty: 0) ?? 0;
    final max = _max.text.trim().isEmpty ? null : parseWholeNumber(_max.text);
    final days = parseWholeNumber(_days.text) ?? 0;
    String? e;
    if (!RegExp(r'^[A-Z0-9_-]{3,32}$').hasMatch(code)) {
      e = 'Code : 3 à 32 lettres, chiffres, - ou _.';
    } else if (value == null || value <= 0) {
      e = 'Valeur de remise invalide.';
    } else if (min < 0) {
      e = 'Achat minimum invalide. Indiquez un montant en FCFA, ex. 5 000.';
    } else if (_type == 'PERCENT' && value > 90) {
      e = '90 % maximum.';
    } else if (_type == 'FIXED' && min > 0 && value >= min) {
      e = 'La remise doit être inférieure au minimum d’achat.';
    } else if (_max.text.trim().isNotEmpty && (max == null || max <= 0)) {
      e = 'Nombre d’utilisations invalide.';
    } else if (days < 1 || days > 365) {
      e = 'Durée entre 1 et 365 jours.';
    }
    if (e != null) {
      setState(() => _error = e);
      return;
    }
    Navigator.pop(context, {
      'code': code,
      'type': _type,
      'value': value,
      'min': min,
      'max': max,
      'days': days,
    });
  }

  @override
  Widget build(BuildContext context) {
    InputDecoration d(String l) =>
        InputDecoration(labelText: l, border: const OutlineInputBorder());
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, MediaQuery.of(context).viewInsets.bottom + 16),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Nouveau coupon plateforme', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            TextField(
              controller: _code,
              textCapitalization: TextCapitalization.characters,
              decoration: d('Code (ex. BIENVENUE)'),
            ),
            const SizedBox(height: 10),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'FIXED', label: Text('Montant FCFA')),
                ButtonSegment(value: 'PERCENT', label: Text('Pourcentage')),
              ],
              selected: {_type},
              onSelectionChanged: (v) => setState(() => _type = v.first),
            ),
            const SizedBox(height: 10),
            TextField(controller: _value, keyboardType: TextInputType.number,
                decoration: d(_type == 'PERCENT' ? 'Remise (%)' : 'Remise (FCFA)')),
            const SizedBox(height: 10),
            TextField(controller: _min, keyboardType: TextInputType.number,
                decoration: d('Achat minimum (FCFA, 0 = sans minimum)')),
            const SizedBox(height: 10),
            TextField(controller: _max, keyboardType: TextInputType.number,
                decoration: d('Utilisations maximum (vide = illimité)')),
            const SizedBox(height: 10),
            TextField(controller: _days, keyboardType: TextInputType.number,
                decoration: d('Durée (jours)')),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_error!, style: const TextStyle(color: AppColors.danger)),
              ),
            const SizedBox(height: 12),
            const Text('Chaque client ne peut utiliser un coupon qu’une fois.',
                style: TextStyle(color: Colors.black54, fontSize: 12)),
            const SizedBox(height: 8),
            FilledButton(onPressed: _save, child: const Text('Créer')),
          ],
        ),
      ),
    );
  }
}
