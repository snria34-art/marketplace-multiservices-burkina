import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/format/error_text.dart';
import '../../../core/format/fcfa_text.dart';
import '../../../core/providers/repository_providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_back_button.dart';
import '../../checkout/friend_payment_share.dart' show safePaymentUri;
import '../data/mobile_money_repository.dart';
import '../mobile_money.dart';

/// Écran de paiement d'une commande par Orange Money, Moov Money ou Wave :
/// choix de l'opérateur, numéro, code Orange, attente de la validation,
/// réussite, refus et annulation.
class MobileMoneyPaymentPage extends ConsumerStatefulWidget {
  const MobileMoneyPaymentPage({
    super.key,
    required this.orderId,
    this.initialOperator,
    this.initialPhone,
    this.pollEvery = const Duration(seconds: 3),
  });

  final String orderId;
  final MobileMoneyOperator? initialOperator;
  final String? initialPhone;
  final Duration pollEvery;

  @override
  ConsumerState<MobileMoneyPaymentPage> createState() => _MobileMoneyPaymentPageState();
}

class _MobileMoneyPaymentPageState extends ConsumerState<MobileMoneyPaymentPage> {
  final _phone = TextEditingController();
  final _otp = TextEditingController();
  MobileMoneyOptions _options = MobileMoneyOptions.closed;
  MobileMoneyState? _state;
  MobileMoneyOperator? _operator;
  Object? _loadError;
  String? _formError;
  bool _busy = false;
  Timer? _poll;
  Timer? _clock;
  DateTime? _waitingSince;

  MobileMoneyGateway? get _gateway => ref.read(mobileMoneyProvider);

  @override
  void initState() {
    super.initState();
    _operator = widget.initialOperator;
    final phone = mobileMoneyPhone(widget.initialPhone);
    if (phone != null) _phone.text = formatBurkinaPhone(phone);
    _load();
  }

