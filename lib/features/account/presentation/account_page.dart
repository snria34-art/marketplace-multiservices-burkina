import 'package:material_ui/material_ui.dart';
import '../../marketing/presentation/marketing_widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/security/personal_code.dart';
import '../../seller/presentation/seller_staff_page.dart' show staffRoleLabels;
import '../../../core/widgets/main_bottom_bar.dart';
import '../../../core/status/feature_flags.dart';
import '../../catalog/presentation/widgets/product_grid.dart';
import '../../checkout/presentation/orders_page.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/format/error_text.dart';

/// Couleurs de l'écran « Moi » : rouge, jaune et vert (mêmes valeurs que la
/// palette de l'App en préparation, pour passer sur `AppColors` sans rien
/// changer à l'écran).
abstract final class _MoiColors {
  static const red = AppColors.red;
  static const redSoft = AppColors.redSoft;
  static const green = AppColors.green;
  static const yellowText = AppColors.yellowText;
  static const ink = AppColors.ink;
  static const muted = AppColors.textMuted;
  static const background = Color(0xFFF4F4F4);
}

/// Raccourci de l'écran « Moi » : icône, libellé et page ouverte.
typedef AccountShortcut = (IconData icon, String label, String route);

/// Raccourcis de l'écran « Moi », rangés comme le « centre personnel » des
/// grandes plateformes : une ligne d'icônes pleines rouges (mes achats), une
/// ligne d'icônes vertes (mon compte), puis les autres services.
class AccountMenu {
  const AccountMenu({
    required this.shopping,
    required this.account,
    required this.more,
  });

  /// Coupons, favoris, boutiques suivies, historique, retours et litiges.
  final List<AccountShortcut> shopping;

  /// Avantages, adresses, service client, aide, paramètres.
  final List<AccountShortcut> account;

  /// Tous les autres services de l'App (rien n'est retiré).
  final List<AccountShortcut> more;

  List<AccountShortcut> get all => [...shopping, ...account, ...more];
}

/// Construit les raccourcis selon le profil (vendeur, administrateur) et les
/// modules allumés.
AccountMenu buildAccountMenu({
  bool isSeller = false,
  bool isAdmin = false,
  bool samples = false,
  bool resellers = false,
}) {
  return AccountMenu(
    shopping: const [
      (Icons.confirmation_number, 'Mes coupons', '/mes-coupons'),
      (Icons.favorite, 'Favoris', '/mes-suivis'),
      (Icons.storefront, 'Boutiques suivies', '/mes-suivis?onglet=boutiques'),
      (Icons.history, 'Vus récemment', '/vus-recemment'),
      (Icons.currency_exchange, 'Retours et litiges', '/orders?etape=refund'),
    ],
    account: const [
      (Icons.card_giftcard_outlined, 'Mes avantages', '/avantages'),
      (Icons.place_outlined, 'Mes adresses', '/mes-adresses'),
      (Icons.headset_mic_outlined, 'Service client', '/aide'),
      (Icons.chat_bubble_outline, 'Messages', '/messages'),
      (Icons.settings_outlined, 'Paramètres', '/parametres'),
    ],
    more: [
      (Icons.request_quote_outlined, 'Devis en gros', '/devis'),
      (Icons.redeem_outlined, 'Parrainage', '/parrainage'),
      (Icons.notifications_none, 'Notifications', '/notifications'),
      (Icons.location_city_outlined, 'Villes et secteurs', '/villes'),
      (
        Icons.local_shipping_outlined,
        'Chef des livreurs',
        '/entreprise-livraison',
      ),
      if (samples)
        (Icons.inventory_2_outlined, 'Mes échantillons', '/mes-echantillons'),
      if (resellers)
        (Icons.sell_outlined, 'Ma sélection de revendeur', '/revendeur'),
      // « Devenir fournisseur », « Mon profil » et « Tous les services » sont
      // dans Paramètres (demande d'Adja : alléger « Plus de services »).
      if (isSeller) (Icons.storefront_outlined, 'Espace vendeur', '/seller'),
      if (isAdmin)
        (Icons.admin_panel_settings_outlined, 'Administration', '/admin'),
    ],
  );
}

/// Page ouverte par une étape de la ligne « Mes commandes ».
String orderBucketRoute(OrderBucket bucket) => bucket == OrderBucket.group
    ? '/group-buy?onglet=mes'
    : '/orders?etape=${bucket.name}';

