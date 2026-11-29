import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/repository_providers.dart';
import '../data/group_buy_repository.dart';

final groupBuyRepositoryProvider = Provider<GroupBuyRepository?>((ref) {
  final client = ref.watch(supabaseProvider);
  return client == null ? null : GroupBuyRepository(client);
});

class GroupBuyPage extends ConsumerStatefulWidget {
  const GroupBuyPage({super.key});

  @override
  ConsumerState<GroupBuyPage> createState() => _GroupBuyPageState();
}

class _GroupBuyPageState extends ConsumerState<GroupBuyPage> {
  late Future<List<Map<String, dynamic>>> _future;
  RealtimeChannel? _channel;

  @override
  void initState() {
    super.initState();
    _future = _load();
    _subscribeToCampaignChanges();
  }

  void _subscribeToCampaignChanges() {
    final client = ref.read(supabaseProvider);
    if (client == null) return;

    try {
      _channel = client
          .channel('group-buy-discovery')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'group_buys',
            callback: (_) {
              if (mounted) setState(() => _future = _load());
            },
          )
          .subscribe();
    } catch (_) {
      // Pull-to-refresh remains available if Realtime is unavailable.
    }
  }

  Future<void> _removeChannelSafely(
    SupabaseClient client,
    RealtimeChannel channel,
  ) async {
    try {
      await client.removeChannel(channel);
    } catch (_) {
      // Best-effort cleanup as the discovery screen closes.
    }
  }

  @override
  void dispose() {
    final client = ref.read(supabaseProvider);
    final channel = _channel;
    _channel = null;
    if (client != null && channel != null) {
      unawaited(_removeChannelSafely(client, channel));
    }
    super.dispose();
  }

  Future<List<Map<String, dynamic>>> _load() {
    return ref.read(groupBuyRepositoryProvider)?.active() ??
        Future.value(const []);
  }

  String _deadlineLabel(Map<String, dynamic> group) {
    final value = DateTime.tryParse(
      group['group_deadline_at']?.toString() ?? '',
    );
    if (value == null) return '48 h à partir du premier achat confirmé';
    final remaining = value.difference(DateTime.now());
    if (remaining.isNegative) return 'Délai arrivé à échéance';
    return 'Fin dans ${remaining.inHours} h ${remaining.inMinutes.remainder(60)} min';
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = ref.watch(supabaseProvider)?.auth.currentUser != null;

    return Scaffold(
      appBar: AppBar(title: const Text('Achats groupés')),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(20),
                child: Text('Les offres groupées ne sont pas disponibles.'),
              ),
            );
          }

          final groups = snapshot.data ?? const <Map<String, dynamic>>[];
          if (groups.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Aucun regroupement ouvert pour le moment. Revenez consulter les offres des boutiques.',
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }

          return RefreshIndicator(
            onRefresh: () async {
              setState(() => _future = _load());
              await _future;
            },
            child: ListView.separated(
              padding: const EdgeInsets.all(12),
              itemCount: groups.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final group = groups[index];
                final buyers = int.tryParse(
                      group['paid_buyers']?.toString() ?? '',
                    ) ??
                    0;
                final minimum = int.tryParse(
                      group['minimum_buyers']?.toString() ?? '',
                    ) ??
                    4;
                final price = num.tryParse(
                      group['group_price']?.toString() ?? '',
                    ) ??
                    0;
                final productId = group['product_id']?.toString() ?? '';
                final activityRaw = group['activity'];
                final activity = activityRaw is List
                    ? activityRaw
                        .whereType<Map>()
                        .map((row) => Map<String, dynamic>.from(row))
                        .toList()
                    : const <Map<String, dynamic>>[];
                final completed = buyers >= minimum ||
                    group['status']?.toString() == 'SUCCESS';

                return Card(
                  clipBehavior: Clip.antiAlias,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          group['product_name']?.toString() ?? 'Produit',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Text(
                              '${price.toStringAsFixed(0)} XOF',
                              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                                    color: Theme.of(context).colorScheme.primary,
                                    fontWeight: FontWeight.w800,
                                  ),
                            ),
                            const SizedBox(width: 8),
                            if (completed)
                              const Chip(
                                avatar: Icon(Icons.check_circle, size: 17),
                                label: Text('Regroupement réussi'),
                              )
                            else
                              const Chip(label: Text('Regroupement en cours')),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text('Achats confirmés : $buyers / $minimum'),
                            Text(
                              completed ? 'Minimum atteint' : 'Objectif : $minimum',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        LinearProgressIndicator(
                          value: minimum <= 0 ? 0 : (buyers / minimum).clamp(0, 1).toDouble(),
                          minHeight: 7,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          _deadlineLabel(group),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        if (activity.isNotEmpty) ...[
                          const Divider(height: 18),
                          const Text('Activité des acheteurs'),
                          for (final item in activity.take(3))
                            ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              leading: const CircleAvatar(
                                radius: 14,
                                child: Icon(Icons.person_outline, size: 16),
                              ),
                              title: Text(
                                item['label']?.toString() ?? 'Acheteur confirmé',
                              ),
                              subtitle: Text(item['paid_at']?.toString() ?? ''),
                            ),
                        ],
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton(
                            onPressed: productId.isEmpty
                                ? null
                                : () {
                                    if (!signedIn) {
                                      context.push('/auth');
                                    } else {
                                      context.push('/products/$productId');
                                    }
                                  },
                            child: const Text('Commander au prix groupé'),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}