  @override
  void dispose() {
    _poll?.cancel();
    _clock?.cancel();
    _phone.dispose();
    _otp.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final gateway = _gateway;
    if (gateway == null) {
      setState(() => _loadError = StateError('Service de paiement indisponible.'));
      return;
    }
    setState(() => _loadError = null);
    try {
      final results = await Future.wait([gateway.options(), gateway.status(widget.orderId)]);
      if (!mounted) return;
      final options = results[0] as MobileMoneyOptions;
      final state = results[1] as MobileMoneyState;
      setState(() {
        _options = options;
        _operator ??= state.operator;
        if (_operator != null && !options.isAvailable(_operator!)) _operator = null;
        if (_operator == null) {
          for (final o in options.options) {
            if (o.available) {
              _operator = o.operator;
              break;
            }
          }
        }
      });
      _apply(state);
    } catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  void _apply(MobileMoneyState state) {
    if (!mounted) return;
    final wasWaiting = _state?.step == MobileMoneyStep.waiting;
    setState(() => _state = state);
    if (state.step == MobileMoneyStep.waiting) {
      _waitingSince ??= DateTime.now();
      _poll ??= Timer.periodic(widget.pollEvery, (_) => _refresh());
      _clock ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else {
      _poll?.cancel();
      _poll = null;
      _clock?.cancel();
      _clock = null;
      _waitingSince = null;
      if (wasWaiting && state.step == MobileMoneyStep.ready) _otp.clear();
    }
  }

  Future<void> _refresh() async {
    final gateway = _gateway;
    if (gateway == null) return;
    try {
      _apply(await gateway.status(widget.orderId));
    } catch (_) {
      // Réseau coupé : on réessaie au prochain tour, l'écran ne change pas.
    }
  }

  MobileMoneyFlow? get _flow => _operator == null ? null : _options.of(_operator!)?.flow;

  Future<void> _pay() async {
    final gateway = _gateway;
    final op = _operator;
    if (gateway == null || op == null || _busy) return;
    final phone = mobileMoneyPhone(_phone.text);
    if (phone == null) {
      setState(() => _formError = mobileMoneyErrorText('phone_invalid'));
      return;
    }
    final otp = _otp.text.replaceAll(' ', '');
    if (_flow == MobileMoneyFlow.otp && !RegExp(r'^[0-9]{4,8}$').hasMatch(otp)) {
      setState(() => _formError = mobileMoneyErrorText(otp.isEmpty ? 'otp_required' : 'otp_format_invalid'));
      return;
    }
    setState(() {
      _busy = true;
      _formError = null;
    });
    try {
      final state = await gateway.start(
        orderId: widget.orderId,
        operator: op,
        phone: phone,
        otp: _flow == MobileMoneyFlow.otp ? otp : null,
      );
      _apply(state);
      if (state.actionType == 'REDIRECT') await _openPaymentPage(state.actionUrl);
    } catch (e) {
      if (mounted) setState(() => _formError = mobileMoneyErrorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openPaymentPage(String? url) async {
    final uri = safePaymentUri(url);
    if (uri == null) {
      if (mounted) setState(() => _formError = 'Page de paiement indisponible. Réessayez.');
      return;
    }
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _stop() async {
    final gateway = _gateway;
    if (gateway == null || _busy) return;
    setState(() => _busy = true);
    try {
      _apply(await gateway.cancel(widget.orderId));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(mobileMoneyErrorText(e))));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _dialOrangeCode(num amount) async {
    final code = orangeOtpUssd(amount);
    await Clipboard.setData(ClipboardData(text: code));
    final opened = await launchUrl(Uri(scheme: 'tel', path: code.replaceAll('#', '%23')));
    if (!mounted) return;
    if (!opened) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Code copié : composez $code sur votre téléphone Orange.')),
      );
    }
  }

  Future<void> _payOnDelivery() async {
    final client = ref.read(supabaseProvider);
    if (client == null || _busy) return;
    setState(() => _busy = true);
    try {
      await client.rpc('choose_cash_on_delivery', params: {'p_order_id': widget.orderId});
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Commande confirmée : vous payerez à la livraison.')),
      );
      context.pushReplacement('/orders/${widget.orderId}');
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Paiement à la livraison impossible. ${friendlyError(e)}')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancelOrder() async {
    final client = ref.read(supabaseProvider);
    if (client == null || _busy) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Annuler cette commande ?'),
        content: const Text('Elle n’est pas payée. Les articles seront remis en stock.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Non')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Annuler la commande')),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    try {
      await client.rpc('cancel_unpaid_order', params: {'p_order_id': widget.orderId});
      await _refresh();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Annulation impossible. ${friendlyError(e)}')),
        );
      }
    }
  }

  void _toOrder() => context.pushReplacement('/orders/${widget.orderId}');

  // ---------------------------------------------------------------- Rendu

  @override
  Widget build(BuildContext context) {
    final state = _state;
    return Scaffold(
      appBar: AppBar(leading: const AppBackButton(), title: const Text('Paiement mobile')),
      body: SafeArea(
        child: state == null
            ? Center(
                child: _loadError == null
                    ? const CircularProgressIndicator()
                    : Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          Text(friendlyErrorWith('Paiement introuvable', _loadError),
                              textAlign: TextAlign.center),
                          const SizedBox(height: 12),
                          FilledButton(onPressed: _load, child: const Text('Réessayer')),
                        ]),
                      ),
              )
            : ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  if (_options.testMode || state.testMode) const _TestModeBanner(),
                  _AmountCard(amount: state.amount),
                  const SizedBox(height: 16),
                  ...switch (state.step) {
                    MobileMoneyStep.ready => _readyStep(state),
                    MobileMoneyStep.waiting => _waitingStep(state),
                    MobileMoneyStep.paid => _paidStep(state),
                    MobileMoneyStep.closed => _closedStep(state),
                  },
                ],
              ),
      ),
    );
  }

  List<Widget> _readyStep(MobileMoneyState state) {
    final op = _operator;
    final flow = _flow;
    final canPay = op != null && _options.isAvailable(op) && !_busy;
    final theme = Theme.of(context);
    return [
      if (state.lastError != null) ...[
        state.lastError == 'cancelled_by_customer'
            ? _Notice(
                icon: Icons.info_outline,
                color: AppColors.info,
                background: AppColors.infoSoft,
                text: failureReasonText(state.lastError),
              )
            : _Notice(
                icon: Icons.error_outline,
                color: AppColors.danger,
                background: AppColors.dangerSoft,
                text: failureReasonText(state.lastError),
              ),
        const SizedBox(height: 12),
      ],
      Text('Payer avec', style: theme.textTheme.titleMedium),
      const SizedBox(height: 8),
      for (final o in MobileMoneyOperator.values)
        _OperatorTile(
          operator: o,
          selected: o == op,
          available: _options.isAvailable(o),
          onTap: _busy ? null : () => setState(() {
            _operator = o;
            _formError = null;
          }),
        ),
      if (!_options.anyAvailable) ...[
        const SizedBox(height: 8),
        const _Notice(
          icon: Icons.schedule,
          color: AppColors.warning,
          background: AppColors.warningSoft,
          text: 'Le paiement mobile ouvre bientôt. Pour l’instant, payez à la livraison.',
        ),
      ],
      if (op != null && _options.isAvailable(op)) ...[
        const SizedBox(height: 16),
        TextField(
          key: const Key('mm-phone'),
          controller: _phone,
          enabled: !_busy,
          keyboardType: TextInputType.phone,
          autofillHints: const [AutofillHints.telephoneNumber],
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]'))],
          decoration: InputDecoration(
            labelText: 'Numéro ${op.label}',
            hintText: '70 12 34 56',
            prefixText: '+226 ',
            prefixIcon: const Icon(Icons.phone_android),
          ),
        ),
        const SizedBox(height: 12),
        if (flow == MobileMoneyFlow.otp) ...[
          _OrangeCodeHelp(amount: state.amount, onDial: () => _dialOrangeCode(state.amount)),
          const SizedBox(height: 12),
          TextField(
            key: const Key('mm-otp'),
            controller: _otp,
            enabled: !_busy,
            keyboardType: TextInputType.number,
            maxLength: 8,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(
              labelText: 'Code reçu par SMS',
              prefixIcon: Icon(Icons.password),
              counterText: '',
            ),
          ),
        ] else if (flow == MobileMoneyFlow.push)
          _Notice(
            icon: Icons.notifications_active_outlined,
            color: AppColors.info,
            background: AppColors.infoSoft,
            text: op == MobileMoneyOperator.wave
                ? 'Après « Payer », ouvrez Wave sur ce téléphone et validez le paiement.'
                : 'Après « Payer », vous recevez un message ${op.label} : '
                    'tapez votre code secret pour valider.',
          )
        else if (flow == MobileMoneyFlow.redirect)
          const _Notice(
            icon: Icons.lock_outline,
            color: AppColors.info,
            background: AppColors.infoSoft,
            text: 'Une page de paiement sécurisée va s’ouvrir. Revenez ici une fois le paiement fait.',
          ),
      ],
      if (_formError != null) ...[
        const SizedBox(height: 12),
        Text(_formError!, style: const TextStyle(color: AppColors.danger, fontWeight: FontWeight.w600)),
      ],
      const SizedBox(height: 16),
      FilledButton.icon(
        key: const Key('mm-pay'),
        onPressed: canPay ? _pay : null,
        icon: _busy
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.lock_outline),
        label: Text(_busy ? 'Envoi…' : 'Payer ${fcfaText(state.amount)}'),
      ),
      const SizedBox(height: 8),
      if (ref.read(supabaseProvider) != null) ...[
        TextButton.icon(
          onPressed: _busy ? null : _payOnDelivery,
          icon: const Icon(Icons.payments_outlined),
          label: const Text('Payer plutôt à la livraison'),
        ),
        TextButton.icon(
          onPressed: _busy ? null : _cancelOrder,
          icon: const Icon(Icons.cancel_outlined),
          style: TextButton.styleFrom(foregroundColor: AppColors.danger),
          label: const Text('Annuler la commande'),
        ),
      ],
    ];
  }

  List<Widget> _waitingStep(MobileMoneyState state) {
    final since = _waitingSince;
    final seconds = since == null ? 0 : DateTime.now().difference(since).inSeconds;
    final clock = '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
    final op = state.operator;
    return [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(children: [
            const SizedBox(width: 56, height: 56, child: CircularProgressIndicator(strokeWidth: 5)),
            const SizedBox(height: 16),
            Text('En attente de validation',
                style: Theme.of(context).textTheme.titleLarge, textAlign: TextAlign.center),
            const SizedBox(height: 8),
            Text(
              state.actionMessage ?? 'Validez le paiement sur votre téléphone.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            if (op != null || state.phoneHint != null)
              Text(
                [if (op != null) op.label, if (state.phoneHint != null) state.phoneHint!].join(' · '),
                style: const TextStyle(color: AppColors.textMuted),
              ),
            Text('Depuis $clock', style: const TextStyle(color: AppColors.textMuted)),
          ]),
        ),
      ),
      const SizedBox(height: 12),
      const _Notice(
        icon: Icons.info_outline,
        color: AppColors.info,
        background: AppColors.infoSoft,
        text: 'Gardez cet écran ouvert. Il se met à jour tout seul dès que l’opérateur répond.',
      ),
      const SizedBox(height: 16),
      if (state.actionType == 'REDIRECT' && state.actionUrl != null) ...[
        FilledButton.icon(
          onPressed: () => _openPaymentPage(state.actionUrl),
          icon: const Icon(Icons.open_in_new),
          label: const Text('Rouvrir la page de paiement'),
        ),
        const SizedBox(height: 8),
      ],
      OutlinedButton.icon(
        key: const Key('mm-stop'),
        onPressed: _busy ? null : _stop,
        icon: const Icon(Icons.close),
        label: const Text('Arrêter ce paiement'),
      ),
    ];
  }

  List<Widget> _paidStep(MobileMoneyState state) => [
        Card(
          color: AppColors.greenSoft,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(children: [
              const Icon(Icons.check_circle, color: AppColors.green, size: 64),
              const SizedBox(height: 12),
              Text('Paiement reçu',
                  style: Theme.of(context).textTheme.titleLarge, textAlign: TextAlign.center),
              const SizedBox(height: 8),
              Text(
                '${fcfaText(state.amount)} payés${state.operator == null ? '' : ' avec ${state.operator!.label}'}. '
                'Votre commande est confirmée.',
                textAlign: TextAlign.center,
              ),
            ]),
          ),
        ),
        const SizedBox(height: 16),
        FilledButton(
          key: const Key('mm-done'),
          onPressed: () => context.pushReplacement('/orders/${widget.orderId}/merci'),
          child: const Text('Voir le récapitulatif'),
        ),
      ];

  List<Widget> _closedStep(MobileMoneyState state) => [
        _Notice(
          icon: Icons.info_outline,
          color: AppColors.info,
          background: AppColors.infoSoft,
          text: state.orderStatus == 'CANCELLED'
              ? 'Cette commande est annulée : rien n’a été prélevé pour elle.'
              : 'Cette commande n’est plus à payer ici.',
        ),
        const SizedBox(height: 16),
        FilledButton(onPressed: _toOrder, child: const Text('Voir ma commande')),
      ];
}

