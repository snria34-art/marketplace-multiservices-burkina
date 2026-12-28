// ignore_for_file: use_build_context_synchronously  (les helpers vérifient context.mounted)
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/format/input_parse.dart';
import '../../../core/format/fcfa_text.dart';

String planErrorLabel(Object e) {
  final t = e.toString();
  if (t.contains('monthly_not_available')) return 'L’abonnement mensuel n’est pas encore proposé.';
  if (t.contains('plan_change_too_soon')) return 'Vous pouvez changer de forfait une fois tous les 30 jours.';
  if (t.contains('seller_required')) return 'Réservé aux vendeurs.';
  if (t.contains('owner_only')) return 'Réservé au propriétaire.';
  if (t.contains('seller_not_on_monthly_plan')) return 'Ce vendeur n’a pas choisi l’abonnement mensuel.';
  if (t.contains('amount_invalid')) return 'Montant invalide.';
  return 'Une erreur est survenue. Réessayez.';
}

/// Message de lancement : tant qu'aucune commission n'est fixée (0 %), le
/// vendeur garde 100 % de ses ventes. Rien à reprogrammer quand elle change.
String? launchOfferText(num rate) => rate <= 0
    ? 'Offre de lancement : 0 % de commission. Vous gardez 100 % de vos ventes. '
        'Nous vous préviendrons 30 jours avant tout changement.'
    : null;

/// Texte court d'un forfait, utilisé dans l'espace vendeur et chez le propriétaire.
String planLabel(String plan) => plan == 'MONTHLY' ? 'Abonnement mensuel' : 'Commission en pourcentage';

/// « 2027-01-26 » → « 26/01/2027 » ; renvoie [fallback] si la date est vide.
String _day(Object? value, [String fallback = '']) {
  final date = DateTime.tryParse('${value ?? ''}');
  if (date == null) return fallback;
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(date.day)}/${two(date.month)}/${date.year}';
}

/// La base garde la fin de période exclue : dernier jour payé = veille.
String _lastPaidDay(Object? value) {
  final date = DateTime.tryParse('${value ?? ''}');
  if (date == null) return '-';
  return _day(date.subtract(const Duration(days: 1)).toIso8601String());
}

void _say(BuildContext c, String t) {
  if (c.mounted) ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(t)));
}

/// Le vendeur choisit : commission en pourcentage ou abonnement mensuel.
class SellerPlanPage extends ConsumerStatefulWidget {
  const SellerPlanPage({super.key});

  @override
  ConsumerState<SellerPlanPage> createState() => _SellerPlanPageState();
}

class _SellerPlanPageState extends ConsumerState<SellerPlanPage> {
  late Future<Map<String, dynamic>> _future = _load();

  Future<Map<String, dynamic>> _load() async {
    final r = await ref.read(supabaseProvider)!.rpc('seller_get_plan');
    return r is Map ? Map<String, dynamic>.from(r) : const {};
  }

  Future<void> _choose(String plan) async {
    try {
      await ref.read(supabaseProvider)!.rpc('seller_choose_plan', params: {'p_plan': plan});
      _say(context, 'Forfait enregistré.');
    } catch (e) {
      _say(context, planErrorLabel(e));
    }
    setState(() => _future = _load());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Mon forfait')),
      body: FutureBuilder<Map<String, dynamic>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) return Center(child: Text(planErrorLabel(snap.error!)));
          final d = snap.data ?? const {};
          final plan = (d['plan'] ?? 'PERCENT').toString();
          final fee = d['monthly_fee'] as num?;
          final rate = (d['percent_rate'] as num?) ?? 0;
          final launch = launchOfferText(rate);
          return ListView(padding: const EdgeInsets.all(12), children: [
            if (launch != null)
              Card(
                color: AppColors.greenSoft,
                child: ListTile(
                  leading: const Icon(Icons.celebration_outlined, color: AppColors.green),
                  title: Text(launch),
                ),
              ),
            Card(
              child: ListTile(
                leading: Icon(plan == 'PERCENT' ? Icons.radio_button_checked : Icons.radio_button_off),
                onTap: () => _choose('PERCENT'),
                title: const Text('Commission en pourcentage'),
                subtitle: Text(rate <= 0
                    ? 'Aucune commission pour le moment. Rien à payer si vous ne vendez pas.'
                    : 'Vous payez $rate % sur chaque vente livrée. Rien à payer si vous ne vendez pas.'),
              ),
            ),
            Card(
              child: ListTile(
                leading: Icon(plan == 'MONTHLY' ? Icons.radio_button_checked : Icons.radio_button_off),
                enabled: fee != null,
                onTap: fee == null ? null : () => _choose('MONTHLY'),
                title: const Text('Abonnement mensuel'),
                subtitle: Text(fee == null
                    ? 'Pas encore proposé.'
                    : '${fcfaText(fee)} par mois, sans commission sur vos ventes pendant le mois payé.'),
              ),
            ),
            if (plan == 'MONTHLY')
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  d['monthly_active'] == true
                      ? 'Abonnement payé jusqu’au ${_lastPaidDay(d['paid_until'])} inclus.'
                      : 'Abonnement non payé : la commission en pourcentage s’applique tant que le paiement n’est pas enregistré par la plateforme.',
                ),
              ),
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text('Vous pouvez changer de forfait une fois tous les 30 jours.',
                  style: TextStyle(fontSize: 12)),
            ),
          ]);
        },
      ),
    );
  }
}

