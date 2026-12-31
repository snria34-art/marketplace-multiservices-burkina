import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/format/input_parse.dart';
import '../../../core/providers/repository_providers.dart';
import '../../../core/media/safe_media_picker.dart';

/// Téléphone burkinabè : 8 chiffres, avec ou sans +226. Vide = accepté.
String? validateProfilePhone(String value) {
  final digits = value.replaceAll(RegExp(r'[\s.\-]'), '');
  if (digits.isEmpty) return null;
  final local = digits.startsWith('+226')
      ? digits.substring(4)
      : digits.startsWith('00226')
          ? digits.substring(5)
          : digits;
  if (!RegExp(r'^\d{8}$').hasMatch(local)) {
    return 'Numéro invalide : 8 chiffres attendus (ex. 70 12 34 56).';
  }
  return null;
}

/// Contrôle du nouveau mot de passe ; null = valide.
String? validateNewPassword(String password, String confirm) {
  if (password.length < 8) return 'Au moins 8 caractères.';
  if (!RegExp(r'[A-Za-z]').hasMatch(password) || !RegExp(r'\d').hasMatch(password)) {
    return 'Mélangez des lettres et des chiffres.';
  }
  if (password != confirm) return 'Les deux mots de passe sont différents.';
  return null;
}

/// Mon profil : nom, téléphone, photo et mot de passe.
class ProfilePage extends ConsumerStatefulWidget {
  const ProfilePage({super.key});

