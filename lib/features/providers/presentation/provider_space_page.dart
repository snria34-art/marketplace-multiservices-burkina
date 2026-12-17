import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/widgets/account_session_action_button.dart';
import '../data/provider_modules.dart';
import '../data/provider_repository.dart';

/// « Mon espace prestataire » : état du dossier et accès aux rubriques où
/// le prestataire publie ses offres.
class ProviderSpacePage extends ConsumerStatefulWidget {
  const ProviderSpacePage({super.key});

  @override
  ConsumerState<ProviderSpacePage> createState() => _ProviderSpacePageState();
}

class _ProviderSpacePageState extends ConsumerState<ProviderSpacePage> {
  late Future<Map<String, dynamic>> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<Map<String, dynamic>> _load() async {
    final repo = ref.read(providerRepositoryProvider);
    if (repo == null) throw StateError('Service indisponible.');
    return repo.myProvider();
  }

  Future<void> _refresh() async {
    setState(() => _future = _load());
    await _future;
  }

  Future<void> _open(String location) async {
    await context.push(location);
    if (mounted) await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Mon espace prestataire'),
        actions: const [AccountSessionActionButton()],
      ),
      body: FutureBuilder<Map<String, dynamic>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return _Message(
              icon: Icons.lock_outline,
              title: 'Connectez-vous pour accéder à votre espace prestataire.',
              action: FilledButton(
                onPressed: _refresh,
                child: const Text('Réessayer'),
              ),
            );
          }
          final data = snapshot.data ?? const {};
          return RefreshIndicator(
            onRefresh: _refresh,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: _content(context, data),
            ),
          );
        },
      ),
    );
  }

  List<Widget> _content(BuildContext context, Map<String, dynamic> data) {
    final provider = data['provider'] is Map
        ? Map<String, dynamic>.from(data['provider'] as Map)
        : null;
    final kyc = data['kyc_status']?.toString();
    final company = data['transport_company'] is Map
        ? Map<String, dynamic>.from(data['transport_company'] as Map)
        : null;
    final mechanic = data['mechanic'] is Map
        ? Map<String, dynamic>.from(data['mechanic'] as Map)
        : null;

    if (provider == null) {
      return [
        _Message(
          icon: Icons.storefront_outlined,
          title: 'Proposez vos services sur la marketplace',
          body: 'Hôtel, immobilier, location, beauté, formation, transport, '
              'mécanique… Envoyez une demande : notre équipe la vérifie, '
              'puis vous publiez vos offres ici.',
          action: FilledButton.icon(
            onPressed: () => _open('/provider/apply'),
            icon: const Icon(Icons.send_outlined),
            label: const Text('Devenir prestataire'),
          ),
        ),
      ];
    }

    final status = provider['verification_status']?.toString();
    final type = provider['provider_type']?.toString();
    final name = provider['display_name']?.toString() ?? '';
    final header = Card(
      child: ListTile(
        leading: const Icon(Icons.badge_outlined),
        title: Text(name),
        subtitle: Text(providerTypeLabels[type] ?? type ?? ''),
        trailing: _StatusChip(status: status),
      ),
    );

    if (status != 'VERIFIED') {
      return [
        header,
        const SizedBox(height: 12),
        if (status == 'REJECTED') ...[
          const Text(
            'Votre demande n’a pas été acceptée. Le motif vous a été envoyé '
            'dans vos notifications. Vous pouvez corriger et renvoyer votre demande.',
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: () => _open('/provider/apply'),
            icon: const Icon(Icons.refresh),
            label: const Text('Renvoyer ma demande'),
          ),
        ] else ...[
          const Text(
            'Votre demande est en cours de vérification. Vous pourrez publier '
            'vos offres dès qu’elle sera validée.',
          ),
          const SizedBox(height: 12),
          _KycCard(status: kyc, onOpen: () => _open('/identite')),
        ],
      ];
    }

    final main = <String>[
      ...providerModulesForType(type),
      if (mechanic?['verification_status'] == 'VERIFIED') 'MECHANIC_SERVICE',
    ];
    final others = providerGeneralModules.where((m) => !main.contains(m)).toList();
    final isDriver = const ['TAXI', 'MOTO_TAXI', 'VTC'].contains(type);
    final hasCompany = company?['verification_status'] == 'VERIFIED';

    return [
      header,
      const SizedBox(height: 16),
      if (isDriver)
        Card(
          color: Theme.of(context).colorScheme.primaryContainer,
          child: ListTile(
            leading: const Icon(Icons.local_taxi),
            title: const Text('Courses disponibles'),
            subtitle: const Text('Acceptez une course et suivez-la jusqu’à l’arrivée.'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _open('/provider/courses'),
          ),
        ),
      if (hasCompany) ...[
        Text('Compagnie ${company?['name'] ?? ''}',
            style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 4),
        const Text(
          'Dans l’ordre : vos gares, vos lignes, vos cars, puis vos départs. '
          'Les clients réservent sur les départs programmés.',
        ),
        const SizedBox(height: 8),
        for (final code in transportModules) _ModuleTile(code: code, onOpen: _open),
        const SizedBox(height: 16),
      ],
      if (main.isNotEmpty) ...[
        Text('Vos rubriques', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        for (final code in main) _ModuleTile(code: code, onOpen: _open),
      ],
      if (type == 'FREIGHT' || type == 'COURIER')
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Text(
            'Les demandes de fret et de colis arrivent par l’équipe : '
            'vous serez contacté pour chaque mission.',
          ),
        ),
      const SizedBox(height: 8),
      ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: const Text('Autres rubriques'),
        subtitle: const Text('Vous pouvez aussi publier dans ces rubriques.'),
        children: [
          for (final code in others) _ModuleTile(code: code, onOpen: _open),
        ],
      ),
    ];
  }
}