class _TestModeBanner extends StatelessWidget {
  const _TestModeBanner();

  @override
  Widget build(BuildContext context) => const Padding(
        padding: EdgeInsets.only(bottom: 12),
        child: _Notice(
          icon: Icons.science_outlined,
          color: AppColors.onYellow,
          background: AppColors.yellow,
          text: 'MODE TEST : aucun argent ne bouge. Code Orange : 123456. '
              'Numéro finissant par 01 : solde insuffisant ; 02 : refusé ; 03 : sans réponse.',
        ),
      );
}

class _AmountCard extends StatelessWidget {
  const _AmountCard({required this.amount});

  final num amount;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 16),
          child: Column(children: [
            const Text('Montant à payer', style: TextStyle(color: AppColors.textMuted)),
            const SizedBox(height: 4),
            Text(
              fcfaText(amount),
              style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800),
            ),
          ]),
        ),
      );
}

class _OperatorTile extends StatelessWidget {
  const _OperatorTile({
    required this.operator,
    required this.selected,
    required this.available,
    required this.onTap,
  });

  final MobileMoneyOperator operator;
  final bool selected;
  final bool available;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: selected ? AppColors.green : AppColors.border, width: selected ? 2 : 1),
      ),
      child: ListTile(
        enabled: available,
        onTap: available ? onTap : null,
        leading: OperatorBadge(operator: operator, dimmed: !available),
        title: Text(operator.label, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: available ? null : const Text('Bientôt disponible'),
        trailing: selected
            ? const Icon(Icons.check_circle, color: AppColors.green)
            : const Icon(Icons.radio_button_unchecked, color: AppColors.border),
      ),
    );
  }
}

