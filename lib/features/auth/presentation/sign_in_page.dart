import '../../../core/format/input_parse.dart';
export '../../../core/format/input_parse.dart' show normalizeBurkinaPhone;
import '../../legal/legal_texts.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show OtpType;

import '../../../core/auth/auth_redirect.dart';
import '../../../core/providers/repository_providers.dart';
import '../../../core/routing/route_access.dart';
import '../../../core/format/error_text.dart';
import '../../geo/geo_repository.dart';
import 'customer_details.dart';

class SignInPage extends ConsumerStatefulWidget {
  const SignInPage({super.key});

  @override
  ConsumerState<SignInPage> createState() => _SignInPageState();
}

class _SignInPageState extends ConsumerState<SignInPage> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _signUp = false;
  bool _acceptTerms = false;
  bool _loading = false;

  // Connexion par téléphone : code à 6 chiffres reçu par SMS.
  bool _byPhone = false;
  final _phone = TextEditingController();
  final _code = TextEditingController();
  String? _codeSentTo;

  // Inscription : prénom, nom et adresse du client.
  final _first = TextEditingController();
  final _last = TextEditingController();
  final _deliveryPhone = TextEditingController();
  final _addressLine = TextEditingController();
  GeoSelection? _geo;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _phone.dispose();
    _code.dispose();
    _first.dispose();
    _last.dispose();
    _deliveryPhone.dispose();
    _addressLine.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final client = ref.read(supabaseProvider);
    if (client == null) {
      _show('Configurez SUPABASE_URL et SUPABASE_PUBLISHABLE_KEY.');
      return;
    }

    final email = _email.text.trim();
    final password = _password.text;

    if (email.isEmpty || password.length < 6) {
      _show(
        'Saisissez un email valide et un mot de passe d’au moins 6 caractères.',
      );
      return;
    }

    final details = CustomerDetails(
      firstName: _first.text,
      lastName: _last.text,
      phone: _deliveryPhone.text,
      addressLine: _addressLine.text,
      geo: _geo,
    );
    if (_signUp) {
      final missing = customerDetailsError(details);
      if (missing != null) {
        _show(missing);
        return;
      }
    }

    if (_signUp && !_acceptTerms) {
      _show('Acceptez les conditions générales et la politique de confidentialité.');
      return;
    }

    setState(() => _loading = true);
    try {
      if (_signUp) {
        final res = await client.auth.signUp(
          email: email,
          password: password,
          // Le lien de l'e-mail rouvre l'App (et non « localhost »).
          emailRedirectTo: authCallbackRedirect(),
          data: {
            'terms_version': kTermsVersion,
            'rules_version': kRulesVersion,
            'terms_accepted_at': DateTime.now().toUtc().toIso8601String(),
            ...signUpDetailsMetadata(details),
          },
        );
        // Supabase ne dit pas « email déjà utilisé » (protection) : il renvoie
        // un utilisateur sans identité et n'envoie aucun e-mail.
        if (isRepeatedSignUp(res.user?.identities?.length)) {
          _show(
            'Cet e-mail a déjà un compte. Connectez-vous avec votre mot de passe, '
            'ou touchez « Mot de passe oublié ? ».',
          );
        } else {
          _show(
            'Compte créé. Ouvrez l’e-mail de confirmation sur ce téléphone, puis connectez-vous.',
          );
        }
        if (mounted) setState(() => _signUp = false);
      } else {
        await client.auth.signInWithPassword(
          email: email,
          password: password,
        );
        await _afterSignIn();
      }
    } catch (error) {
      _show(emailAuthError('$error'));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _sendCode() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    final phone = normalizeBurkinaPhone(_phone.text);
    if (phone == null) {
      _show('Numéro invalide. Exemple : 70 12 34 56');
      return;
    }
    if (!_acceptTerms) {
      _show('Acceptez les conditions générales et la politique de confidentialité.');
      return;
    }
    setState(() => _loading = true);
    try {
      await client.auth.signInWithOtp(
        phone: phone,
        data: {
          'terms_version': kTermsVersion,
          'rules_version': kRulesVersion,
          'terms_accepted_at': DateTime.now().toUtc().toIso8601String(),
        },
      );
      if (mounted) setState(() => _codeSentTo = phone);
      _show('Code envoyé par SMS au $phone.');
    } catch (error) {
      _show(phoneAuthError('$error'));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _verifyCode() async {
    final client = ref.read(supabaseProvider);
    final phone = _codeSentTo;
    if (client == null || phone == null) return;
    final code = _code.text.replaceAll(RegExp(r'\D'), '');
    if (code.length != 6) {
      _show('Le code contient 6 chiffres.');
      return;
    }
    setState(() => _loading = true);
    try {
      await client.auth.verifyOTP(phone: phone, token: code, type: OtpType.sms);
      await _afterSignIn();
    } catch (error) {
      _show(phoneAuthError('$error'));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Après la connexion : nom ou adresse manquants → « Complétez votre
  /// profil », puis la page demandée.
  Future<void> _afterSignIn() async {
    if (!mounted) return;
    final returnTo = sanitizeInternalLocation(
      GoRouterState.of(context).uri.queryParameters['from'],
    );
    var complete = true;
    final client = ref.read(supabaseProvider);
    final user = client?.auth.currentUser;
    if (client != null && user != null) {
      try {
        final row = await client
            .from('profiles')
            .select('first_name,last_name')
            .eq('id', user.id)
            .maybeSingle();
        final addresses = await client
            .from('delivery_addresses')
            .select('id')
            .eq('customer_id', user.id)
            .limit(1);
        complete = !needsProfileCompletion(
          firstName: row?['first_name']?.toString(),
          lastName: row?['last_name']?.toString(),
          addressCount: (addresses as List).length,
        );
      } catch (_) {
        // Vérification de confort : jamais bloquante.
      }
    }
    if (!mounted) return;
    if (complete) {
      openAfterSignIn(context, returnTo);
    } else {
      context.go(Uri(
        path: '/profil/completer',
        queryParameters: {'from': returnTo ?? '/'},
      ).toString());
    }
  }

  List<Widget> _phoneForm() => [
        TextField(
          controller: _phone,
          enabled: _codeSentTo == null,
          keyboardType: TextInputType.phone,
          autofillHints: const [AutofillHints.telephoneNumber],
          decoration: const InputDecoration(
            labelText: 'Numéro de téléphone',
            prefixText: '+226 ',
            hintText: '70 12 34 56',
            prefixIcon: Icon(Icons.phone_android),
          ),
        ),
        if (_codeSentTo == null) ...[
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _acceptTerms,
            onChanged: (v) => setState(() => _acceptTerms = v ?? false),
            title: const Text('J’accepte les conditions générales, le règlement et la politique de confidentialité'),
          ),
          Wrap(
            spacing: 8,
            children: [
              TextButton(
                onPressed: () => context.push('/legal/cgu'),
                child: const Text('Lire les conditions'),
              ),
              TextButton(
                onPressed: () => context.push('/legal/reglement'),
                child: const Text('Lire le règlement'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: _loading ? null : _sendCode,
            child: Text(_loading ? 'Envoi…' : 'Recevoir le code par SMS'),
          ),
        ] else ...[
          const SizedBox(height: 12),
          TextField(
            controller: _code,
            keyboardType: TextInputType.number,
            autofillHints: const [AutofillHints.oneTimeCode],
            maxLength: 6,
            decoration: const InputDecoration(
              labelText: 'Code reçu par SMS',
              prefixIcon: Icon(Icons.sms_outlined),
            ),
          ),
          FilledButton(
            onPressed: _loading ? null : _verifyCode,
            child: Text(_loading ? 'Vérification…' : 'Valider'),
          ),
          TextButton(
            onPressed: _loading
                ? null
                : () => setState(() {
                      _codeSentTo = null;
                      _code.clear();
                    }),
            child: const Text('Changer de numéro / renvoyer le code'),
          ),
        ],
      ];

  void _show(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_signUp ? 'Créer un compte' : 'Connexion'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Email'), icon: Icon(Icons.email_outlined)),
              ButtonSegment(value: true, label: Text('Téléphone'), icon: Icon(Icons.phone_android)),
            ],
            selected: {_byPhone},
            onSelectionChanged: (v) => setState(() => _byPhone = v.first),
          ),
          const SizedBox(height: 16),
          if (_byPhone) ..._phoneForm() else ...[
          TextField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            decoration: const InputDecoration(
              labelText: 'Email',
              prefixIcon: Icon(Icons.email_outlined),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _password,
            obscureText: true,
            autofillHints: const [AutofillHints.password],
            decoration: const InputDecoration(
              labelText: 'Mot de passe',
              prefixIcon: Icon(Icons.lock_outline),
            ),
          ),
          if (_signUp) ...[
            const SizedBox(height: 20),
            Text('Vous', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            CustomerDetailsFields(
              firstName: _first,
              lastName: _last,
              phone: _deliveryPhone,
              addressLine: _addressLine,
              onGeoChanged: (g) => setState(() => _geo = g),
            ),
            const SizedBox(height: 8),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _acceptTerms,
              onChanged: (v) => setState(() => _acceptTerms = v ?? false),
              title: const Text('J’accepte les conditions générales, le règlement et la politique de confidentialité'),
            ),
            Wrap(
              spacing: 8,
              children: [
                TextButton(
                  onPressed: () => context.push('/legal/cgu'),
                  child: const Text('Lire les conditions'),
                ),
                TextButton(
                  onPressed: () => context.push('/legal/confidentialite'),
                  child: const Text('Lire la politique'),
                ),
                TextButton(
                  onPressed: () => context.push('/legal/reglement'),
                  child: const Text('Lire le règlement'),
                ),
              ],
            ),
          ],
          const SizedBox(height: 18),
          FilledButton(
            onPressed: _loading ? null : _submit,
            child: Text(
              _loading
                  ? 'Chargement…'
                  : (_signUp ? 'Créer le compte' : 'Se connecter'),
            ),
          ),
          if (!_signUp)
            TextButton(
              onPressed: _loading
                  ? null
                  : () => context.push('/auth/forgot-password'),
              child: const Text('Mot de passe oublié ?'),
            ),
          TextButton(
            onPressed: _loading
                ? null
                : () => setState(() => _signUp = !_signUp),
            child: Text(
              _signUp
                  ? 'J’ai déjà un compte'
                  : 'Créer un nouveau compte',
            ),
          ),
          ],
        ],
      ),
    );
  }
}