class _ModuleTile extends StatelessWidget {
  const _ModuleTile({required this.code, required this.onOpen});

  final String code;
  final Future<void> Function(String) onOpen;

  @override
  Widget build(BuildContext context) {
    final module = providerModules[code];
    if (module == null) return const SizedBox.shrink();
    return Card(
      child: ListTile(
        leading: Icon(module.icon),
        title: Text(module.label),
        subtitle: module.reviewed
            ? const Text('Vérifiée par l’équipe avant mise en ligne')
            : null,
        trailing: const Icon(Icons.chevron_right),
        onTap: () => onOpen('/provider/annonces/$code'),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.status});

  final String? status;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (status) {
      'VERIFIED' => ('Validé', Colors.green),
      'REJECTED' => ('Refusé', Colors.red),
      _ => ('En attente', Colors.orange),
    };
    return Chip(
      label: Text(label),
      labelStyle: TextStyle(color: color.shade800),
      backgroundColor: color.shade50,
      side: BorderSide(color: color.shade200),
    );
  }
}

class _KycCard extends StatelessWidget {
  const _KycCard({required this.status, required this.onOpen});

  final String? status;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final (text, done) = switch (status) {
      'APPROVED' => ('Votre identité est vérifiée.', true),
      'PENDING' => ('Votre pièce d’identité est en cours de vérification.', true),
      'REJECTED' => ('Votre pièce d’identité a été refusée. Envoyez-en une nouvelle.', false),
      _ => ('Envoyez votre pièce d’identité : elle est obligatoire pour être validé.', false),
    };
    return Card(
      child: ListTile(
        leading: Icon(done ? Icons.verified_user_outlined : Icons.badge_outlined),
        title: const Text('Vérification d’identité'),
        subtitle: Text(text),
        trailing: done ? null : const Icon(Icons.chevron_right),
        onTap: done ? null : onOpen,
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.title, this.body, this.action});

  final IconData icon;
  final String title;
  final String? body;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 52),
          const SizedBox(height: 12),
          Text(title,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium),
          if (body != null) ...[
            const SizedBox(height: 8),
            Text(body!, textAlign: TextAlign.center),
          ],
          if (action != null) ...[const SizedBox(height: 16), action!],
        ],
      ),
    );
  }
}