/// Ligne sous le nom : le numéro s'il est connu, sinon une invitation à
/// l'ajouter (le livreur appelle ce numéro).
({String text, bool missing}) accountContactLine({
  String? profilePhone,
  String? authPhone,
  String? email,
}) {
  for (final value in [profilePhone, authPhone]) {
    final phone = (value ?? '').trim();
    if (phone.isNotEmpty) return (text: phone, missing: false);
  }
  final mail = (email ?? '').trim();
  return mail.isEmpty
      ? (text: 'Ajouter mon numéro', missing: true)
      : (text: '$mail · ajouter mon numéro', missing: true);
}

/// Page « Moi » : profil, commandes par étape, portefeuille, raccourcis et
/// suggestions d'articles, sur le modèle du « centre personnel » de Pinduoduo.
class AccountPage extends ConsumerStatefulWidget {
  const AccountPage({super.key});

  @override
  ConsumerState<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends ConsumerState<AccountPage> {
  Future<Map<OrderBucket, int>>? _counts;
  late Future<bool> _isSeller;
  late Future<bool> _isAdmin;
  String? _profileName;
  String? _profilePhone;

  @override
  void initState() {
    super.initState();
    _loadProfileName();
    _counts = _loadCounts();
    _isSeller = _loadIsSeller();
    _isAdmin = _loadIsAdmin();
  }

  /// Nom choisi par le client dans son profil (pseudo, sinon prénom et nom)
  /// et son numéro de téléphone.
  Future<void> _loadProfileName() async {
    try {
      final client = ref.read(supabaseProvider);
      final user = client?.auth.currentUser;
      if (client == null || user == null) return;
      final row = await client
          .from('profiles')
          .select('display_name,first_name,last_name,phone')
          .eq('id', user.id)
          .maybeSingle();
      final name = profileDisplayName(row);
      final phone = (row?['phone'] ?? '').toString().trim();
      if (!mounted) return;
      setState(() {
        if (name.isNotEmpty) _profileName = name;
        _profilePhone = phone.isEmpty ? null : phone;
      });
    } catch (_) {
      // Le nom est un confort : l'e-mail reste affiché à défaut.
    }
  }

  /// Administrateur actif : affiche le raccourci « Administration ».
  Future<bool> _loadIsAdmin() async {
    try {
      final client = ref.read(supabaseProvider);
      final user = client?.auth.currentUser;
      if (client == null || user == null) return false;
      final row = await client
          .from('admin_users')
          .select('user_id')
          .eq('user_id', user.id)
          .eq('active', true)
          .maybeSingle();
      return row != null;
    } catch (_) {
      return false;
    }
  }

  /// Vendeur : « Espace vendeur » ; sinon « Devenir vendeur » (jamais les deux).
  Future<bool> _loadIsSeller() async {
    try {
      final client = ref.read(supabaseProvider);
      final user = client?.auth.currentUser;
      if (client == null || user == null) return false;
      final rows = await client
          .from('sellers')
          .select('id')
          .eq('user_id', user.id)
          .limit(1);
      return (rows as List).isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  Future<Map<OrderBucket, int>> _loadCounts() async {
    final repo = ref.read(checkoutRepositoryProvider);
    final client = ref.read(supabaseProvider);
    if (repo == null || client?.auth.currentUser == null) return const {};
    var orders = markClaims(await repo.orders(limit: 50), await loadClaimOrderIds(client));
    // Même rangement que « Mes commandes » (paiement à la livraison compris).
    try {
      orders = markAwaitingCash(orders, await client!.rpc('my_cod_pending_orders'));
    } catch (_) {
      // Sans ce repère, on garde le statut brut.
    }
    final counts = <OrderBucket, int>{};
    for (final order in orders) {
      final bucket = OrderBucket.of(order);
      if (bucket != null) counts[bucket] = (counts[bucket] ?? 0) + 1;
    }
    // Achat groupé : mes groupes payés encore en cours (à partager).
    try {
      final mine = await client!.rpc('my_group_buys');
      if (mine is List) {
        final waiting = mine.whereType<Map>().where(
          (g) => g['status'] == 'OPEN' && g['my_status'] == 'PAID',
        );
        if (waiting.isNotEmpty) counts[OrderBucket.group] = waiting.length;
      }
    } catch (_) {
      // Le compteur est un confort : ne bloque pas la page.
    }
    return counts;
  }

  @override
  Widget build(BuildContext context) {
    final acctFlags =
        ref.watch(featureFlagsProvider).asData?.value ?? FeatureFlags.allOn;
    final user = ref.watch(supabaseProvider)?.auth.currentUser;
    final meta = user?.userMetadata ?? const <String, dynamic>{};
    final name =
        (_profileName ??
                meta['display_name'] ??
                meta['full_name'] ??
                meta['name'] ??
                user?.email ??
                '')
            .toString();
    final contact = accountContactLine(
      profilePhone: _profilePhone,
      authPhone: user?.phone,
      email: user?.email,
    );

    return Scaffold(
      backgroundColor: _MoiColors.background,
      bottomNavigationBar: const MainBottomBar(current: MainTab.account),
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          color: _MoiColors.red,
          onRefresh: () async {
            final next = _loadCounts();
            setState(() {
              _counts = next;
              _isSeller = _loadIsSeller();
              _isAdmin = _loadIsAdmin();
            });
            await _loadProfileName();
            await next;
          },
          child: CustomScrollView(
            slivers: [
              SliverList.list(
                children: [
                  // ---- Profil et bandeau des bons
                  Container(
                    color: Colors.white,
                    padding: const EdgeInsets.fromLTRB(16, 18, 16, 12),
                    child: Column(
                      children: [
                        _ProfileHeader(
                          name: name,
                          signedIn: user != null,
                          contact: contact,
                        ),
                        const SizedBox(height: 14),
                        const _CouponBanner(),
                      ],
                    ),
                  ),
                  if (user != null) const _StaffInvitationCard(),
                  if (user != null) const _AgentEntry(),
                  const SizedBox(height: 8),
                  // ---- Mes commandes (5 étapes, achat groupé compris)
                  _Panel(
                    title: 'Mes commandes',
                    action: 'Tout voir',
                    onAction: () => context.push('/orders'),
                    child: FutureBuilder<Map<OrderBucket, int>>(
                      future: _counts,
                      builder: (context, snapshot) {
                        final counts = snapshot.data ?? const {};
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final bucket in OrderBucket.mainRow)
                              _Shortcut(
                                icon: bucket.icon,
                                label: bucket.label,
                                color: const Color(0xFF555555),
                                badge: counts[bucket] ?? 0,
                                onTap: () =>
                                    context.push(orderBucketRoute(bucket)),
                              ),
                          ],
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 8),
                  // ---- Portefeuille
                  _Panel(
                    title: 'Mon portefeuille',
                    action: 'Mes remboursements',
                    onAction: () => context.push('/portefeuille'),
                  ),
                  const SizedBox(height: 8),
                  FutureBuilder<List<bool>>(
                    future: Future.wait([_isSeller, _isAdmin]),
                    builder: (context, snapshot) {
                      final menu = buildAccountMenu(
                        isSeller: snapshot.data?[0] ?? false,
                        isAdmin: snapshot.data?[1] ?? false,
                        samples: acctFlags.isOn('samples'),
                        resellers: acctFlags.isOn('resellers'),
                      );
                      return Column(
                        children: [
                          // ---- Mes achats : icônes pleines rouges
                          _ShortcutPanel(
                            items: menu.shopping,
                            color: _MoiColors.red,
                            iconSize: 32,
                          ),
                          const SizedBox(height: 8),
                          // ---- Mon compte : icônes vertes
                          _ShortcutPanel(
                            items: menu.account,
                            color: _MoiColors.green,
                            iconSize: 30,
                          ),
                          const SizedBox(height: 8),
                          // ---- Les autres services, pliés derrière une flèche
                          _MoreServicesPanel(items: menu.more),
                        ],
                      );
                    },
                  ),
                  const CommunityCard(),
                ],
              ),
              const RecommendedProductsSliver(title: 'Pour vous'),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProfileHeader extends StatelessWidget {
  const _ProfileHeader({
    required this.name,
    required this.signedIn,
    required this.contact,
  });

  final String name;
  final bool signedIn;
  final ({String text, bool missing}) contact;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        CircleAvatar(
          radius: 32,
          backgroundColor: _MoiColors.green,
          child: Text(
            name.isEmpty ? '?' : name.characters.first.toUpperCase(),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 28,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: !signedIn
              ? Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: _MoiColors.red,
                    ),
                    onPressed: () => context.push('/auth'),
                    child: const Text('Se connecter'),
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 22,
                        color: _MoiColors.ink,
                      ),
                    ),
                    const SizedBox(height: 4),
                    InkWell(
                      onTap: () => context.push('/profil'),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.phone_android,
                            size: 18,
                            color: _MoiColors.green,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              contact.text,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: _MoiColors.muted,
                                fontSize: 15,
                              ),
                            ),
                          ),
                          const Icon(
                            Icons.chevron_right,
                            size: 20,
                            color: _MoiColors.muted,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
        ),
      ],
    );
  }
}

/// Bandeau rouge pâle vers les bons de réduction (« prenez-les d'abord »).
class _CouponBanner extends StatelessWidget {
  const _CouponBanner();

  @override
  Widget build(BuildContext context) {
    return Material(
      color: _MoiColors.redSoft,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => context.push('/promotions'),
        child: const Padding(
          padding: EdgeInsets.fromLTRB(14, 14, 8, 14),
          child: Row(
            children: [
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: 'Bons de réduction',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      TextSpan(text: '  |  '),
                      TextSpan(text: "Prenez-les d'abord"),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: _MoiColors.red, fontSize: 15),
                ),
              ),
              Icon(Icons.chevron_right, color: _MoiColors.red),
            ],
          ),
        ),
      ),
    );
  }
}

