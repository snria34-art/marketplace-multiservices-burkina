import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show AuthResponse, OtpType, UserAttributes;

import '../../../core/auth/auth_redirect.dart';
import '../../../core/format/error_text.dart';
import '../../../core/format/input_parse.dart';
import '../../../core/providers/repository_providers.dart';
import '../../auth/presentation/forgot_password_page.dart' show normalizeEmailCode;

/// Nouvelle adresse e-mail de connexion : null si elle est valable.
String? newLoginEmailError(String raw, {String? current}) {
  final email = raw.trim().toLowerCase();
  if (email.isEmpty) return 'Saisissez la nouvelle adresse e-mail.';
  if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
    return 'Adresse e-mail invalide.';
  }
  if (current != null && email == current.trim().toLowerCase()) {
    return 'C’est déjà votre adresse de connexion.';
  }
  return null;
}

/// Nouveau numéro de connexion (Burkina) : null si valable.
/// [current] est le numéro du compte tel que Supabase le garde (« 22670… »).
String? newLoginPhoneError(String raw, {String? current}) {
  final phone = normalizeBurkinaPhone(raw);
  if (phone == null) return phoneHelpText;
  final currentDigits = (current ?? '').replaceAll(RegExp(r'\D'), '');
  if (currentDigits.isNotEmpty && phone.substring(1) == currentDigits) {
    return 'C’est déjà votre numéro de connexion.';
  }
  return null;
}

/// « 22670123456 » → « +226 70 12 34 56 » ; vide → « Aucun ».
String loginPhoneLabel(String? phone) {
  final digits = (phone ?? '').replaceAll(RegExp(r'\D'), '');
  if (digits.isEmpty) return 'Aucun';
  final m = RegExp(r'^226(\d{2})(\d{2})(\d{2})(\d{2})$').firstMatch(digits);
  if (m == null) return '+$digits';
  return '+226 ${m.group(1)} ${m.group(2)} ${m.group(3)} ${m.group(4)}';
}

/// Changer l'e-mail ou le numéro de téléphone qui sert à se connecter.
class LoginChangePage extends ConsumerStatefulWidget {
  const LoginChangePage({super.key});

  @override
  ConsumerState<LoginChangePage> createState() => _LoginChangePageState();
}