/// Pastille de couleur avec l'initiale de l'opérateur (pas de logo).
class OperatorBadge extends StatelessWidget {
  const OperatorBadge({super.key, required this.operator, this.dimmed = false});

  final MobileMoneyOperator operator;
  final bool dimmed;

  @override
  Widget build(BuildContext context) => CircleAvatar(
        radius: 18,
        backgroundColor: dimmed ? AppColors.border : operator.color,
        child: Text(
          operator.initial,
          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
        ),
      );
}

class _OrangeCodeHelp extends StatelessWidget {
  const _OrangeCodeHelp({required this.amount, required this.onDial});

  final num amount;
  final VoidCallback onDial;

  @override
  Widget build(BuildContext context) {
    final code = orangeOtpUssd(amount);
    return Card(
      color: const Color(0xFFFFF3E8),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Obtenir votre code Orange Money', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text('1. Composez $code sur votre téléphone Orange.'),
          const Text('2. Validez avec votre code secret : un code de paiement arrive par SMS.'),
          const Text('3. Tapez ce code ci-dessous, puis « Payer ».'),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: onDial,
            icon: const Icon(Icons.dialpad),
            label: Text('Composer $code'),
          ),
        ]),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.icon, required this.color, required this.background, required this.text});

  final IconData icon;
  final Color color;
  final Color background;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(10)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: TextStyle(color: color == AppColors.onYellow ? color : AppColors.ink))),
        ]),
      );
}
