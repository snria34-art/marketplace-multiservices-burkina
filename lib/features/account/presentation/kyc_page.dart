import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/security/security_messages.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/format/error_text.dart';
import '../../../core/media/safe_media_picker.dart';

/// Les trois photos demandées, toujours prises avec l'appareil photo du
/// téléphone (pas d'import depuis la galerie) : recto, verso, visage.
enum KycShot {
  front('Recto de la pièce', 'Face avec votre photo', Icons.badge_outlined),
  back('Verso de la pièce', 'Dos de la pièce', Icons.flip_outlined),
  selfie('Votre visage', 'Photo prise maintenant, sans filtre', Icons.face_retouching_off);

  const KycShot(this.label, this.hint, this.icon);
  final String label;
  final String hint;
  final IconData icon;
}

const kycIdTypes = {
  'CNIB': 'CNIB (carte nationale)',
  'PASSEPORT': 'Passeport',
  'CARTE_CONSULAIRE': 'Carte consulaire',
  'PERMIS': 'Permis de conduire',
};

String kycStatusLabel(String? status) => switch (status) {
      'PENDING' => 'En cours de vérification',
      'APPROVED' => 'Identité vérifiée ✓',
      'REJECTED' => 'Refusée : à refaire',
      _ => 'Non envoyée',
    };

String kycError(String error) {
  if (error.contains('kyc_photo_missing')) return 'Prenez les 3 photos avant d’envoyer.';
  if (error.contains('kyc_name_required')) return 'Indiquez votre nom complet (comme sur la pièce).';
  if (error.contains('kyc_number_required')) return 'Indiquez le numéro de la pièce.';
  if (error.contains('kyc_already_approved')) return 'Votre identité est déjà vérifiée.';
  final security = securityErrorMessage(error);
  if (security != null) return security;
  return 'Envoi impossible. ${friendlyError(error)}';
}

/// Vérification d'identité d'un fournisseur ou d'un livreur.
class KycPage extends ConsumerStatefulWidget {
  const KycPage({super.key});

  @override
  ConsumerState<KycPage> createState() => _KycPageState();
}

