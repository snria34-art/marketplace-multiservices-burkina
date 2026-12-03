import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/repository_providers.dart';
import '../../seller/data/seller_products_repository.dart';
import '../data/whatsapp_links.dart';

String formatFcfa(Object? v) {
  final s = (num.tryParse('$v') ?? 0).round().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(' ');
    b.write(s[i]);
  }
  return '$b FCFA';
}

const _errors = {
  'ad_already_running': 'Ce produit a déjà une publicité en attente ou en cours.',
  'product_not_allowed': 'Seuls vos produits en ligne peuvent être sponsorisés.',
  'too_many_posts': 'Maximum 3 annonces par jour et par boutique.',
  'invalid_phone': 'Numéro WhatsApp invalide (8 à 15 chiffres).',
  'invalid_url': 'Lien invalide : utilisez un lien WhatsApp, Facebook, TikTok, Instagram ou Telegram en https.',
  'invalid_title': 'Titre : 3 à 80 caractères.',
  'invalid_body': 'Message : 3 à 500 caractères.',
  'broadcast_too_frequent': 'Une annonce a déjà été envoyée il y a moins de 10 minutes.',
  'note_required': 'Indiquez la raison du refus.',
  'invalid_image_url': 'Image invalide.',
};

String marketingError(Object e) {
  final t = e.toString();
  for (final x in _errors.entries) {
    if (t.contains(x.key)) return x.value;
  }
  return 'Erreur : $t';
}

const adStatusLabels = {
  'PENDING': 'En attente de validation',
  'ACTIVE': 'En ligne',
  'REJECTED': 'Refusée',
  'ENDED': 'Terminée',
  'CANCELLED': 'Annulée',
};

/// Taux de clic affiché au vendeur (« 3,2 % »).
String clickRate(Object? impressions, Object? clicks) {
  final i = num.tryParse('$impressions') ?? 0;
  final c = num.tryParse('$clicks') ?? 0;
  if (i <= 0) return '—';
  return '${(c * 100 / i).toStringAsFixed(1).replaceAll('.', ',')} %';
}

// ---------------------------------------------------------------------------
// Vendeur → Publicité : sponsoriser un produit sur l'accueil
// ---------------------------------------------------------------------------
class SellerAdsPage extends ConsumerStatefulWidget {
  const SellerAdsPage({super.key});

  @override
  ConsumerState<SellerAdsPage> createState() => _SellerAdsPageState();
}

class _SellerAdsPageState extends ConsumerState<SellerAdsPage> {
  late Future<Map<String, dynamic>> _future = _load();