/// Inscription avec un e-mail déjà enregistré : Supabase répond « succès »
/// mais sans aucune identité attachée.
bool isRepeatedSignUp(int? identitiesCount) => identitiesCount == 0;

String phoneAuthError(String error) {
  final e = error.toLowerCase();
  if (e.contains('expired') || (e.contains('invalid') && e.contains('token'))) {
    return 'Code incorrect ou expiré. Demandez un nouveau code.';
  }
  if (e.contains('rate') || e.contains('too many') || e.contains('security purposes')) {
    return 'Trop de demandes. Patientez une minute avant de redemander un code.';
  }
  if (e.contains('sms') || e.contains('hook') || e.contains('provider')) {
    return 'Le SMS n’a pas pu partir. Réessayez dans un instant.';
  }
  return 'Connexion impossible. ${friendlyError(error)}';
}


String emailAuthError(String error) {
  final e = error.toLowerCase();
  if (e.contains('invalid login credentials')) {
    return 'E-mail ou mot de passe incorrect.';
  }
  if (e.contains('email not confirmed')) {
    return 'Confirmez d’abord votre e-mail : ouvrez le lien reçu, puis reconnectez-vous.';
  }
  if (e.contains('rate limit') || e.contains('security purposes')) {
    return 'Trop d’essais. Patientez une minute puis réessayez.';
  }
  if (e.contains('password') && (e.contains('weak') || e.contains('at least'))) {
    return 'Mot de passe trop faible : au moins 6 caractères, mélangez lettres et chiffres.';
  }
  if (e.contains('invalid') && e.contains('email')) {
    return 'Adresse e-mail invalide.';
  }
  if (e.contains('signup') && e.contains('disabled')) {
    return 'Les inscriptions sont fermées pour le moment.';
  }
  return 'Échec de l’authentification. ${friendlyError(error)}';
}

/// Après la connexion : ouvre la page demandée en gardant l'écran d'avant,
/// pour que la flèche retour fonctionne.
void openAfterSignIn(BuildContext context, String? returnTo) {
  if (returnTo == null || returnTo == '/' || !context.canPop()) {
    context.go(returnTo ?? '/');
  } else {
    context.pushReplacement(returnTo);
  }
}
