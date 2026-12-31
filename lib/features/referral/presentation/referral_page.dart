import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/format/fcfa_text.dart';
import '../../../core/format/error_text.dart';

/// Parrainage : mon code à partager, et saisie du code d'un parrain.
class ReferralPage extends ConsumerStatefulWidget {
  const ReferralPage({super.key});

  @override
  ConsumerState<ReferralPage> createState() => _ReferralPageState();
}

class _ReferralPageState extends ConsumerState<ReferralPage> {
  late Future<Map<String, dynamic>> _future = _load();
  final _code = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<Map<String, dynamic>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const {};
    final data = await client.rpc('my_referral');
    return data is Map ? Map<String, dynamic>.from(data) : const {};
  }

  static const _errors = {
    'referral_inactive': 'Le parrainage n’est pas encore ouvert.',
    'referral_code_invalid': 'Code de parrainage inconnu.',
    'referral_self': 'Vous ne pouvez pas utiliser ce code.',
    'referral_already_used': 'Vous avez déjà un parrain.',
    'referral_new_customers_only': 'Le parrainage est réservé aux nouveaux clients.',
  };

  Future<void> _apply() async {
    final code = _code.text.trim();
    if (code.length < 4) return;
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    setState(() => _busy = true);
    try {
      final r = await client.rpc('apply_referral_code', params: {'p_code': code});
      if (!mounted) return;
      final coupon = r is Map ? r['coupon_code'] : null;
      final router = GoRouter.of(context);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(coupon == null
            ? 'Parrain enregistré.'
            : 'Bienvenue ! Votre coupon $coupon est dans Mes coupons.'),
        // Disparaît seul : ne reste pas affiché sur les autres écrans.
        persist: false,
        action: SnackBarAction(label: 'Voir', onPressed: () => router.push('/mes-coupons')),
      ));
      setState(() => _future = _load());
    } catch (e) {
      if (!mounted) return;
      final t = e.toString();
      final msg = _errors.entries
          .firstWhere((x) => t.contains(x.key), orElse: () => MapEntry('', friendlyError(e)))
          .value;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _f(Object? v) => fcfaText(v);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Parrainage')),
      body: FutureBuilder<Map<String, dynamic>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(
              child: TextButton(
                onPressed: () => setState(() => _future = _load()),
                child: const Text('Erreur de chargement. Réessayer'),
              ),
            );
          }
          final d = snap.data ?? const {};
          final active = d['active'] == true;
          final code = d['code']?.toString() ?? '—';
          final referrerAmount = num.tryParse('${d['referrer_amount']}') ?? 0;
          final refereeAmount = num.tryParse('${d['referee_amount']}') ?? 0;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                color: AppColors.red,
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    children: [
                      const Text('Mon code de parrainage',
                          style: TextStyle(color: Colors.white70)),
                      const SizedBox(height: 6),
                      Text(code,
                          style: const TextStyle(
                              color: Colors.white, fontSize: 34,
                              fontWeight: FontWeight.w900, letterSpacing: 4)),
                      const SizedBox(height: 10),
                      FilledButton.tonalIcon(
                        onPressed: () async {
                          await Clipboard.setData(ClipboardData(
                            text: 'Rejoins-moi sur Marketplace Burkina avec mon code $code'
                                '${refereeAmount > 0 ? ' : tu reçois ${_f(refereeAmount)} de réduction sur ta première commande' : ''}.',
                          ));
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                            content: Text('Message copié : collez-le dans WhatsApp ou un SMS.'),
                          ));
                        },
                        icon: const Icon(Icons.copy),
                        label: const Text('Copier l’invitation'),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              if (!active)
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(14),
                    child: Text('Le programme de parrainage n’est pas encore ouvert. '
                        'Gardez votre code : il servira dès l’ouverture.'),
                  ),
                )
              else
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Comment ça marche',
                            style: TextStyle(fontWeight: FontWeight.w700)),
                        const SizedBox(height: 6),
                        Text('1. Votre ami s’inscrit et saisit votre code avant sa première commande.'
                            '${refereeAmount > 0 ? ' Il reçoit un coupon de ${_f(refereeAmount)}'
                                '${(num.tryParse('${d['referee_min_order']}') ?? 0) > 0 ? ' dès ${_f(d['referee_min_order'])} d’achat' : ''}.' : ''}'),
                        Text('2. Quand sa première commande est livrée'
                            '${referrerAmount > 0 ? ', vous recevez un coupon de ${_f(referrerAmount)}.' : '.'}'),
                        const SizedBox(height: 10),
                        Text('Filleuls : ${d['invited'] ?? 0} • Récompensés : ${d['rewarded'] ?? 0}'),
                      ],
                    ),
                  ),
                ),
              if (d['can_enter_code'] == true) ...[
                const SizedBox(height: 16),
                const Text('Vous avez un code de parrainage ?',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                const SizedBox(height: 8),
                TextField(
                  controller: _code,
                  textCapitalization: TextCapitalization.characters,
                  decoration: InputDecoration(
                    labelText: 'Code du parrain',
                    suffixIcon: TextButton(
                      onPressed: _busy ? null : _apply,
                      child: const Text('Valider'),
                    ),
                  ),
                  onSubmitted: (_) => _apply(),
                ),
              ],
              if (d['referred_by_someone'] == true)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Text('Vous avez été parrainé. Merci !',
                      style: TextStyle(color: Colors.black54)),
                ),
            ],
          );
        },
      ),
    );
  }
}