  Future<Map<String, dynamic>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const {};
    final r = await client.rpc('seller_ad_campaigns');
    return r is Map ? Map<String, dynamic>.from(r) : const {};
  }

  Future<void> _newAd(num dailyPrice) async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    final messenger = ScaffoldMessenger.of(context);
    final products = (await SellerProductsRepository(client).products())
        .where((p) => p['status'] == 'ACTIVE')
        .toList();
    if (!mounted) return;
    if (products.isEmpty) {
      messenger.showSnackBar(const SnackBar(content: Text('Aucun produit en ligne à sponsoriser.')));
      return;
    }
    String productId = '${products.first['id']}';
    int days = 7;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setLocal) => AlertDialog(
          title: const Text('Sponsoriser un produit'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: productId,
                decoration: const InputDecoration(labelText: 'Produit'),
                items: [
                  for (final p in products)
                    DropdownMenuItem(
                      value: '${p['id']}',
                      child: Text('${p['name']}', overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (v) => setLocal(() => productId = v ?? productId),
              ),
              const SizedBox(height: 12),
              const Text('Durée'),
              Wrap(
                spacing: 6,
                children: [
                  for (final n in const [1, 3, 7, 14, 30])
                    ChoiceChip(
                      label: Text('$n j'),
                      selected: days == n,
                      onSelected: (_) => setLocal(() => days = n),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Text('Prix : ${formatFcfa(dailyPrice)} / jour',
                  style: const TextStyle(color: Colors.black54)),
              Text('Total : ${formatFcfa(dailyPrice * days)}',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              const Text(
                'Votre produit apparaîtra dans « Sponsorisé » sur l’accueil après '
                'paiement et validation par l’administration.',
                style: TextStyle(fontSize: 12, color: Colors.black54),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
            FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Envoyer la demande')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      await client.rpc('seller_request_ad', params: {'p_product_id': productId, 'p_days': days});
      messenger.showSnackBar(const SnackBar(
          content: Text('Demande envoyée. L’administration vous contactera pour le paiement.')));
      if (mounted) setState(() => _future = _load());
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(marketingError(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>>(
      future: _future,
      builder: (context, snap) {
        final data = snap.data ?? const {};
        final price = num.tryParse('${data['daily_price']}') ?? 500;
        final campaigns = [
          for (final c in (data['campaigns'] as List? ?? const []))
            if (c is Map) Map<String, dynamic>.from(c)
        ];
        return Scaffold(
          appBar: AppBar(title: const Text('Publicité')),
          floatingActionButton: snap.hasData
              ? FloatingActionButton.extended(
                  onPressed: () => _newAd(price),
                  icon: const Icon(Icons.campaign),
                  label: const Text('Sponsoriser'),
                )
              : null,
          body: snap.connectionState == ConnectionState.waiting
              ? const Center(child: CircularProgressIndicator())
              : snap.hasError
                  ? Center(child: Text(marketingError(snap.error!)))
                  : RefreshIndicator(
                      onRefresh: () async => setState(() => _future = _load()),
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(12, 12, 12, 90),
                        children: [
                          Card(
                            color: const Color(0xFFFFF3E0),
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Text(
                                'Mettez vos produits en avant sur l’accueil de tous les clients.\n'
                                'Tarif : ${formatFcfa(price)} par jour. Vous voyez combien de '
                                'personnes ont vu et ouvert votre produit.',
                              ),
                            ),
                          ),
                          if (campaigns.isEmpty)
                            const Padding(
                              padding: EdgeInsets.all(24),
                              child: Text('Aucune publicité pour l’instant.', textAlign: TextAlign.center),
                            ),
                          for (final c in campaigns)
                            Card(
                              child: ListTile(
                                title: Text('${c['product_name']}'),
                                subtitle: Text(
                                  '${adStatusLabels[c['status']] ?? c['status']} · ${c['days']} j · '
                                  '${formatFcfa(c['total_price'])}\n'
                                  'Vues : ${c['impressions']} · Clics : ${c['clicks']} · '
                                  'Taux : ${clickRate(c['impressions'], c['clicks'])}'
                                  '${(c['admin_note'] ?? '').toString().isEmpty ? '' : '\nNote : ${c['admin_note']}'}',
                                ),
                                isThreeLine: true,
                              ),
                            ),
                        ],
                      ),
                    ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Vendeur → Annonces aux abonnés + WhatsApp de la boutique
// ---------------------------------------------------------------------------
class SellerCommunicationPage extends ConsumerStatefulWidget {
  const SellerCommunicationPage({super.key});

  @override
  ConsumerState<SellerCommunicationPage> createState() => _SellerCommunicationPageState();
}

class _SellerCommunicationPageState extends ConsumerState<SellerCommunicationPage> {
  List<Map<String, dynamic>> _shops = const [];
  List<Map<String, dynamic>> _products = const [];
  String? _shopId;
  Map<String, dynamic> _posts = const {};
  final _title = TextEditingController();
  final _body = TextEditingController();
  final _phone = TextEditingController();
  final _channel = TextEditingController();
  String? _productId;
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    _phone.dispose();
    _channel.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    try {
      final repo = SellerProductsRepository(client);
      final shops = await repo.shops();
      final products = await repo.products();
      if (!mounted) return;
      setState(() {
        _shops = shops;
        _products = products;
        _shopId = shops.isEmpty ? null : '${shops.first['id']}';
      });
      await _loadShop();
    } catch (e) {
      if (mounted) _snack(marketingError(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadShop() async {
    final client = ref.read(supabaseProvider);
    final shopId = _shopId;
    if (client == null || shopId == null) return;
    final posts = await client.rpc('seller_shop_posts', params: {'p_shop_id': shopId});
    final wa = await client.from('shops').select('whatsapp_phone,whatsapp_channel_url').eq('id', shopId).maybeSingle();
    if (!mounted) return;
    setState(() {
      _posts = posts is Map ? Map<String, dynamic>.from(posts) : const {};
      _phone.text = wa?['whatsapp_phone']?.toString() ?? '';
      _channel.text = wa?['whatsapp_channel_url']?.toString() ?? '';
      _productId = null;
    });
  }

  void _snack(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> _send() async {
    final client = ref.read(supabaseProvider);
    if (client == null || _shopId == null) return;
    setState(() => _busy = true);
    try {
      final n = await client.rpc('seller_post_to_followers', params: {
        'p_shop_id': _shopId,
        'p_title': _title.text.trim(),
        'p_body': _body.text.trim(),
        'p_product_id': _productId,
      });
      _title.clear();
      _body.clear();
      _snack('Annonce envoyée à $n abonné(s).');
      await _loadShop();
    } catch (e) {
      _snack(marketingError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveWhatsApp() async {
    final client = ref.read(supabaseProvider);
    if (client == null || _shopId == null) return;
    final url = _channel.text.trim();
    if (url.isNotEmpty && !isValidSocialUrl(url)) {
      _snack(_errors['invalid_url']!);
      return;
    }
    try {
      await client.rpc('seller_set_shop_whatsapp', params: {
        'p_shop_id': _shopId,
        'p_phone': _phone.text.trim(),
        'p_channel_url': url,
      });
      _snack('WhatsApp de la boutique enregistré.');
    } catch (e) {
      _snack(marketingError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final shopProducts = _products.where((p) => '${p['shop_id']}' == _shopId).toList();
    final posts = [for (final p in (_posts['posts'] as List? ?? const [])) if (p is Map) p];
    return Scaffold(
      appBar: AppBar(title: const Text('Annonces et WhatsApp')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _shops.isEmpty
              ? const Center(child: Text('Créez d’abord une boutique.'))
              : ListView(
                  padding: const EdgeInsets.all(12),
                  children: [
                    if (_shops.length > 1)
                      DropdownButtonFormField<String>(
                        initialValue: _shopId,
                        decoration: const InputDecoration(labelText: 'Boutique'),
                        items: [
                          for (final s in _shops)
                            DropdownMenuItem(value: '${s['id']}', child: Text('${s['name']}')),
                        ],
                        onChanged: (v) {
                          setState(() => _shopId = v);
                          _loadShop();
                        },
                      ),
                    const SizedBox(height: 8),
                    Text('Annonce à vos abonnés (${_posts['followers'] ?? 0})',
                        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                    const Text('Ils reçoivent une notification. 3 annonces par jour au maximum.',
                        style: TextStyle(color: Colors.black54)),
                    TextField(
                      controller: _title,
                      maxLength: 80,
                      decoration: const InputDecoration(labelText: 'Titre', hintText: 'Ex. : Arrivage du jour'),
                    ),
                    TextField(
                      controller: _body,
                      maxLength: 500,
                      maxLines: 3,
                      decoration: const InputDecoration(labelText: 'Message'),
                    ),
                    DropdownButtonFormField<String?>(
                      key: ValueKey('${_shopId}_${posts.length}'),
                      isExpanded: true,
                      initialValue: _productId,
                      decoration: const InputDecoration(labelText: 'Produit à montrer (facultatif)'),
                      items: [
                        const DropdownMenuItem<String?>(value: null, child: Text('Aucun')),
                        for (final p in shopProducts)
                          DropdownMenuItem<String?>(
                            value: '${p['id']}',
                            child: Text('${p['name']}', overflow: TextOverflow.ellipsis),
                          ),
                      ],
                      onChanged: (v) => setState(() => _productId = v),
                    ),
                    const SizedBox(height: 10),
                    FilledButton.icon(
                      onPressed: _busy ? null : _send,
                      icon: const Icon(Icons.send),
                      label: const Text('Envoyer l’annonce'),
                    ),
                    const Divider(height: 32),
                    const Text('WhatsApp de la boutique',
                        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                    const Text('Les clients pourront vous écrire ou suivre votre chaîne depuis vos produits.',
                        style: TextStyle(color: Colors.black54)),
                    TextField(
                      controller: _phone,
                      keyboardType: TextInputType.phone,
                      decoration: const InputDecoration(labelText: 'Numéro WhatsApp', hintText: '+226 70 00 00 00'),
                    ),
                    TextField(
                      controller: _channel,
                      keyboardType: TextInputType.url,
                      decoration: const InputDecoration(
                        labelText: 'Lien de votre chaîne ou groupe WhatsApp (facultatif)',
                        hintText: 'https://whatsapp.com/channel/…',
                      ),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: _saveWhatsApp,
                      icon: const Icon(Icons.save_outlined),
                      label: const Text('Enregistrer'),
                    ),
                    if (posts.isNotEmpty) ...[
                      const Divider(height: 32),
                      const Text('Annonces envoyées', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                      for (final p in posts)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text('${p['title']}'),
                          subtitle: Text('${p['body']}', maxLines: 2, overflow: TextOverflow.ellipsis),
                          trailing: Text('${p['recipients']} 👤'),
                        ),
                    ],
                  ],
                ),
    );
  }
}