/// Bloc blanc avec un titre et un lien « … › » à droite.
class _Panel extends StatelessWidget {
  const _Panel({
    required this.title,
    required this.action,
    required this.onAction,
    this.child,
  });

  final String title;
  final String action;
  final VoidCallback onAction;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final header = InkWell(
      onTap: onAction,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 10, 14),
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: const TextStyle(fontSize: 20, color: _MoiColors.ink),
              ),
            ),
            Text(
              action,
              style: const TextStyle(color: _MoiColors.muted, fontSize: 15),
            ),
            const Icon(Icons.chevron_right, color: _MoiColors.muted),
          ],
        ),
      ),
    );
    return Container(
      color: Colors.white,
      child: child == null
          ? header
          : Column(
              children: [
                header,
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                  child: child,
                ),
              ],
            ),
    );
  }
}

class _ShortcutPanel extends StatelessWidget {
  const _ShortcutPanel({
    required this.items,
    required this.color,
    this.iconSize = 28,
  });

  final List<AccountShortcut> items;
  final Color color;
  final double iconSize;

  static const _perRow = 5;

  @override
  Widget build(BuildContext context) {
    final rows = <List<AccountShortcut>>[];
    for (var i = 0; i < items.length; i += _perRow) {
      rows.add(items.sublist(i, (i + _perRow).clamp(0, items.length)));
    }
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
      child: Column(
        children: [
          for (final row in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final (icon, label, route) in row)
                    _Shortcut(
                      icon: icon,
                      label: label,
                      color: color,
                      iconSize: iconSize,
                      onTap: () => context.push(route),
                    ),
                  // Cases vides pour garder les colonnes alignées.
                  for (var k = row.length; k < _perRow; k++)
                    const Expanded(child: SizedBox()),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// « Plus de services » : pliés par défaut, la flèche les déplie.
class _MoreServicesPanel extends StatefulWidget {
  const _MoreServicesPanel({required this.items});

  final List<AccountShortcut> items;

  @override
  State<_MoreServicesPanel> createState() => _MoreServicesPanelState();
}

class _MoreServicesPanelState extends State<_MoreServicesPanel> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.white,
      child: Column(
        children: [
          InkWell(
            onTap: () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 10, 14),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Plus de services',
                      style: TextStyle(fontSize: 18, color: _MoiColors.ink),
                    ),
                  ),
                  AnimatedRotation(
                    turns: _open ? 0.5 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: const Icon(
                      Icons.keyboard_arrow_down,
                      size: 28,
                      color: _MoiColors.muted,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_open)
            _ShortcutPanel(
              items: widget.items,
              color: _MoiColors.yellowText,
              iconSize: 26,
            ),
        ],
      ),
    );
  }
}

