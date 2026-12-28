import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/providers/repository_providers.dart';
import '../data/whatsapp_links.dart';
import 'seller_marketing_pages.dart' show adStatusLabels, clickRate, formatFcfa, marketingError;
import '../../../core/theme/app_colors.dart';
import '../../../core/format/error_text.dart';
import '../../../core/format/input_parse.dart';
import '../../../core/media/safe_media_picker.dart';
import '../../../core/format/status_text.dart';

List<Map<String, dynamic>> _maps(Object? r) =>
    [for (final x in (r is List ? r : const [])) if (x is Map) Map<String, dynamic>.from(x)];

void _snack(BuildContext context, String t) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

/// Pages proposées pour les liens des bannières et des annonces.
const marketingRoutes = <String, String>{
  '': 'Aucun lien',
  '/promotions': 'Bons plans',
  '/top-ventes': 'Top ventes',
  '/group-buy': 'Achats groupés',
  '/restaurants': 'Restaurants',
  '/modules': 'Tous les services',
  '/parrainage': 'Parrainage',
  '/mes-coupons': 'Mes coupons',
  '/seller': 'Espace vendeur',
};

// ---------------------------------------------------------------------------
// Admin → Bannières d'accueil
// ---------------------------------------------------------------------------
class AdminBannersPage extends ConsumerStatefulWidget {
  const AdminBannersPage({super.key});

  @override
  ConsumerState<AdminBannersPage> createState() => _AdminBannersPageState();
}

class _AdminBannersPageState extends ConsumerState<AdminBannersPage> {
  late Future<List<Map<String, dynamic>>> _future = _load();