/// Propriétaire : montant de l'abonnement, forfait de chaque vendeur, paiements reçus.
class OwnerPlansPage extends ConsumerStatefulWidget {
  const OwnerPlansPage({super.key});

  @override
  ConsumerState<OwnerPlansPage> createState() => _OwnerPlansPageState();
}

class _OwnerPlansPageState extends ConsumerState<OwnerPlansPage> {
  late Future<Map<String, dynamic>> _future = _load();
  final Set<String> _paying = {};

  Future<Map<String, dynamic>> _load() async {
    final r = await ref.read(supabaseProvider)!.rpc('owner_seller_plans');
    return r is Map ? Map<String, dynamic>.from(r) : const {};
  }

  void _reload() => setState(() => _future = _load());

  Future<void> _setFee(num? current) async {
    final c = TextEditingController(text: current?.round().toString() ?? '');
    String? error;
    final go = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setDialogState) => AlertDialog(
          title: const Text('Abonnement mensuel'),
          content: TextField(
            controller: c,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
                labelText: 'Montant par mois (FCFA)',
                helperText: '0 = ne plus proposer l’abonnement',
                errorText: error),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
            FilledButton(
              onPressed: () {
                if (parseFcfa(c.text, allowZero: true) == null) {
                  setDialogState(() => error = 'Montant invalide, ex. 5 000.');
                  return;
                }
                Navigator.pop(d, true);
              },
              child: const Text('Enregistrer'),
            ),
          ],
        ),
      ),
    );
    final amount = parseFcfa(c.text, allowZero: true);
    c.dispose();
    if (go != true || amount == null) return;
    try {
      await ref.read(supabaseProvider)!.rpc('owner_set_monthly_fee',
          params: {'p_amount': amount});
    } catch (e) {
      _say(context, planErrorLabel(e));
    }
    if (mounted) _reload();
  }

  Future<void> _paid(String sellerId, String name) async {
    if (_paying.contains(sellerId)) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Enregistrer 1 mois payé ?'),
        content: Text('Confirmez que $name a bien payé 1 mois d’abonnement. '
            'Son abonnement sera prolongé de 1 mois.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Confirmer')),
        ],
      ),
    );
    if (yes != true || !mounted || _paying.contains(sellerId)) return;
    setState(() => _paying.add(sellerId));
    try {
      final until = await ref.read(supabaseProvider)!.rpc('owner_record_plan_payment',
          params: {'p_seller_id': sellerId, 'p_months': 1});
      final day = until == null ? '-' : _lastPaidDay(until);
      _say(context, day == '-'
          ? 'Paiement enregistré.'
          : 'Paiement enregistré : abonnement valable jusqu’au $day inclus.');
    } catch (e) {
      _say(context, planErrorLabel(e));
    }
    if (!mounted) return;
    setState(() => _paying.remove(sellerId));
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Forfaits des vendeurs')),
      body: FutureBuilder<Map<String, dynamic>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) return Center(child: Text(planErrorLabel(snap.error!)));
          final d = snap.data ?? const {};
          final fee = d['monthly_fee'] as num?;
          final sellers = [
            for (final x in (d['sellers'] is List ? d['sellers'] as List : const []))
              if (x is Map) Map<String, dynamic>.from(x)
          ];
          return ListView(padding: const EdgeInsets.all(12), children: [
            Card(
              child: ListTile(
                title: Text(fee == null ? 'Abonnement mensuel : non proposé' : 'Abonnement mensuel : ${fcfaText(fee)}'),
                subtitle: const Text('Le taux de commission se règle dans la page finance.'),
                trailing: TextButton(onPressed: () => _setFee(fee), child: const Text('Modifier')),
              ),
            ),
            for (final s in sellers)
              Card(
                child: ListTile(
                  title: Text('${s['name'] ?? 'Vendeur'}'),
                  subtitle: Text(
                    '${planLabel('${s['plan']}')}'
                    '${s['plan'] == 'MONTHLY' ? '\nPayé jusqu’au : ${s['paid_until'] == null ? 'jamais' : '${_lastPaidDay(s['paid_until'])} inclus'}' : ''}',
                  ),
                  isThreeLine: s['plan'] == 'MONTHLY',
                  trailing: s['plan'] == 'MONTHLY'
                      ? FilledButton(
                          onPressed: _paying.contains('${s['seller_id']}')
                              ? null
                              : () => _paid('${s['seller_id']}', '${s['name'] ?? 'Ce vendeur'}'),
                          child: const Text('1 mois reçu'))
                      : null,
                ),
              ),
          ]);
        },
      ),
    );
  }
}
