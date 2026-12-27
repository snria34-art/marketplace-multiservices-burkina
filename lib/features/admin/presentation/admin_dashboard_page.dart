import 'package:material_ui/material_ui.dart';
import '../../ai/presentation/ai_pages.dart' show showAdminDailySummary;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/widgets/account_session_action_button.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/format/fcfa_text.dart';
import '../../../core/format/error_text.dart';
import '../../../core/format/input_parse.dart';

class AdminDashboardPage extends ConsumerStatefulWidget {
  const AdminDashboardPage({super.key});

  @override
  ConsumerState<AdminDashboardPage> createState() =>
      _AdminDashboardPageState();
}

class _AdminDashboardPageState
    extends ConsumerState<AdminDashboardPage> {
  late Future<_AdminSnapshot> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<_AdminSnapshot> _load() async {
    final client = ref.read(supabaseProvider);

    if (client == null || client.auth.currentUser == null) {
      throw StateError('Authentification requise.');
    }

    final dashboard = await client.rpc('get_admin_dashboard');
    final moduleRows = await client
        .from('marketplace_modules')
        .select('key,label,route,enabled,sort_order')
        .order('sort_order', ascending: true)
        .limit(100);

    final map = dashboard is Map
        ? Map<String, dynamic>.from(dashboard)
        : const <String, dynamic>{};

    final modules = (moduleRows as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();

    // Retraits des vendeurs : réservés au propriétaire (le serveur refuse
    // les autres rôles), le bouton n'apparaît que pour lui.
    var isOwner = false;
    try {
      isOwner = await client.rpc('admin_is_owner') == true;
    } catch (_) {
      isOwner = false;
    }

    return _AdminSnapshot(
      metrics: map,
      modules: modules,
      isOwner: isOwner,
    );
  }

  Future<void> _toggleModule(
    Map<String, dynamic> module,
    bool enabled,
  ) async {
    final client = ref.read(supabaseProvider);

    if (client == null) return;

    try {
      await client.rpc(
        'admin_set_marketplace_module_enabled',
        params: {
          'p_key': module['key'],
          'p_enabled': enabled,
        },
      );

      if (!mounted) return;
      setState(() => _future = _load());
    } catch (error) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Modification refusée. ${friendlyError(error)}',
          ),
        ),
      );
    }
  }

  Future<void> _sendPushTest() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;

    try {
      await client.rpc(
        'admin_send_test_notification',
        params: {
          'p_title': 'Test Marketplace Burkina',
          'p_body': 'Notification push de test envoyée depuis l’administration.',
        },
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Notification de test envoyée.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Test push impossible. ${friendlyError(error)}')),
      );
    }
  }

  Future<void> _addAssociate() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;

    final results = await Future.wait([
      client.from('company').select('id,legal_name').order('legal_name', ascending: true).limit(100),
      client.from('share_classes').select('id,company_id,name,nominal_value').order('name', ascending: true).limit(200),
      client.from('profiles').select('id,display_name,status').order('display_name', ascending: true).limit(500),
    ]);

    final companies = (results[0] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
    final shareClasses = (results[1] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
    final profiles = (results[2] as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();

    if (!mounted) return;

    String? companyId;
    String? shareClassId;
    String? shareholderId;
    final sharesController = TextEditingController(text: '1');
    num? readShares() {
      final value = num.tryParse(sharesController.text
          .trim()
          .replaceAll(RegExp(r'[\s\u00A0\u202F]'), '')
          .replaceAll(',', '.'));
      return value == null || value <= 0 ? null : value;
    }
    final amountController = TextEditingController();
    final referenceController = TextEditingController();

    final values = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          final classesForCompany = companyId == null
              ? const <Map<String, dynamic>>[]
              : shareClasses.where(
                  (row) => row['company_id']?.toString() == companyId,
                ).toList();

          return AlertDialog(
            title: const Text('Ajouter un associé'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: companyId,
                    decoration: const InputDecoration(labelText: 'Société'),
                    items: companies.map((row) {
                      return DropdownMenuItem<String>(
                        value: row['id'].toString(),
                        child: Text(row['legal_name'].toString()),
                      );
                    }).toList(),
                    onChanged: (value) {
                      setDialogState(() {
                        companyId = value;
                        shareClassId = null;
                      });
                    },
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    initialValue: shareClassId,
                    decoration: const InputDecoration(labelText: 'Classe de parts'),
                    items: classesForCompany.map((row) {
                      return DropdownMenuItem<String>(
                        value: row['id'].toString(),
                        child: Text(
                          '${row['name']} • ${fcfaOrDash(row['nominal_value'])}',
                        ),
                      );
                    }).toList(),
                    onChanged: (value) =>
                        setDialogState(() => shareClassId = value),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    initialValue: shareholderId,
                    decoration: const InputDecoration(labelText: 'Utilisateur'),
                    items: profiles.map((row) {
                      final name = row['display_name']?.toString();
                      return DropdownMenuItem<String>(
                        value: row['id'].toString(),
                        child: Text(
                          (name == null || name.isEmpty)
                              ? row['id'].toString()
                              : name,
                        ),
                      );
                    }).toList(),
                    onChanged: (value) =>
                        setDialogState(() => shareholderId = value),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: sharesController,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    onChanged: (_) => setDialogState(() {}),
                    decoration: const InputDecoration(labelText: 'Nombre de parts'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: amountController,
                    keyboardType: TextInputType.number,
                    onChanged: (_) => setDialogState(() {}),
                    decoration: InputDecoration(
                      labelText: 'Montant payé (FCFA)',
                      errorText: amountController.text.trim().isNotEmpty &&
                              parseFcfa(amountController.text) == null
                          ? 'Montant invalide, ex. 100 000.'
                          : null,
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: referenceController,
                    onChanged: (_) => setDialogState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'Référence du paiement vérifié',
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Annuler'),
              ),
              FilledButton(
                onPressed: companyId != null &&
                        shareClassId != null &&
                        shareholderId != null &&
                        readShares() != null &&
                        parseFcfa(amountController.text) != null &&
                        referenceController.text.trim().isNotEmpty
                    ? () => Navigator.pop(dialogContext, true)
                    : null,
                child: const Text('Valider'),
              ),
            ],
          );
        },
      ),
    );

    final parsedShares = readShares();
    final parsedAmount = parseFcfa(amountController.text);
    final paymentReference = referenceController.text.trim();

    sharesController.dispose();
    amountController.dispose();
    referenceController.dispose();

    if (!mounted ||
        values != true ||
        companyId == null ||
        shareClassId == null ||
        shareholderId == null ||
        parsedShares == null ||
        parsedAmount == null ||
        paymentReference.isEmpty) {
      return;
    }

    try {
      await client.rpc(
        'admin_add_associate_after_payment',
        params: {
          'p_company_id': companyId,
          'p_shareholder_id': shareholderId,
          'p_share_class_id': shareClassId,
          'p_shares': parsedShares,
          'p_paid_amount': parsedAmount,
          'p_payment_reference': paymentReference,
        },
      );

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Associé activé.')),
      );
      setState(() => _future = _load());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Activation refusée. ${friendlyError(error)}')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Administration'),
        actions: [
          IconButton(
            tooltip: 'Actualiser',
            onPressed: () => setState(() => _future = _load()),
            icon: const Icon(Icons.refresh),
          ),
          const AccountSessionActionButton(),
        ],
      ),
      body: FutureBuilder<_AdminSnapshot>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }

          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Accès ou chargement impossible. ${friendlyError(snapshot.error)}',
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }

          final data = snapshot.data;
          if (data == null) {
            return const SizedBox.shrink();
          }

          final metrics = data.metrics;

          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              Text(
                'Vue d’ensemble',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  _Metric('Utilisateurs', metrics['users'], color: AppColors.greenSoft),
                  _Metric('Vendeurs', metrics['sellers'], color: AppColors.yellowSoft),
                  _Metric('Boutiques', metrics['shops'], color: AppColors.yellowSoft),
                  _Metric('Produits actifs', metrics['active_products'], color: AppColors.greenSoft),
                  _Metric('Commandes', metrics['orders'], color: AppColors.yellowSoft),
                  _Metric('Support ouvert', metrics['open_support'], color: AppColors.redSoft),
                  _Metric('Fraudes à traiter', metrics['fraud_reports'], color: AppColors.redSoft),
                ],
              ),
              const SizedBox(height: 20),
              Text(
                'Modules marketplace',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              for (final module in data.modules)
                Card(
                  child: SwitchListTile(
                    title: Text(
                      module['label']?.toString() ?? module['key'].toString(),
                    ),
                    subtitle: Text(
                      module['route']?.toString() ?? '',
                    ),
                    value: module['enabled'] == true,
                    onChanged: (value) =>
                        _toggleModule(module, value),
                  ),
                ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _addAssociate,
                icon: const Icon(Icons.person_add_alt_1_outlined),
                label: const Text('Ajouter un associé après paiement'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => context.push('/admin/reviews'),
                icon: const Icon(Icons.rate_review_outlined),
                label: const Text('Modérer les avis clients'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => context.push('/admin/platform-health'),
                icon: const Icon(Icons.monitor_heart_outlined),
                label: const Text('Surveillance et réparations'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => showAdminDailySummary(context, ref),
                icon: const Icon(Icons.auto_awesome),
                label: const Text('Point du jour par l’IA'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => context.push('/admin/paiement-livraison'),
                icon: const Icon(Icons.payments_outlined),
                label: const Text('Paiement à la livraison (espèces livreurs)'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => context.push('/admin/assistant'),
                icon: const Icon(Icons.support_agent_outlined),
                label: const Text('Ouvrir mon assistant technique IA'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => context.push('/admin/retours'),
                icon: const Icon(Icons.assignment_return),
                label: const Text('Retours clients à traiter'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => context.push('/admin/return-policies'),
                icon: const Icon(Icons.assignment_return_outlined),
                label: const Text('Configurer les délais de retour'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => context.push('/admin/catalog-moderation'),
                icon: const Icon(Icons.fact_check_outlined),
                label: const Text('Examiner les annonces signalées'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => context.push('/admin/connexions'),
                icon: const Icon(Icons.badge_outlined),
                label: const Text('Connexions des professionnels'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => context.push('/admin/accounts'),
                icon: const Icon(Icons.manage_accounts_outlined),
                label: const Text('Gérer les comptes utilisateurs'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => context.push('/admin/refunds'),
                icon: const Icon(Icons.currency_exchange_outlined),
                label: const Text('Gérer les remboursements'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => context.push('/admin/support'),
                icon: const Icon(Icons.support_agent),
                label: const Text('Demandes d’aide'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => context.push('/admin/proprietaire'),
                icon: const Icon(Icons.verified_user_outlined),
                label: const Text('Espace propriétaire (vérifications, fonctions)'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => context.push('/admin/etat-app'),
                icon: const Icon(Icons.health_and_safety_outlined),
                label: const Text('État de l’App et erreurs'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => context.push('/admin/agents'),
                icon: const Icon(Icons.smart_toy_outlined),
                label: const Text('Agents de surveillance'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => context.push('/admin/entreprises-livraison'),
                icon: const Icon(Icons.local_shipping_outlined),
                label: const Text('Entreprises de livraison'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => context.push('/admin/securite'),
                icon: const Icon(Icons.shield_outlined),
                label: const Text('Sécurité et fraude'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => context.push('/admin/partenaires'),
                icon: const Icon(Icons.how_to_reg_outlined),
                label: const Text('Valider vendeurs et livreurs'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => context.push('/admin/marche'),
                icon: const Icon(Icons.shopping_basket_outlined),
                label: const Text('Courses au marché'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => context.push('/admin/suppressions'),
                icon: const Icon(Icons.person_remove_outlined),
                label: const Text('Suppressions de compte'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => context.push('/admin/litiges'),
                icon: const Icon(Icons.gavel_outlined),
                label: const Text('Litiges'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => context.push('/admin/photos-categories'),
                icon: const Icon(Icons.image_outlined),
                label: const Text('Photos des catégories'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => context.push('/admin/rapport-mensuel'),
                icon: const Icon(Icons.summarize_outlined),
                label: const Text('Rapport mensuel (impôts, IFU)'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => context.push('/admin/commandes'),
                icon: const Icon(Icons.receipt_long_outlined),
                label: const Text('Toutes les commandes'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => context.push('/admin/rayons'),
                icon: const Icon(Icons.category_outlined),
                label: const Text('Rayons et catégories'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => context.push('/admin/bannieres'),
                icon: const Icon(Icons.view_carousel_outlined),
                label: const Text('Bannières d’accueil'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => context.push('/admin/annonces'),
                icon: const Icon(Icons.campaign_outlined),
                label: const Text('Annonces aux utilisateurs'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => context.push('/admin/publicites'),
                icon: const Icon(Icons.rocket_launch_outlined),
                label: const Text('Publicités vendeurs'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => context.push('/admin/communaute'),
                icon: const Icon(Icons.chat_outlined),
                label: const Text('WhatsApp et réseaux'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => context.push('/admin/statistiques'),
                icon: const Icon(Icons.bar_chart),
                label: const Text('Statistiques'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => context.push('/admin/finance'),
                icon: const Icon(Icons.account_balance_outlined),
                label: const Text('Finances et commissions'),
              ),
              const SizedBox(height: 8),
              if (data.isOwner) ...[
                FilledButton.icon(
                  onPressed: () => context.push('/admin/retraits-vendeurs'),
                  icon: const Icon(Icons.payments_outlined),
                  label: const Text('Retraits des vendeurs'),
                ),
                const SizedBox(height: 8),
              ],
              FilledButton.icon(
                onPressed: () => context.push('/admin/coupons'),
                icon: const Icon(Icons.local_offer_outlined),
                label: const Text('Coupons plateforme'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () => context.push('/admin/livraisons'),
                icon: const Icon(Icons.delivery_dining_outlined),
                label: const Text('Affecter les livreurs'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: _sendPushTest,
                icon: const Icon(Icons.notifications_active_outlined),
                label: const Text('Tester une notification push'),
              ),
              const SizedBox(height: 12),
              const Text(
                'Les changements de compte, produit, livraison, remboursement, finance et associés passent par les RPC d’administration protégées.',
              ),
            ],
          );
        },
      ),
    );
  }
}

class _AdminSnapshot {
  const _AdminSnapshot({
    required this.metrics,
    required this.modules,
    this.isOwner = false,
  });

  final Map<String, dynamic> metrics;
  final List<Map<String, dynamic>> modules;

  /// Le propriétaire de la plateforme (rôle « Propriétaire »).
  final bool isOwner;
}

class _Metric extends StatelessWidget {
  const _Metric(this.label, this.value, {this.color});

  final String label;
  final dynamic value;

  /// Fond pâle (rouge, jaune ou vert) ; texte foncé dessus.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 150,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: color ?? Theme.of(context).colorScheme.surfaceContainerHighest,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label),
          const SizedBox(height: 4),
          Text(
            value?.toString() ?? '0',
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ],
      ),
    );
  }
}