  Future<List<Map<String, dynamic>>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    return _maps(await client.rpc('admin_banners'));
  }

  Future<void> _edit([Map<String, dynamic>? banner]) async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    final title = TextEditingController(text: banner?['title']?.toString() ?? '');
    final subtitle = TextEditingController(text: banner?['subtitle']?.toString() ?? '');
    String route = banner?['link_route']?.toString() ?? '';
    if (!marketingRoutes.containsKey(route)) route = '';
    String color = banner?['color']?.toString() ?? '#E5322D';
    String? image = banner?['image_url']?.toString();
    int? days = banner == null ? 7 : null;
    bool active = banner?['active'] != false;
    bool uploading = false;
    const colors = ['#E5322D', '#FF7A00', '#2F6FDB', '#1E9E5A', '#7B3FE4', '#222222'];

    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setLocal) => AlertDialog(
          title: Text(banner == null ? 'Nouvelle bannière' : 'Modifier la bannière'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(controller: title, maxLength: 60, decoration: const InputDecoration(labelText: 'Titre')),
                TextField(controller: subtitle, maxLength: 120, decoration: const InputDecoration(labelText: 'Sous-titre')),
                DropdownButtonFormField<String>(
                  initialValue: route,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Ouvre la page'),
                  items: [
                    for (final e in marketingRoutes.entries)
                      DropdownMenuItem(value: e.key, child: Text(e.value)),
                  ],
                  onChanged: (v) => setLocal(() => route = v ?? ''),
                ),
                const SizedBox(height: 10),
                const Text('Couleur de fond'),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final c in colors)
                      GestureDetector(
                        onTap: () => setLocal(() => color = c),
                        child: CircleAvatar(
                          radius: 15,
                          backgroundColor: Color(0xFF000000 | int.parse(c.substring(1), radix: 16)),
                          child: color == c ? const Icon(Icons.check, color: Colors.white, size: 16) : null,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Text(image == null || image!.isEmpty
                          ? 'Sans image (titre sur fond de couleur)'
                          : 'Image ajoutée ✔'),
                    ),
                    if (image != null && image!.isNotEmpty)
                      IconButton(
                        tooltip: 'Retirer l’image',
                        onPressed: () => setLocal(() => image = null),
                        icon: const Icon(Icons.delete_outline),
                      ),
                    IconButton(
                      tooltip: 'Choisir une image (format 16:5 conseillé)',
                      onPressed: uploading
                          ? null
                          : () async {
                              final photo = await pickImageSafely(
                                  source: ImageSource.gallery, maxWidth: 1600, imageQuality: 85);
                              if (photo == null) return;
                              setLocal(() => uploading = true);
                              try {
                                final path = 'banners/${DateTime.now().millisecondsSinceEpoch}.jpg';
                                await client.storage.from('marketing-media').uploadBinary(
                                      path,
                                      await photo.readAsBytes(),
                                      fileOptions: const FileOptions(contentType: 'image/jpeg', upsert: true),
                                    );
                                setLocal(() => image = client.storage.from('marketing-media').getPublicUrl(path));
                              } catch (e) {
                                if (d.mounted) _snack(d, 'Envoi de l’image impossible. ${friendlyError(e)}');
                              } finally {
                                setLocal(() => uploading = false);
                              }
                            },
                      icon: uploading
                          ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.add_photo_alternate_outlined),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(banner == null ? 'Durée' : 'Prolonger (facultatif)'),
                Wrap(
                  spacing: 6,
                  children: [
                    if (banner != null)
                      ChoiceChip(label: const Text('Inchangé'), selected: days == null,
                          onSelected: (_) => setLocal(() => days = null)),
                    for (final n in const [3, 7, 14, 30])
                      ChoiceChip(label: Text('$n j'), selected: days == n,
                          onSelected: (_) => setLocal(() => days = n)),
                  ],
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Affichée'),
                  value: active,
                  onChanged: (v) => setLocal(() => active = v),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
            FilledButton(onPressed: uploading ? null : () => Navigator.pop(d, true), child: const Text('Enregistrer')),
          ],
        ),
      ),
    );
    final t = title.text.trim();
    final s = subtitle.text.trim();
    title.dispose();
    subtitle.dispose();
    if (ok != true || !mounted) return;
    try {
      await client.rpc('admin_save_banner', params: {
        'p_title': t,
        'p_subtitle': s,
        'p_image_url': image,
        'p_link_route': route,
        'p_color': color,
        'p_days': days,
        'p_banner_id': banner?['id'],
        'p_active': active,
      });
      if (!mounted) return;
      _snack(context, 'Bannière enregistrée.');
      setState(() => _future = _load());
    } catch (e) {
      if (mounted) _snack(context, marketingError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Bannières d’accueil')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _edit(),
        icon: const Icon(Icons.add),
        label: const Text('Bannière'),
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) return Center(child: Text(marketingError(snap.error!)));
          final items = snap.data ?? const [];
          if (items.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('Aucune bannière. Ajoutez-en une : elle défile en haut de l’accueil.',
                    textAlign: TextAlign.center),
              ),
            );
          }
          final now = DateTime.now();
          return ListView(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 90),
            children: [
              for (final b in items)
                Card(
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: Color(0xFF000000 |
                          (int.tryParse('${b['color']}'.replaceAll('#', ''), radix: 16) ?? 0xE5322D)),
                      child: Icon(b['image_url'] == null ? Icons.title : Icons.image, color: Colors.white),
                    ),
                    title: Text('${b['title']}'),
                    subtitle: Text(() {
                      final end = DateTime.tryParse('${b['ends_at']}');
                      if (b['active'] != true) return 'Masquée';
                      if (end != null && end.isBefore(now)) return 'Expirée';
                      return end == null ? 'Affichée sans fin' : 'Affichée jusqu’au ${end.toLocal().day}/${end.toLocal().month}';
                    }()),
                    trailing: const Icon(Icons.edit_outlined),
                    onTap: () => _edit(b),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Admin → Annonces à tous les utilisateurs
// ---------------------------------------------------------------------------
class AdminAnnouncementsPage extends ConsumerStatefulWidget {
  const AdminAnnouncementsPage({super.key});

  @override
  ConsumerState<AdminAnnouncementsPage> createState() => _AdminAnnouncementsPageState();
}

class _AdminAnnouncementsPageState extends ConsumerState<AdminAnnouncementsPage> {
  late Future<List<Map<String, dynamic>>> _future = _load();
  final _title = TextEditingController();
  final _body = TextEditingController();
  String _audience = 'ALL';
  String _route = '';
  bool _busy = false;

  static const _audiences = {'ALL': 'Tout le monde', 'CUSTOMERS': 'Clients', 'SELLERS': 'Vendeurs'};

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<List<Map<String, dynamic>>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    return _maps(await client.rpc('admin_announcements'));
  }

  Future<void> _send() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Envoyer l’annonce ?'),
        content: Text('Destinataires : ${_audiences[_audience]}. Chacun recevra une notification.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Envoyer')),
        ],
      ),
    );
    if (confirm != true) return;
    setState(() => _busy = true);
    try {
      final n = await client.rpc('admin_broadcast', params: {
        'p_title': _title.text.trim(),
        'p_body': _body.text.trim(),
        'p_audience': _audience,
        'p_link_route': _route,
      });
      _title.clear();
      _body.clear();
      if (!mounted) return;
      _snack(context, 'Annonce envoyée à ${countText(n, 'personne(s)')}.');
      setState(() => _future = _load());
    } catch (e) {
      if (mounted) _snack(context, marketingError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Annonces')),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Wrap(
            spacing: 6,
            children: [
              for (final e in _audiences.entries)
                ChoiceChip(
                  label: Text(e.value),
                  selected: _audience == e.key,
                  onSelected: (_) => setState(() => _audience = e.key),
                ),
            ],
          ),
          TextField(controller: _title, maxLength: 80, decoration: const InputDecoration(labelText: 'Titre')),
          TextField(
            controller: _body,
            maxLength: 500,
            maxLines: 4,
            decoration: const InputDecoration(labelText: 'Message'),
          ),
          DropdownButtonFormField<String>(
            initialValue: _route,
            decoration: const InputDecoration(labelText: 'En appuyant, ouvrir'),
            items: [
              for (final e in marketingRoutes.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
            ],
            onChanged: (v) => setState(() => _route = v ?? ''),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _busy ? null : _send,
            icon: const Icon(Icons.campaign),
            label: const Text('Envoyer'),
          ),
          const Divider(height: 32),
          const Text('Historique', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          FutureBuilder<List<Map<String, dynamic>>>(
            future: _future,
            builder: (context, snap) {
              final items = snap.data ?? const [];
              if (snap.connectionState == ConnectionState.waiting) {
                return const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()));
              }
              if (items.isEmpty) return const Padding(padding: EdgeInsets.all(16), child: Text('Aucune annonce.'));
              return Column(
                children: [
                  for (final a in items)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('${a['title']}'),
                      subtitle: Text('${_audiences[a['audience']] ?? a['audience']} · ${a['body']}',
                          maxLines: 2, overflow: TextOverflow.ellipsis),
                      trailing: Text('${a['recipients']} 👤'),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Admin → Publicités des vendeurs (validation, tarif)
// ---------------------------------------------------------------------------
class AdminAdsPage extends ConsumerStatefulWidget {
  const AdminAdsPage({super.key});

  @override
  ConsumerState<AdminAdsPage> createState() => _AdminAdsPageState();
}

class _AdminAdsPageState extends ConsumerState<AdminAdsPage> {
  late Future<Map<String, dynamic>> _future = _load();

  Future<Map<String, dynamic>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const {};
    final r = await client.rpc('admin_ad_campaigns');
    return r is Map ? Map<String, dynamic>.from(r) : const {};
  }

  Future<void> _review(Map<String, dynamic> c, bool approve) async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    final note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(approve ? 'Mettre en ligne ?' : 'Refuser la publicité ?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(approve
                ? 'Confirmez que ${formatFcfa(c['total_price'])} ont bien été reçus. '
                    'La publicité démarre maintenant pour ${countText(c['days'], 'jour(s)')}.'
                : 'Le vendeur verra la raison.'),
            TextField(
              controller: note,
              decoration: InputDecoration(labelText: approve ? 'Note (facultatif)' : 'Raison du refus'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(approve ? 'Mettre en ligne' : 'Refuser')),
        ],
      ),
    );
    final text = note.text.trim();
    note.dispose();
    if (ok != true) return;
    try {
      await client.rpc('admin_review_ad', params: {'p_campaign_id': c['id'], 'p_approve': approve, 'p_note': text});
      if (!mounted) return;
      _snack(context, approve ? 'Publicité en ligne.' : 'Publicité refusée.');
      setState(() => _future = _load());
    } catch (e) {
      if (mounted) _snack(context, marketingError(e));
    }
  }

  Future<void> _setPrice(num current) async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    final ctrl = TextEditingController(text: current.round().toString());
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Tarif de la publicité'),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'Prix par jour (FCFA)'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Enregistrer')),
        ],
      ),
    );
    final value = parseFcfa(ctrl.text);
    ctrl.dispose();
    if (ok != true) return;
    if (value == null) {
      if (mounted) _snack(context, 'Prix invalide. Indiquez un montant en FCFA, ex. 500.');
      return;
    }
    try {
      await client.rpc('admin_set_ad_price', params: {'p_daily_price': value});
      if (mounted) setState(() => _future = _load());
    } catch (e) {
      if (mounted) _snack(context, marketingError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>>(
      future: _future,
      builder: (context, snap) {
        final data = snap.data ?? const {};
        final price = num.tryParse('${data['daily_price']}') ?? 500;
        final items = _maps(data['campaigns']);
        return Scaffold(
          appBar: AppBar(
            title: const Text('Publicités vendeurs'),
            actions: [
              TextButton.icon(
                onPressed: () => _setPrice(price),
                icon: const Icon(Icons.sell_outlined),
                label: Text('${formatFcfa(price)}/j'),
              ),
            ],
          ),
          body: snap.connectionState == ConnectionState.waiting
              ? const Center(child: CircularProgressIndicator())
              : snap.hasError
                  ? Center(child: Text(marketingError(snap.error!)))
                  : items.isEmpty
                      ? const Center(child: Text('Aucune demande de publicité.'))
                      : ListView(
                          padding: const EdgeInsets.all(12),
                          children: [
                            for (final c in items)
                              Card(
                                child: Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text('${c['product_name']}',
                                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                                      Text('${c['shop_name']} · ${c['days']} j · ${formatFcfa(c['total_price'])}'),
                                      Text('${adStatusLabels[c['status']] ?? c['status']} · vues ${c['impressions']} · '
                                          'clics ${c['clicks']} · taux ${clickRate(c['impressions'], c['clicks'])}',
                                          style: const TextStyle(color: Colors.black54)),
                                      if (c['status'] == 'PENDING')
                                        Row(
                                          mainAxisAlignment: MainAxisAlignment.end,
                                          children: [
                                            TextButton(onPressed: () => _review(c, false), child: const Text('Refuser')),
                                            const SizedBox(width: 8),
                                            FilledButton(
                                                onPressed: () => _review(c, true), child: const Text('Payé · mettre en ligne')),
                                          ],
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Admin → Communauté (chaîne, groupe, support WhatsApp, réseaux)
// ---------------------------------------------------------------------------
class AdminCommunityPage extends ConsumerStatefulWidget {
  const AdminCommunityPage({super.key});

  @override
  ConsumerState<AdminCommunityPage> createState() => _AdminCommunityPageState();
}

class _AdminCommunityPageState extends ConsumerState<AdminCommunityPage> {
  final _controllers = {for (final k in communityLinkLabels.keys) k: TextEditingController()};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    try {
      final r = await client.rpc('community_links');
      if (r is Map) {
        for (final e in _controllers.entries) {
          e.value.text = r[e.key]?.toString() ?? '';
        }
      }
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _save() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    for (final e in _controllers.entries) {
      final v = e.value.text.trim();
      if (v.isNotEmpty && !isValidSocialUrl(v)) {
        _snack(context, 'Lien invalide : ${communityLinkLabels[e.key]}');
        return;
      }
    }
    try {
      await client.rpc('admin_set_community_links', params: {
        'p_links': {for (final e in _controllers.entries) e.key: e.value.text.trim()},
      });
      if (mounted) _snack(context, 'Liens enregistrés : ils s’affichent dans « Moi ».');
    } catch (e) {
      if (mounted) _snack(context, marketingError(e));
    }
  }

  static const _hints = {
    'whatsapp_channel': 'https://whatsapp.com/channel/…',
    'whatsapp_group': 'https://chat.whatsapp.com/…',
    'whatsapp_support': 'https://wa.me/22670000000',
    'facebook': 'https://facebook.com/…',
    'tiktok': 'https://tiktok.com/@…',
    'instagram': 'https://instagram.com/…',
    'telegram': 'https://t.me/…',
  };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Communauté et réseaux')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(12),
              children: [
                const Text(
                  'Liens officiels de la plateforme (publicité, bons plans, support). '
                  'Laissez vide ce que vous n’avez pas.',
                  style: TextStyle(color: Colors.black54),
                ),
                const SizedBox(height: 8),
                const Card(
                  color: AppColors.yellowSoft,
                  child: Padding(
                    padding: EdgeInsets.all(12),
                    child: Text(
                      'Conseil : préférez la chaîne WhatsApp. Dans une chaîne, personne ne voit '
                      'le numéro des abonnés. Dans un groupe, tous les membres (y compris des '
                      'vendeurs) voient les numéros des autres : réglez-le pour que seuls les '
                      'administrateurs puissent écrire, et n’y mettez pas de vendeurs.',
                    ),
                  ),
                ),
                for (final e in communityLinkLabels.entries)
                  TextField(
                    controller: _controllers[e.key],
                    keyboardType: TextInputType.url,
                    decoration: InputDecoration(labelText: e.value, hintText: _hints[e.key]),
                  ),
                const SizedBox(height: 16),
                FilledButton.icon(onPressed: _save, icon: const Icon(Icons.save_outlined), label: const Text('Enregistrer')),
              ],
            ),
    );
  }
}
