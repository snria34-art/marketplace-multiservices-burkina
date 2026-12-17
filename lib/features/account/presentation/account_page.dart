import 'package:material_ui/material_ui.dart';
import '../../marketing/presentation/marketing_widgets.dart';
import '../../growth/presentation/growth_pages.dart' show DailyRewardsCard;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/security/personal_code.dart';
import '../../seller/presentation/seller_staff_page.dart' show staffRoleLabels;
import '../../../core/widgets/main_bottom_bar.dart';
import '../../../core/status/feature_flags.dart';
import '../../catalog/presentation/widgets/product_grid.dart';
import '../../checkout/presentation/orders_page.dart';
import '../../../core/format/display_name.dart';
import 'profile_page.dart' show profileNameVersion;

/// Page « Moi » : profil, commandes par étape, raccourcis du compte.
class AccountPage extends ConsumerStatefulWidget {
  const AccountPage({super.key});

  @override
  ConsumerState<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends ConsumerState<AccountPage> {
  static const _red = Color(0xFFE5322D);

  Future<Map<OrderBucket, int>>? _counts;
  late Future<bool> _isSeller;
  late Future<bool> _isAdmin;
  // Nom du profil (prénom + nom) pour l'en-tête ; null tant qu'il est inconnu.
  String? _profileName;
  // Photo de profil affichée dans l'en-tête ; null tant qu'il n'y en a pas.
  String? _avatarUrl;

  @override
  void initState() {
    super.initState();
    _counts = _loadCounts();
    _isSeller = _loadIsSeller();
    _isAdmin = _loadIsAdmin();
    _loadProfileName();
    profileNameVersion.addListener(_loadProfileName);
  }

  @override
  void dispose() {
    profileNameVersion.removeListener(_loadProfileName);
    super.dispose();
  }

  /// Nom de l'en-tête : prénom + nom du profil, jamais l'adresse e-mail.
  Future<void> _loadProfileName() async {
    try {
      final client = ref.read(supabaseProvider);
      final user = client?.auth.currentUser;
      if (client == null || user == null) return;
      final row = await client
          .from('profiles')
          .select('first_name,last_name,display_name,avatar_url')
          .eq('id', user.id)
          .maybeSingle();
      final name = nomPresentable(
        firstName: row?['first_name']?.toString(),
        lastName: row?['last_name']?.toString(),
        displayName: row?['display_name']?.toString(),
      );
      final avatar = row?['avatar_url']?.toString().trim() ?? '';
      final avatarUrl = avatar.isEmpty
          ? null
          : avatar.startsWith('http')
              ? avatar
              : client.storage.from('avatars').getPublicUrl(avatar);
      if (mounted) {
        setState(() {
          _profileName = name;
          _avatarUrl = avatarUrl;
        });
      }
    } catch (_) {
      // Sans nom, l'en-tête affiche « Mon compte » : ce n'est pas bloquant.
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

  /// Vendeur validé seulement : « Espace vendeur ». Une demande en attente ou
  /// refusée affiche « Devenir fournisseur » (page Devenir partenaire).
  Future<bool> _loadIsSeller() async {
    try {
      final client = ref.read(supabaseProvider);
      final user = client?.auth.currentUser;
      if (client == null || user == null) return false;
      final rows = await client
          .from('sellers')
          .select('id')
          .eq('user_id', user.id)
          .eq('verification_status', 'VERIFIED')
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
    final orders = await loadCustomerOrders(ref);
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
    // En-tête : nom du profil, à défaut « Mon compte » ; jamais l'e-mail en titre.
    final name = _profileName ?? 'Mon compte';
    final initial = (_profileName ?? user?.email ?? '').trim();
    final contact = user?.phone?.isNotEmpty == true ? user!.phone! : user?.email;

    return Scaffold(
      backgroundColor: const Color(0xFFF4F4F4),
      bottomNavigationBar: const MainBottomBar(current: MainTab.account),
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          color: _red,
          onRefresh: () async {
            final next = _loadCounts();
            setState(() {
              _counts = next;
              _isSeller = _loadIsSeller();
              _isAdmin = _loadIsAdmin();
            });
            _loadProfileName();
            await next;
          },
          child: CustomScrollView(
            slivers: [
              SliverList.list(
            children: [
              // ---- Profil
              Container(
                color: Colors.white,
                padding: const EdgeInsets.fromLTRB(16, 18, 16, 14),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 30,
                      backgroundColor: const Color(0xFF5B6CC9),
                      foregroundImage:
                          _avatarUrl == null ? null : NetworkImage(_avatarUrl!),
                      onForegroundImageError: (_, _) {},
                      child: Text(
                        initial.isEmpty ? '?' : initial.characters.first.toUpperCase(),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 28,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: user == null
                          ? Align(
                              alignment: Alignment.centerLeft,
                              child: FilledButton(
                                style: FilledButton.styleFrom(
                                  backgroundColor: _red,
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
                                  style: const TextStyle(fontSize: 22),
                                ),
                                if (contact != null && contact.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Text(
                                      contact,
                                      style: const TextStyle(
                                        color: Color(0xFF757575),
                                        fontSize: 15,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                    ),
                  ],
                ),
              ),
              if (user != null) const _StaffInvitationCard(),
              if (user != null) const _AgentEntry(),
              const SizedBox(height: 8),
              // ---- Mes commandes
              Container(
                color: Colors.white,
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 14),
                child: Column(
                  children: [
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Mes commandes',
                            style: TextStyle(fontSize: 20),
                          ),
                        ),
                        TextButton(
                          onPressed: () => context.push('/orders'),
                          child: const Text(
                            'Tout voir ›',
                            style: TextStyle(color: Color(0xFF8C8C8C)),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    FutureBuilder<Map<OrderBucket, int>>(
                      future: _counts,
                      builder: (context, snapshot) {
                        final counts = snapshot.data ?? const {};
                        return Row(
                          children: [
                            for (final bucket in OrderBucket.mainRow.where((b) => b != OrderBucket.group))
                              _Shortcut(
                                icon: bucket.icon,
                                label: bucket.label,
                                color: const Color(0xFF555555),
                                badge: counts[bucket] ?? 0,
                                onTap: () => bucket == OrderBucket.group
                                    ? context.push('/group-buy?onglet=mes')
                                    : context.push(
                                        '/orders?etape=${bucket.name}',
                                      ),
                              ),
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              FutureBuilder<List<bool>>(
                future: Future.wait([_isSeller, _isAdmin]),
                builder: (context, snapshot) {
                  final isSeller = snapshot.data?[0] ?? false;
                  final isAdmin = snapshot.data?[1] ?? false;
                  return _ShortcutPanel(
                    color: _red,
                    items: [
                      (Icons.request_quote_outlined, 'Devis en gros', '/devis'),
                      (Icons.local_offer, 'Mes coupons', '/mes-coupons'),
                      (Icons.card_giftcard, 'Parrainage', '/parrainage'),
                      (Icons.storefront_outlined, 'Boutiques suivies', '/follows'),
                      (Icons.account_balance_wallet_outlined, 'Portefeuille',
                          '/portefeuille'),
                      (Icons.currency_exchange, 'Remboursements',
                          '/orders?etape=refund'),
                      (Icons.person_outline, 'Mon profil', '/profil'),
                      (Icons.place_outlined, 'Mes adresses', '/mes-adresses'),
                      (Icons.local_shipping_outlined, 'Chef des livreurs',
                          '/entreprise-livraison'),
                      (Icons.apps, 'Tous les modules', '/modules'),
                      (Icons.card_giftcard, 'Mes avantages', '/avantages'),
                      if (acctFlags.isOn('samples'))
                        (Icons.inventory_2_outlined, 'Mes échantillons', '/mes-echantillons'),
                      if (acctFlags.isOn('resellers'))
                        (Icons.sell_outlined, 'Ma sélection de revendeur', '/revendeur'),
                      (Icons.support_agent, 'Service client', '/messages'),
                      if (isSeller)
                        (Icons.storefront_outlined, 'Espace vendeur', '/seller')
                      else
                        (Icons.handshake_outlined, 'Devenir fournisseur',
                            '/partenaire'),
                      (Icons.home_repair_service_outlined, 'Espace prestataire',
                          '/provider'),
                      (Icons.settings_outlined, 'Paramètres', '/parametres'),
                      if (isAdmin)
                        (Icons.admin_panel_settings_outlined, 'Administration',
                            '/admin'),
                    ],
                  );
                },
              ),
              const DailyRewardsCard(),
              const CommunityCard(),
            ],
              ),
              const RecommendedProductsSliver(),
            ],
          ),
        ),
      ),
    );
  }
}

class _ShortcutPanel extends StatelessWidget {
  const _ShortcutPanel({
    required this.items,
    required this.color,
  });

  final List<(IconData, String, String)> items;
  final Color color;

  static const _perRow = 4;

  @override
  Widget build(BuildContext context) {
    final rows = <List<(IconData, String, String)>>[];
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
                      onTap: () => context.push(route),
                    ),
                  // Cases vides pour garder 4 colonnes alignées.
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

class _Shortcut extends StatelessWidget {
  const _Shortcut({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
    this.badge = 0,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
  final int badge;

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
                backgroundColor: const Color(0xFFE5322D),
                child: Icon(icon, size: 28, color: color),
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
        setState(() => _invitation = raw is Map ? Map<String, dynamic>.from(raw) : null);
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
      await ref.read(supabaseProvider)?.rpc('answer_staff_invitation', params: {
        'p_id': invitation['id'],
        'p_accept': accept,
      });
      if (!mounted) return;
      setState(() => _invitation = null);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(accept
              ? 'Vous êtes maintenant agent. Créez votre code personnel.'
              : 'Invitation refusée.'),
        ),
      );
      // Agent : le code personnel devient obligatoire tout de suite.
      if (accept) personalCodeRelock.value++;
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Réponse impossible : $error')),
      );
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
        color: const Color(0xFFEAF7EC),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${invitation['seller_name']} vous invite comme $role',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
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
            color: const Color(0xFFEAF1FD),
            borderRadius: BorderRadius.circular(12),
            child: ListTile(
              leading: const Icon(Icons.badge, color: Color(0xFF1E6FD9)),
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