class _LoginChangePageState extends ConsumerState<LoginChangePage> {
  final _email = TextEditingController();
  final _emailCode = TextEditingController();
  final _phone = TextEditingController();
  final _phoneCode = TextEditingController();
  String? _emailSentTo;
  String? _phoneSentTo;
  String? _emailError;
  String? _phoneError;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_email, _emailCode, _phone, _phoneCode]) {
      c.dispose();
    }
    super.dispose();
  }

  void _say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _run(Future<void> Function() action, String lead) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (error) {
      _say(friendlyErrorWith(lead, error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendEmail() async {
    final client = ref.read(supabaseProvider);
    final user = client?.auth.currentUser;
    if (client == null || user == null) return;
    final error = newLoginEmailError(_email.text, current: user.email);
    if (error != null) {
      setState(() => _emailError = error);
      return;
    }
    final email = _email.text.trim().toLowerCase();
    setState(() => _emailError = null);
    await _run(() async {
      await client.auth.updateUser(
        UserAttributes(email: email),
        emailRedirectTo: authCallbackRedirect(),
      );
      if (mounted) setState(() => _emailSentTo = email);
    }, 'E-mail non envoyé');
  }

  Future<void> _confirmEmail() async {
    final client = ref.read(supabaseProvider);
    final newEmail = _emailSentTo;
    if (client == null || newEmail == null) return;
    final code = normalizeEmailCode(_emailCode.text);
    if (code == null) {
      _say('Saisissez le code reçu par e-mail (6 à 8 chiffres).');
      return;
    }
    final oldEmail = client.auth.currentUser?.email;
    await _run(() async {
      AuthResponse response;
      try {
        response = await client.auth.verifyOTP(
          email: newEmail,
          token: code,
          type: OtpType.emailChange,
        );
      } catch (_) {
        // Le code peut venir de l'ancienne adresse (double confirmation).
        if (oldEmail == null || oldEmail.isEmpty) rethrow;
        response = await client.auth.verifyOTP(
          email: oldEmail,
          token: code,
          type: OtpType.emailChange,
        );
      }
      _emailCode.clear();
      if (!mounted) return;
      if (response.user?.email?.toLowerCase() == newEmail) {
        setState(() {
          _emailSentTo = null;
          _email.clear();
        });
        _say('Adresse e-mail de connexion changée.');
      } else {
        setState(() {});
        _say('Code accepté. Confirmez aussi avec le code envoyé à l’autre adresse.');
      }
    }, 'Code refusé');
  }

  Future<void> _sendPhone() async {
    final client = ref.read(supabaseProvider);
    final user = client?.auth.currentUser;
    if (client == null || user == null) return;
    final error = newLoginPhoneError(_phone.text, current: user.phone);
    if (error != null) {
      setState(() => _phoneError = error);
      return;
    }
    final phone = normalizeBurkinaPhone(_phone.text)!;
    setState(() => _phoneError = null);
    await _run(() async {
      await client.auth.updateUser(UserAttributes(phone: phone));
      if (mounted) setState(() => _phoneSentTo = phone);
    }, 'SMS non envoyé');
  }

  Future<void> _confirmPhone() async {
    final client = ref.read(supabaseProvider);
    final phone = _phoneSentTo;
    if (client == null || phone == null) return;
    final code = _phoneCode.text.replaceAll(RegExp(r'\D'), '');
    if (code.length != 6) {
      _say('Le code contient 6 chiffres.');
      return;
    }
    await _run(() async {
      await client.auth.verifyOTP(
        phone: phone,
        token: code,
        type: OtpType.phoneChange,
      );
      _phoneCode.clear();
      if (!mounted) return;
      setState(() {
        _phoneSentTo = null;
        _phone.clear();
      });
      _say('Numéro de connexion changé.');
    }, 'Code refusé');
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(supabaseProvider)?.auth.currentUser;
    final email = user?.email ?? '';
    return Scaffold(
      appBar: AppBar(title: const Text('E-mail et téléphone de connexion')),
      body: user == null
          ? const Center(child: Text('Connectez-vous d’abord.'))
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Card(
                  child: Column(
                    children: [
                      ListTile(
                        leading: const Icon(Icons.email_outlined),
                        title: const Text('E-mail de connexion'),
                        subtitle: Text(email.isEmpty ? 'Aucun' : email),
                      ),
                      ListTile(
                        leading: const Icon(Icons.phone_android),
                        title: const Text('Téléphone de connexion'),
                        subtitle: Text(loginPhoneLabel(user.phone)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                const Text('Nouvelle adresse e-mail',
                    style: TextStyle(fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                TextField(
                  controller: _email,
                  enabled: !_busy && _emailSentTo == null,
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: const [AutofillHints.email],
                  onChanged: (_) {
                    if (_emailError != null) setState(() => _emailError = null);
                  },
                  decoration: InputDecoration(
                    labelText: 'Nouvelle adresse e-mail',
                    errorText: _emailError,
                  ),
                ),
                const SizedBox(height: 8),
                if (_emailSentTo == null)
                  FilledButton(
                    onPressed: _busy ? null : _sendEmail,
                    child: const Text('Changer l’e-mail'),
                  )
                else ...[
                  Text(
                    'Un e-mail de confirmation est parti vers $_emailSentTo '
                    '(regardez aussi dans les spams). Ouvrez le lien qu’il '
                    'contient, ou saisissez ici le code reçu. '
                    '${email.isEmpty ? '' : 'Un e-mail peut aussi arriver à votre adresse actuelle : confirmez-le de la même façon. '}'
                    'Tant que ce n’est pas confirmé, l’ancienne adresse reste valable.',
                  ),
                  TextField(
                    controller: _emailCode,
                    enabled: !_busy,
                    keyboardType: TextInputType.number,
                    autofillHints: const [AutofillHints.oneTimeCode],
                    maxLength: 8,
                    decoration: const InputDecoration(labelText: 'Code reçu par e-mail'),
                  ),
                  FilledButton(
                    onPressed: _busy ? null : _confirmEmail,
                    child: const Text('Valider le code'),
                  ),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                              _emailSentTo = null;
                              _emailCode.clear();
                            }),
                    child: const Text('Changer d’adresse ou renvoyer'),
                  ),
                ],
                const Divider(height: 32),
                const Text('Nouveau numéro de téléphone',
                    style: TextStyle(fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                TextField(
                  controller: _phone,
                  enabled: !_busy && _phoneSentTo == null,
                  keyboardType: TextInputType.phone,
                  autofillHints: const [AutofillHints.telephoneNumber],
                  onChanged: (_) {
                    if (_phoneError != null) setState(() => _phoneError = null);
                  },
                  decoration: InputDecoration(
                    labelText: 'Nouveau numéro',
                    prefixText: '+226 ',
                    hintText: '70 12 34 56',
                    errorText: _phoneError,
                  ),
                ),
                const SizedBox(height: 8),
                if (_phoneSentTo == null)
                  FilledButton(
                    onPressed: _busy ? null : _sendPhone,
                    child: const Text('Recevoir le code par SMS'),
                  )
                else ...[
                  Text('Code envoyé par SMS au $_phoneSentTo.'),
                  TextField(
                    controller: _phoneCode,
                    enabled: !_busy,
                    keyboardType: TextInputType.number,
                    autofillHints: const [AutofillHints.oneTimeCode],
                    maxLength: 6,
                    decoration: const InputDecoration(labelText: 'Code à 6 chiffres'),
                  ),
                  FilledButton(
                    onPressed: _busy ? null : _confirmPhone,
                    child: const Text('Valider le numéro'),
                  ),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                              _phoneSentTo = null;
                              _phoneCode.clear();
                            }),
                    child: const Text('Changer de numéro ou renvoyer'),
                  ),
                ],
                const SizedBox(height: 8),
                const Text(
                  'Le téléphone de contact de votre profil (pour les livreurs) '
                  'ne change pas ici.',
                  style: TextStyle(color: Colors.black54),
                ),
              ],
            ),
    );
  }
}