class _KycPageState extends ConsumerState<KycPage> {
  final _name = TextEditingController();
  final _number = TextEditingController();
  final _city = TextEditingController();
  String _idType = 'CNIB';
  final Map<KycShot, Uint8List> _photos = {};
  Map<String, dynamic>? _current;
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
    _restoreLostPhoto();
  }

  /// Le téléphone a fermé l'App pendant la photo (mémoire pleine) : on
  /// remet la photo prise à la place que la personne choisit.
  Future<void> _restoreLostPhoto() async {
    final files = await retrieveLostImages();
    if (!mounted || files.isEmpty) return;
    final Uint8List bytes;
    try {
      bytes = await files.last.readAsBytes();
    } catch (_) {
      return;
    }
    if (!mounted) return;
    final missing = KycShot.values.where((s) => !_photos.containsKey(s)).toList();
    final shot = await showDialog<KycShot>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Photo retrouvée'),
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(
              'Le téléphone a fermé l’App pendant la photo. '
              'Elle a été gardée : de quelle photo s’agit-il ?',
            ),
          ),
          for (final s in missing.isEmpty ? KycShot.values : missing)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, s),
              child: Text(s.label),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Ne pas la garder'),
          ),
        ],
      ),
    );
    if (shot == null || !mounted) return;
    setState(() => _photos[shot] = bytes);
  }

  @override
  void dispose() {
    _name.dispose();
    _number.dispose();
    _city.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    try {
      final r = await client.rpc('my_kyc');
      if (!mounted) return;
      setState(() {
        _current = r is Map ? Map<String, dynamic>.from(r) : null;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _take(KycShot shot) async {
    final photo = await pickImageSafely(
      source: ImageSource.camera,
      preferredCameraDevice: shot == KycShot.selfie ? CameraDevice.front : CameraDevice.rear,
      maxWidth: 1600,
      imageQuality: 85,
    );
    if (photo == null) return;
    final bytes = await photo.readAsBytes();
    if (mounted) setState(() => _photos[shot] = bytes);
  }

  Future<void> _submit() async {
    final client = ref.read(supabaseProvider);
    final user = client?.auth.currentUser;
    final messenger = ScaffoldMessenger.of(context);
    if (client == null || user == null) return;
    if (_photos.length < KycShot.values.length) {
      messenger.showSnackBar(const SnackBar(content: Text('Prenez les 3 photos avant d’envoyer.')));
      return;
    }
    setState(() => _busy = true);
    try {
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final bucket = client.storage.from('kyc');
      final paths = <KycShot, String>{};
      for (final shot in KycShot.values) {
        final path = '${user.id}/${shot.name}-$stamp.jpg';
        await bucket.uploadBinary(path, _photos[shot]!,
            fileOptions: const FileOptions(contentType: 'image/jpeg', upsert: true));
        paths[shot] = path;
      }
      await client.rpc('submit_kyc', params: {
        'p_full_name': _name.text.trim(),
        'p_id_type': _idType,
        'p_id_number': _number.text.trim(),
        'p_city': _city.text.trim(),
        'p_id_front_path': paths[KycShot.front],
        'p_id_back_path': paths[KycShot.back],
        'p_selfie_path': paths[KycShot.selfie],
      });
      messenger.showSnackBar(const SnackBar(
          content: Text('Pièce envoyée. L’administration la vérifie, vous serez prévenu.')));
      _photos.clear();
      await _load();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(kycError('$e'))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = _current?['status']?.toString();
    final canSend = status != 'APPROVED' && status != 'PENDING';
    return Scaffold(
      appBar: AppBar(title: const Text('Vérifier mon identité')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(14),
              children: [
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.verified_user_outlined, color: AppColors.red),
                    title: Text(kycStatusLabel(status)),
                    subtitle: Text(_current?['reason'] != null
                        ? 'Motif : ${_current!['reason']}'
                        : 'Vos photos sont privées : seule l’administration les voit.'),
                  ),
                ),
                if (canSend) ...[
                  const SizedBox(height: 8),
                  TextField(
                    controller: _name,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(labelText: 'Nom et prénoms (comme sur la pièce)'),
                  ),
                  DropdownButtonFormField<String>(
                    initialValue: _idType,
                    decoration: const InputDecoration(labelText: 'Type de pièce'),
                    items: [
                      for (final e in kycIdTypes.entries)
                        DropdownMenuItem(value: e.key, child: Text(e.value)),
                    ],
                    onChanged: (v) => setState(() => _idType = v ?? 'CNIB'),
                  ),
                  TextField(
                    controller: _number,
                    textCapitalization: TextCapitalization.characters,
                    decoration: const InputDecoration(labelText: 'Numéro de la pièce'),
                  ),
                  TextField(
                    controller: _city,
                    decoration: const InputDecoration(labelText: 'Ville / quartier'),
                  ),
                  const SizedBox(height: 14),
                  const Text('Photos à prendre maintenant avec votre téléphone',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  const Text(
                    'Posez la pièce à plat, bien éclairée, les 4 coins visibles. Pour le visage : '
                    'de face, sans lunettes ni filtre.',
                    style: TextStyle(color: Colors.black54, fontSize: 13),
                  ),
                  const SizedBox(height: 10),
                  for (final shot in KycShot.values)
                    _ShotTile(
                      shot: shot,
                      bytes: _photos[shot],
                      onTake: _busy ? null : () => _take(shot),
                    ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _busy ? null : _submit,
                    icon: const Icon(Icons.send),
                    label: Text(_busy ? 'Envoi…' : 'Envoyer pour vérification'),
                  ),
                ],
              ],
            ),
    );
  }
}

class _ShotTile extends StatelessWidget {
  const _ShotTile({required this.shot, required this.bytes, required this.onTake});

  final KycShot shot;
  final Uint8List? bytes;
  final VoidCallback? onTake;

  @override
  Widget build(BuildContext context) {
    final taken = bytes != null;
    return Card(
      child: InkWell(
        onTap: onTake,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 96,
                  height: 64,
                  child: taken
                      ? Image.memory(bytes!, fit: BoxFit.cover)
                      : ColoredBox(
                          color: const Color(0xFFF2F2F2),
                          child: Icon(shot.icon, size: 32, color: Colors.black38),
                        ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(shot.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text(shot.hint, style: const TextStyle(fontSize: 12, color: Colors.black54)),
                  ],
                ),
              ),
              Icon(taken ? Icons.check_circle : Icons.photo_camera,
                  color: taken ? AppColors.green : AppColors.red),
            ],
          ),
        ),
      ),
    );
  }
}