class _Shortcut extends StatelessWidget {
  const _Shortcut({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
    this.badge = 0,
    this.iconSize = 28,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
  final int badge;
  final double iconSize;

  static const _labelStyle = TextStyle(fontSize: 12, color: Color(0xFF444444));

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              Badge(
                isLabelVisible: badge > 0,
                label: Text(badge > 99 ? '99+' : '$badge'),
                backgroundColor: _MoiColors.red,
                child: Icon(icon, size: iconSize, color: color),
              ),
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: label.contains(' ')
                    ? Text(
                        label,
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                        style: _labelStyle,
                      )
                    // Mot unique long : réduit plutôt que coupé (« Rembours… »).
                    : FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(label, maxLines: 1, style: _labelStyle),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Invitation d'un fournisseur à devenir son agent.
class _StaffInvitationCard extends ConsumerStatefulWidget {
  const _StaffInvitationCard();

  @override
  ConsumerState<_StaffInvitationCard> createState() =>
      _StaffInvitationCardState();
}

class _StaffInvitationCardState extends ConsumerState<_StaffInvitationCard> {
  Map<String, dynamic>? _invitation;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final raw = await ref.read(supabaseProvider)?.rpc('my_staff_invitation');
      if (mounted) {
        setState(
          () =>
              _invitation = raw is Map ? Map<String, dynamic>.from(raw) : null,
        );
      }
    } catch (_) {
      // Pas d'invitation affichée si la vérification échoue.
    }
  }

  Future<void> _answer(bool accept) async {
    final invitation = _invitation;
    if (invitation == null || _busy) return;
    setState(() => _busy = true);
    try {
      await ref
          .read(supabaseProvider)
          ?.rpc(
            'answer_staff_invitation',
            params: {'p_id': invitation['id'], 'p_accept': accept},
          );
      if (!mounted) return;
      setState(() => _invitation = null);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            accept
                ? 'Vous êtes maintenant agent. Créez votre code personnel.'
                : 'Invitation refusée.',
          ),
        ),
      );
      // Agent : le code personnel devient obligatoire tout de suite.
      if (accept) personalCodeRelock.value++;
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Réponse impossible. ${friendlyError(error)}')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final invitation = _invitation;
    if (invitation == null) return const SizedBox.shrink();
    final role = staffRoleLabels[invitation['role']] ?? invitation['role'];
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      child: Card(
        color: AppColors.greenSoft,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${invitation['seller_name']} vous invite comme $role',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'En acceptant, vous aurez votre propre code personnel et votre '
                'journée sera pointée.',
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _busy ? null : () => _answer(false),
                    child: const Text('Refuser'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _busy ? null : () => _answer(true),
                    child: const Text('Accepter'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Accès à l'espace agent, affiché seulement pour les agents d'un fournisseur.
class _AgentEntry extends ConsumerStatefulWidget {
  const _AgentEntry();

  @override
  ConsumerState<_AgentEntry> createState() => _AgentEntryState();
}

class _AgentEntryState extends ConsumerState<_AgentEntry> {
  late final Future<Object?> _context = _load();

  Future<Object?> _load() async {
    try {
      return await ref.read(supabaseProvider)?.rpc('agent_context');
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Object?>(
      future: _context,
      builder: (context, snapshot) {
        final ctx = snapshot.data;
        if (ctx is! Map) return const SizedBox.shrink();
        final role = staffRoleLabels[ctx['role']] ?? ctx['role'];
        return Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Material(
            color: AppColors.greenSoft,
            borderRadius: BorderRadius.circular(12),
            child: ListTile(
              leading: const Icon(Icons.badge, color: AppColors.green),
              title: Text('Espace agent · ${ctx['seller_name']}'),
              subtitle: Text('$role · commandes et stock'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push('/agent'),
            ),
          ),
        );
      },
    );
  }
}

/// Nom à afficher depuis une ligne `profiles` : pseudo, sinon prénom et nom.
String profileDisplayName(Map<String, dynamic>? row) {
  if (row == null) return '';
  final display = (row['display_name'] ?? '').toString().trim();
  // Un e-mail n'est pas un nom : prénom et nom passent avant.
  if (display.isNotEmpty && !display.contains('@')) return display;
  final full = [row['first_name'], row['last_name']]
      .map((v) => (v ?? '').toString().trim())
      .where((v) => v.isNotEmpty)
      .join(' ');
  if (full.isNotEmpty) return full;
  if (display.isNotEmpty) return display;
  return '';
}