  @override
  ConsumerState<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends ConsumerState<ProfilePage> {
  final _first = TextEditingController();
  final _last = TextEditingController();
  final _display = TextEditingController();
  final _phone = TextEditingController();
  final _pass = TextEditingController();
  final _pass2 = TextEditingController();
  String? _avatar;
  bool _groupVisible = true;
  bool _loading = true;
  bool _busy = false;
  // Profil non chargé : on n'affiche pas un formulaire vide qui effacerait
  // les données enregistrées.
  bool _loadFailed = false;
  String? _phoneError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [_first, _last, _display, _phone, _pass, _pass2]) {
      c.dispose();
    }
    super.dispose();
  }

  void _say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _load() async {
    final client = ref.read(supabaseProvider);
    final user = client?.auth.currentUser;
    if (client == null || user == null) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    if (mounted && !_loading) {
      setState(() {
        _loading = true;
        _loadFailed = false;
      });
    }
    try {
      final row = await client
          .from('profiles')
          .select('first_name,last_name,display_name,phone,avatar_url,group_buy_visible')
          .eq('id', user.id)
          .maybeSingle();
      _first.text = row?['first_name']?.toString() ?? '';
      _last.text = row?['last_name']?.toString() ?? '';
      _display.text = editableDisplayName(
          row?['display_name']?.toString(), user.email);
      _phone.text = row?['phone']?.toString() ?? '';
      _avatar = row?['avatar_url']?.toString();
      _groupVisible = row?['group_buy_visible'] != false;
    } catch (_) {
      _loadFailed = true;
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _save() async {
    final client = ref.read(supabaseProvider);
    final user = client?.auth.currentUser;
    if (client == null || user == null || _loadFailed) return;
    final phoneText = _phone.text.trim();
    final phone = phoneText.isEmpty ? null : normalizeBurkinaPhone(phoneText);
    if (phoneText.isNotEmpty && phone == null) {
      setState(() => _phoneError = phoneHelpText);
      return;
    }
    setState(() {
      _phoneError = null;
      _busy = true;
    });
    try {
      String? clean(TextEditingController c) =>
          c.text.trim().isEmpty ? null : c.text.trim();
      final saved = await client.from('profiles').update({
        'first_name': clean(_first),
        'last_name': clean(_last),
        'display_name': clean(_display),
        'phone': phone,
      }).eq('id', user.id).select('id');
      // Aucune ligne modifiée = refusé (compte suspendu, session expirée).
      _say(saved.isEmpty
          ? 'Profil non enregistré. Reconnectez-vous puis réessayez.'
          : 'Profil enregistré.');
    } catch (_) {
      _say('Enregistrement impossible. Réessayez.');
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _pickAvatar() async {
    final client = ref.read(supabaseProvider);
    final user = client?.auth.currentUser;
    if (client == null || user == null) return;
    final file = await pickImageSafely(
      source: ImageSource.gallery,
      maxWidth: 800,
      imageQuality: 80,
    );
    if (file == null) return;
    setState(() => _busy = true);
    try {
      final lower = file.name.toLowerCase();
      final ext = lower.endsWith('.png') ? 'png' : 'jpg';
      final path = '${user.id}/avatar-${DateTime.now().millisecondsSinceEpoch}.$ext';
      await client.storage.from('avatars').uploadBinary(
            path,
            await file.readAsBytes(),
            fileOptions: FileOptions(
                contentType: ext == 'png' ? 'image/png' : 'image/jpeg'),
          );
      final url = client.storage.from('avatars').getPublicUrl(path);
      final saved = await client.from('profiles').update({'avatar_url': url}).eq('id', user.id).select('id');
      if (saved.isEmpty) throw StateError('profile_not_saved');
      _avatar = url;
      _say('Photo mise à jour.');
    } catch (_) {
      _say('Photo non enregistrée. Réessayez avec une image JPG ou PNG.');
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _setGroupVisible(bool value) async {
    final client = ref.read(supabaseProvider);
    final user = client?.auth.currentUser;
    if (client == null || user == null) return;
    setState(() {
      _busy = true;
      _groupVisible = value;
    });
    try {
      final saved = await client
          .from('profiles')
          .update({'group_buy_visible': value})
          .eq('id', user.id)
          .select('id');
      if (saved.isEmpty) throw StateError('profile_not_saved');
      _say(value ? 'Votre prénom sera visible.' : 'Votre prénom sera masqué.');
    } catch (_) {
      if (mounted) setState(() => _groupVisible = !value);
      _say('Réglage non enregistré. Réessayez.');
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _changePassword() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    final error = validateNewPassword(_pass.text, _pass2.text);
    if (error != null) {
      _say(error);
      return;
    }
    setState(() => _busy = true);
    try {
      await client.auth.updateUser(UserAttributes(password: _pass.text));
      _pass.clear();
      _pass2.clear();
      _say('Mot de passe modifié.');
    } catch (_) {
      _say('Changement impossible. Reconnectez-vous puis réessayez.');
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final email = ref.read(supabaseProvider)?.auth.currentUser?.email ?? '';
    return Scaffold(
      appBar: AppBar(title: const Text('Mon profil')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _loadFailed
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'Chargement du profil impossible. Vérifiez la connexion.',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: _load,
                          child: const Text('Réessayer'),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Center(
                  child: GestureDetector(
                    onTap: _busy ? null : _pickAvatar,
                    child: CircleAvatar(
                      radius: 44,
                      backgroundImage:
                          _avatar != null ? NetworkImage(_avatar!) : null,
                      child: _avatar == null
                          ? const Icon(Icons.add_a_photo_outlined, size: 32)
                          : null,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                const Center(child: Text('Touchez pour changer la photo')),
                if (email.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Center(child: Text(email)),
                  ),
                Center(
                  child: TextButton.icon(
                    onPressed: () => context.push('/profil/connexion'),
                    icon: const Icon(Icons.alternate_email),
                    label: const Text('Changer l’e-mail ou le téléphone de connexion'),
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                    controller: _first,
                    decoration: const InputDecoration(labelText: 'Prénom')),
                const SizedBox(height: 8),
                TextField(
                    controller: _last,
                    decoration: const InputDecoration(labelText: 'Nom')),
                const SizedBox(height: 8),
                TextField(
                    controller: _display,
                    decoration:
                        const InputDecoration(labelText: 'Nom affiché (facultatif)')),
                const SizedBox(height: 8),
                TextField(
                  controller: _phone,
                  keyboardType: TextInputType.phone,
                  onChanged: (_) {
                    if (_phoneError != null) setState(() => _phoneError = null);
                  },
                  decoration: InputDecoration(
                    labelText: 'Téléphone de contact',
                    helperText: 'Jamais montré aux vendeurs. Ne change pas le numéro de connexion.',
                    errorText: _phoneError,
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: _busy || _loadFailed ? null : _save,
                  child: const Text('Enregistrer'),
                ),
                const Divider(height: 32),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Montrer mon prénom dans les achats groupés'),
                  subtitle: const Text('Sinon, les autres acheteurs voient « Acheteur ».'),
                  value: _groupVisible,
                  onChanged: _busy ? null : _setGroupVisible,
                ),
                if (email.isEmpty) ...[
                  const Divider(height: 32),
                  const Text(
                    'Vous vous connectez avec un code reçu par SMS : pas besoin de mot de passe.',
                  ),
                ] else ...[
                const Divider(height: 32),
                const Text('Changer le mot de passe',
                    style: TextStyle(fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                TextField(
                  controller: _pass,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'Nouveau mot de passe'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _pass2,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'Répéter le mot de passe'),
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: _busy ? null : _changePassword,
                  child: const Text('Changer le mot de passe'),
                ),
                ],
              ],
            ),
    );
  }
}

/// « Nom affiché » à proposer : vide quand c'est l'e-mail mis d'office à la
/// création du compte (l'e-mail n'est pas un nom).
String editableDisplayName(String? displayName, String? email) {
  final value = (displayName ?? '').trim();
  if (value.isEmpty) return '';
  if (email != null && value.toLowerCase() == email.trim().toLowerCase()) {
    return '';
  }
  return value;
}
