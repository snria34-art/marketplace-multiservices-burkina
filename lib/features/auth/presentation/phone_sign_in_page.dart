import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/auth/burkina_phone_number.dart';
import '../../../core/providers/repository_providers.dart';
import '../../../core/routing/route_access.dart';

/// Connexion / inscription par code SMS sur un mobile +226 (AUD-19).
///
/// Nécessite un fournisseur SMS configuré dans Supabase
/// (Authentication > Providers > Phone). Sans fournisseur, l'écran affiche
/// un message clair et ne crée aucun compte.
class PhoneSignInPage extends ConsumerStatefulWidget {
  const PhoneSignInPage({super.key});

  @override
  ConsumerState<PhoneSignInPage> createState() => _PhoneSignInPageState();
}

class _PhoneSignInPageState extends ConsumerState<PhoneSignInPage> {
  static const _resendDelay = 60;

  final _phone = TextEditingController();
  final _code = TextEditingController();
  BurkinaPhoneNumber? _sentTo;
  bool _loading = false;
  int _cooldown = 0;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    _phone.dispose();
    _code.dispose();
    super.dispose();
  }

  void _startCooldown() {
    _timer?.cancel();
    setState(() => _cooldown = _resendDelay);
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || _cooldown <= 1) {
        timer.cancel();
        if (mounted) setState(() => _cooldown = 0);
        return;
      }
      setState(() => _cooldown--);
    });
  }

  Future<void> _sendCode() async {
    final client = ref.read(supabaseProvider);
    if (client == null) {
      _show('Configurez SUPABASE_URL et SUPABASE_PUBLISHABLE_KEY.');
      return;
    }
    final number = BurkinaPhoneNumber.tryParse(_phone.text);
    if (number == null) {
      _show('Saisissez un numéro mobile burkinabè (8 chiffres, ex. 70 12 34 56).');
      return;
    }

    setState(() => _loading = true);
    try {
      await client.auth.signInWithOtp(phone: number.e164, shouldCreateUser: true);
      if (!mounted) return;
      setState(() => _sentTo = number);
      _code.clear();
      _startCooldown();
      _show('Code envoyé au ${number.display}.');
    } catch (error) {
      _show(describePhoneAuthError(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _verify() async {
    final client = ref.read(supabaseProvider);
    final number = _sentTo;
    if (client == null || number == null) return;
    final code = _code.text.trim();
    if (!isValidSmsCode(code)) {
      _show('Le code reçu par SMS contient 6 chiffres.');
      return;
    }

    setState(() => _loading = true);
    try {
      await client.auth.verifyOTP(phone: number.e164, token: code, type: OtpType.sms);
      if (!mounted) return;
      final returnTo = sanitizeInternalLocation(
        GoRouterState.of(context).uri.queryParameters['from'],
      );
      context.go(returnTo ?? '/');
    } catch (error) {
      _show(describePhoneAuthError(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _show(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final sentTo = _sentTo;

    return Scaffold(
      appBar: AppBar(title: const Text('Connexion par SMS')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          TextField(
            controller: _phone,
            enabled: !_loading && sentTo == null,
            keyboardType: TextInputType.phone,
            autofillHints: const [AutofillHints.telephoneNumberNational],
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9 +]'))],
            decoration: const InputDecoration(
              labelText: 'Numéro mobile',
              prefixText: '+226 ',
              hintText: '70 12 34 56',
              prefixIcon: Icon(Icons.phone_android_outlined),
            ),
          ),
          const SizedBox(height: 18),
          if (sentTo == null)
            FilledButton(
              onPressed: _loading ? null : _sendCode,
              child: Text(_loading ? 'Envoi…' : 'Recevoir un code'),
            )
          else ...[
            Text('Code envoyé au ${sentTo.display}'),
            const SizedBox(height: 12),
            TextField(
              controller: _code,
              enabled: !_loading,
              keyboardType: TextInputType.number,
              autofillHints: const [AutofillHints.oneTimeCode],
              maxLength: 6,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(
                labelText: 'Code à 6 chiffres',
                prefixIcon: Icon(Icons.sms_outlined),
              ),
            ),
            FilledButton(
              onPressed: _loading ? null : _verify,
              child: Text(_loading ? 'Vérification…' : 'Valider'),
            ),
            TextButton(
              onPressed: _loading || _cooldown > 0 ? null : _sendCode,
              child: Text(_cooldown > 0 ? 'Renvoyer le code (${_cooldown}s)' : 'Renvoyer le code'),
            ),
            TextButton(
              onPressed: _loading
                  ? null
                  : () => setState(() {
                        _sentTo = null;
                        _timer?.cancel();
                        _cooldown = 0;
                      }),
              child: const Text('Changer de numéro'),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            'Un SMS peut être facturé par votre opérateur. Aucun mot de passe n\'est nécessaire.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}
