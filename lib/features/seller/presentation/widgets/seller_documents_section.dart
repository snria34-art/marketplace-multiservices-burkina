import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/providers/repository_providers.dart';
import '../../domain/seller_documents.dart';

/// Dossier du vendeur : sanctions (lecture seule) et documents de boutique à envoyer.
class SellerDossierSection extends ConsumerStatefulWidget {
  const SellerDossierSection({super.key, required this.sellerId});

  final String sellerId;

  @override
  ConsumerState<SellerDossierSection> createState() =>
      _SellerDossierSectionState();
}

class _SellerDossierSectionState extends ConsumerState<SellerDossierSection> {
  late Future<List<Map<String, dynamic>>> _documents;
  late Future<List<Map<String, dynamic>>> _sanctions;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _documents = _loadDocuments();
    _sanctions = _loadSanctions();
  }

  Future<List<Map<String, dynamic>>> _loadDocuments() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    final rows = await client
        .from('seller_documents')
        .select('id,document_type,verification_status,created_at')
        .eq('seller_id', widget.sellerId)
        .order('created_at', ascending: false);
    return (rows as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<List<Map<String, dynamic>>> _loadSanctions() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    final raw = await client.rpc('my_seller_sanctions');
    if (raw is! List) return const [];
    return raw.map((row) => Map<String, dynamic>.from(row as Map)).toList();
  }

  Future<void> _sendDocument() async {
    final client = ref.read(supabaseProvider);
    final messenger = ScaffoldMessenger.of(context);
    if (client == null || _sending) return;

    final type = await showDialog<String>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: const Text('Quel document envoyez-vous ?'),
        children: [
          for (final entry in sellerDocumentTypes.entries)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialogContext, entry.key),
              child: Text(entry.value),
            ),
        ],
      ),
    );
    if (type == null || !mounted) return;

    final source = await showDialog<ImageSource>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: const Text('Ajouter une photo'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialogContext, ImageSource.camera),
            child: const Text('Prendre une photo'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialogContext, ImageSource.gallery),
            child: const Text('Choisir dans la galerie'),
          ),
        ],
      ),
    );
    if (source == null || !mounted) return;

    final photo = await ImagePicker().pickImage(
      source: source,
      maxWidth: 1800,
      imageQuality: 85,
    );
    if (photo == null || !mounted) return;

    setState(() => _sending = true);
    try {
      final bytes = await photo.readAsBytes();
      final extension = imageExtension(photo.path);
      final path = sellerDocumentPath(
        sellerId: widget.sellerId,
        documentType: type,
        stamp: DateTime.now().millisecondsSinceEpoch,
        extension: extension,
      );
      await client.storage.from('documents').uploadBinary(
            path,
            bytes,
            fileOptions: FileOptions(
              contentType: imageMimeType(extension),
              upsert: false,
            ),
          );
      await client.rpc('submit_seller_document', params: {
        'p_document_type': type,
        'p_storage_path': path,
      });
      if (!mounted) return;
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Document envoyé. L’administration le vérifie.'),
        ),
      );
      setState(() => _documents = _loadDocuments());
    } catch (error) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text('Envoi impossible : $error')),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 32),
        const Text(
          'Sanctions',
          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
        ),
        const SizedBox(height: 6),
        FutureBuilder<List<Map<String, dynamic>>>(
          future: _sanctions,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const LinearProgressIndicator();
            }
            if (snapshot.hasError) {
              return const ListTile(
                title: Text('Sanctions indisponibles pour le moment.'),
              );
            }
            final rows = snapshot.data ?? const <Map<String, dynamic>>[];
            if (rows.isEmpty) {
              return const ListTile(
                leading: Icon(Icons.check_circle_outline),
                title: Text('Aucune sanction sur votre compte.'),
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final row in rows)
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.warning_amber_outlined),
                      title: Text(sellerSanctionLevelLabel(row['level'])),
                      subtitle: Text(
                        '${row['reason'] ?? ''}'
                        '${row['ends_at'] == null ? '' : '\nJusqu’au ${sellerDateLabel(row['ends_at'])}'}',
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
        const Divider(height: 32),
        const Text(
          'Documents de la boutique',
          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
        ),
        const SizedBox(height: 6),
        const Text(
          'Envoyez une photo lisible de chaque document. Sans document de boutique, votre boutique ne peut pas être validée.',
        ),
        const SizedBox(height: 8),
        FutureBuilder<List<Map<String, dynamic>>>(
          future: _documents,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const LinearProgressIndicator();
            }
            if (snapshot.hasError) {
              return const ListTile(
                title: Text('Documents indisponibles pour le moment.'),
              );
            }
            final rows = snapshot.data ?? const <Map<String, dynamic>>[];
            if (rows.isEmpty) {
              return const Card(
                child: ListTile(
                  leading: Icon(Icons.warning_amber_outlined),
                  title: Text('Aucun document envoyé'),
                ),
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final row in rows)
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.description_outlined),
                      title: Text(
                        sellerDocumentTypeLabel(row['document_type']),
                      ),
                      subtitle: Text(
                        '${sellerDocumentStatusLabel(row['verification_status'])}'
                        ' · ${sellerDateLabel(row['created_at'])}',
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _sending ? null : _sendDocument,
          icon: const Icon(Icons.upload_file_outlined),
          label: Text(_sending ? 'Envoi en cours…' : 'Ajouter un document'),
        ),
      ],
    );
  }
}
