import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show OtpType, UserAttributes;

import '../../../core/providers/repository_providers.dart';
import '../../../core/format/error_text.dart';

class ForgotPasswordPage extends ConsumerStatefulWidget {
  const ForgotPasswordPage({super.key});

  @override
  ConsumerState<ForgotPasswordPage> createState() =>
      _ForgotPasswordPageState();
}

class _ForgotPasswordPageState extends ConsumerState<ForgotPasswordPage> {
  static String get _recoveryRedirect => kIsWeb
      ? Uri.base.resolve('/auth/recovery').toString()
      : 'marketplaceburkina://auth/recovery';

  final _email = TextEditingController();
  final _code = TextEditingController();
  final _password = TextEditingController();
  bool _loading = false;
  bool _sent = false;
  bool _hidePassword = true;

  @override
  void dispose() {
    _email.dispose();
    _code.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _sendRecoveryEmail() async {
    final client = ref.read(supabaseProvider);
    if (client == null) {
      _show('Le service de connexion est indisponible.');
      return;
    }

    final email = _email.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      _show('Saisissez une adresse email valide.');
      return;
    }

    setState(() => _loading = true);
    try {
      await client.auth.resetPasswordForEmail(
        email,
        redirectTo: _recoveryRedirect,
      );

      if (!mounted) return;
      setState(() => _sent = true);
    } catch (_) {
      // Do not reveal whether an email address belongs to an existing account.
      _show(
        'La demande n’a pas pu être envoyée. Vérifiez votre connexion et '
        'réessayez plus tard.',
      );
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Le code reçu par e-mail remplace le lien : rien à ouvrir, tout se fait
  /// dans l'application (le lien reste possible).
  Future<void> _resetWithCode() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    final code = normalizeEmailCode(_code.text);
    final password = _password.text;
    if (code == null) {
      _show('Saisissez le code reçu par e-mail (6 à 8 chiffres).');
      return;
    }
    if (password.length < 8) {
      _show('Le nouveau mot de passe doit contenir au moins 8 caractères.');
      return;
    }
    setState(() => _loading = true);
    try {
      await client.auth.verifyOTP(
        email: _email.text.trim(),
        token: code,
        type: OtpType.recovery,
      );
      await client.auth.updateUser(UserAttributes(password: password));
      if (!mounted) return;
      _show('Mot de passe changé. Vous êtes connecté.');
      context.go('/');
    } catch (error) {
      _show(recoveryCodeError('$error'));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _show(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Mot de passe oublié')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Icon(Icons.mark_email_unread_outlined, size: 52),
          const SizedBox(height: 16),
          Text(
            _sent
                ? 'Si un compte est associé à cette adresse, un e-mail vient '
                    'de partir (regardez aussi dans les spams). Saisissez le code '
                    'qu’il contient et votre nouveau mot de passe.'
                : 'Saisissez l’adresse email de votre compte. Nous vous '
                    'enverrons un lien sécurisé pour réinitialiser votre mot '
                    'de passe.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 20),
          if (!_sent) ...[
            TextField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              enabled: !_loading,
              decoration: const InputDecoration(
                labelText: 'Adresse email',
                prefixIcon: Icon(Icons.email_outlined),
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _loading ? null : _sendRecoveryEmail,
              child: Text(
                _loading ? 'Envoi en cours…' : 'Envoyer le lien',
              ),
            ),
          ] else ...[
            TextField(
              controller: _code,
              keyboardType: TextInputType.number,
              autofillHints: const [AutofillHints.oneTimeCode],
              maxLength: 8,
              enabled: !_loading,
              decoration: const InputDecoration(
                labelText: 'Code reçu par e-mail',
                prefixIcon: Icon(Icons.pin_outlined),
              ),
            ),
            TextField(
              controller: _password,
              obscureText: _hidePassword,
              autofillHints: const [AutofillHints.newPassword],
              enabled: !_loading,
              decoration: InputDecoration(
                labelText: 'Nouveau mot de passe (8 caractères minimum)',
                prefixIcon: const Icon(Icons.lock_outline),
                suffixIcon: IconButton(
                  onPressed: () => setState(() => _hidePassword = !_hidePassword),
                  icon: Icon(_hidePassword ? Icons.visibility : Icons.visibility_off),
                ),
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _loading ? null : _resetWithCode,
              child: Text(_loading ? 'Vérification…' : 'Changer mon mot de passe'),
            ),
            OutlinedButton(
              onPressed: _loading ? null : () => setState(() => _sent = false),
              child: const Text('Renvoyer un e-mail'),
            ),
          ],
          TextButton(
            onPressed: _loading ? null : () => Navigator.of(context).maybePop(),
            child: const Text('Retour à la connexion'),
          ),
        ],
      ),
    );
  }
}


/// « 123 456 » → « 123456 ». Supabase envoie 6 chiffres (8 selon réglage).
String? normalizeEmailCode(String raw) {
  final digits = raw.replaceAll(RegExp(r'\D'), '');
  return RegExp(r'^\d{6,8}$').hasMatch(digits) ? digits : null;
}

String recoveryCodeError(String error) {
  final e = error.toLowerCase();
  if (e.contains('expired') || e.contains('invalid') || e.contains('otp')) {
    return 'Code incorrect ou expiré. Touchez « Renvoyer un e-mail ».';
  }
  if (e.contains('same') && e.contains('password')) {
    return 'Choisissez un mot de passe différent de l’ancien.';
  }
  if (e.contains('weak') || e.contains('password')) {
    return 'Mot de passe trop faible : mélangez lettres et chiffres.';
  }
  if (e.contains('rate') || e.contains('security purposes')) {
    return 'Trop d’essais. Patientez une minute.';
  }
  return 'Impossible de changer le mot de passe. ${friendlyError(error)}';
}
