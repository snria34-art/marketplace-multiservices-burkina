import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/security/personal_code.dart';

const staffRoleLabels = {
  'MANAGER': 'Gérant',
  'VENDEUR': 'Vendeur',
  'CAISSIER': 'Caissier',
  'PREPARATEUR': 'Préparateur',
  'LIVREUR': 'Livreur',
};

String _staffError(Object error) {
  final text = error is PostgrestException ? error.message : error.toString();
  const messages = {
    'staff_account_not_found':
        'Aucun compte avec ce numéro. La personne doit d’abord créer son compte.',
    'staff_already_attached': 'Cette personne est déjà agent d’un fournisseur.',
    'cannot_invite_self': 'Vous ne pouvez pas vous ajouter vous-même.',
    'phone_ambiguous': 'Plusieurs comptes ont ce numéro : contactez le support.',
    'invalid_phone': 'Numéro de téléphone invalide.',
    'invalid_close_time': 'Heure invalide.',
  };
  for (final e in messages.entries) {
    if (text.contains(e.key)) return e.value;
  }
  return personalCodeError(error);
}

/// Agents du fournisseur + règle de fin de journée (« descente »).
class SellerStaffPage extends ConsumerStatefulWidget {
  const SellerStaffPage({super.key});

  @override
  ConsumerState<SellerStaffPage> createState() => _SellerStaffPageState();
}

class _SellerStaffPageState extends ConsumerState<SellerStaffPage> {
  late Future<List<Map<String, dynamic>>> _staff = _loadStaff();
  Map<String, dynamic>? _policy;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _loadPolicy();
  }

  SupabaseClient? get _client => ref.read(supabaseProvider);

  Future<List<Map<String, dynamic>>> _loadStaff() async {
    final rows = await _client?.rpc('my_seller_staff');
    return (rows is List ? rows : const [])
        .map((r) => Map<String, dynamic>.from(r as Map))
        .toList();
  }

  Future<void> _loadPolicy() async {
    try {
      final raw = await _client?.rpc('get_my_work_policy');
      if (mounted && raw is Map) {
        setState(() => _policy = Map<String, dynamic>.from(raw));
      }
    } catch (_) {
      // La carte reste en lecture seule si le réglage ne se charge pas.
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  /// Toute modification passe par le code personnel du fournisseur.
  Future<void> _guarded(Future<void> Function() action, String success) async {
    if (_busy) return;
    final ok = await confirmWithPersonalCode(context, ref);
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) return;
      _toast(success);
      setState(() => _staff = _loadStaff());
    } catch (error) {
      _toast(_staffError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addAgent() async {
    final phone = TextEditingController();
    var role = 'VENDEUR';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Ajouter un agent'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: phone,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Numéro de téléphone de l’agent',
                  hintText: '+226 70 00 00 00',
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: role,
                decoration: const InputDecoration(labelText: 'Rôle'),
                items: [
                  for (final e in staffRoleLabels.entries)
                    DropdownMenuItem(value: e.key, child: Text(e.value)),
                ],
                onChanged: (v) => setDialogState(() => role = v ?? role),
              ),
              const SizedBox(height: 12),
              const Text(
                'L’agent recevra une invitation dans son App. Il créera '
                'ensuite son propre code personnel, à ne jamais partager.',
                style: TextStyle(fontSize: 13, color: Color(0xFF666666)),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Annuler'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Inviter'),
            ),
          ],
        ),
      ),
    );
    final number = phone.text.trim();
    phone.dispose();
    if (confirmed != true || number.isEmpty) return;
    await _guarded(
      () async => _client?.rpc('invite_seller_staff', params: {
        'p_phone': number,
        'p_role': role,
      }),
      'Invitation envoyée.',
    );
  }

  Future<void> _revoke(Map<String, dynamic> agent) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Retirer ${agent['display_name']} ?'),
        content: const Text('Son accès est coupé immédiatement.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Retirer'),
          ),
        ],
      ),
    );
    if (sure != true) return;
    await _guarded(
      () async => _client?.rpc('revoke_seller_staff', params: {'p_id': agent['id']}),
      'Agent retiré.',
    );
  }

  Future<void> _savePolicy(Map<String, dynamic> next) async {
    await _guarded(() async {
      final raw = await _client?.rpc('set_my_work_policy', params: {
        'p_auto_close': next['auto_close'] == true,
        'p_close_time': next['close_time'] ?? '18:00',
        'p_applies_to_owner': next['applies_to_owner'] == true,
      });
      if (mounted && raw is Map) {
        setState(() => _policy = Map<String, dynamic>.from(raw));
      }
    }, 'Réglage enregistré.');
  }

  Future<void> _pickTime() async {
    final current = (_policy?['close_time']?.toString() ?? '18:00').split(':');
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: int.tryParse(current.first) ?? 18,
        minute: int.tryParse(current.last) ?? 0,
      ),
      helpText: 'Heure de descente',
    );
    if (picked == null) return;
    final value =
        '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
    await _savePolicy({...?_policy, 'close_time': value});
  }

  String _time(Object? raw) {
    final d = DateTime.tryParse(raw?.toString() ?? '')?.toLocal();
    if (d == null) return '';
    return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final policy = _policy;
    return Scaffold(
      appBar: AppBar(title: const Text('Mes agents et horaires')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _busy ? null : _addAgent,
        icon: const Icon(Icons.person_add_alt_1),
        label: const Text('Ajouter un agent'),
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          final next = _loadStaff();
          setState(() => _staff = next);
          await Future.wait([next, _loadPolicy()]);
        },
        child: ListView(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
          children: [
            // ---- Fin de journée
            Card(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
                child: Column(
                  children: [
                    SwitchListTile(
                      title: const Text('Fermer l’App à l’heure de descente'),
                      subtitle: const Text(
                        'À l’heure choisie, l’App de vos agents se referme et '
                        'leur journée est clôturée jusqu’au lendemain.',
                      ),
                      value: policy?['auto_close'] == true,
                      onChanged: policy == null || _busy
                          ? null
                          : (v) => _savePolicy({...policy, 'auto_close': v}),
                    ),
                    ListTile(
                      enabled: policy?['auto_close'] == true && !_busy,
                      leading: const Icon(Icons.schedule),
                      title: const Text('Heure de descente'),
                      trailing: Text(
                        policy?['close_time']?.toString() ?? '18:00',
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                      ),
                      onTap: _pickTime,
                    ),
                    SwitchListTile(
                      title: const Text('M’appliquer aussi cette règle'),
                      value: policy?['applies_to_owner'] == true,
                      onChanged: policy == null ||
                              policy['auto_close'] != true ||
                              _busy
                          ? null
                          : (v) => _savePolicy({...policy, 'applies_to_owner': v}),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            const Padding(
              padding: EdgeInsets.fromLTRB(4, 4, 4, 8),
              child: Text('Agents', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            ),
            FutureBuilder<List<Map<String, dynamic>>>(
              future: _staff,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: CircularProgressIndicator()),
                  );
                }
                if (snapshot.hasError) {
                  return Text('Chargement impossible : ${_staffError(snapshot.error!)}');
                }
                final staff = snapshot.data ?? const [];
                if (staff.isEmpty) {
                  return const Card(
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: Text(
                        'Aucun agent pour le moment. Ajoutez vos vendeurs, '
                        'caissiers ou livreurs : chacun aura son propre code.',
                      ),
                    ),
                  );
                }
                return Card(
                  child: Column(
                    children: [
                      for (final a in staff)
                        ListTile(
                          leading: CircleAvatar(
                            child: Text(
                              (a['display_name']?.toString() ?? '?').characters.first,
                            ),
                          ),
                          title: Text(a['display_name']?.toString() ?? 'Agent'),
                          subtitle: Text([
                            staffRoleLabels[a['role_code']] ?? a['role_code'],
                            a['phone_hint'],
                            if (a['status'] == 'INVITED')
                              'invitation en attente'
                            else if (a['today_started_at'] == null)
                              'pas encore arrivé aujourd’hui'
                            else
                              'arrivé à ${_time(a['today_started_at'])}'
                                  '${a['today_ended_at'] != null ? ' · parti à ${_time(a['today_ended_at'])}' : ''}',
                          ].whereType<String>().join(' · ')),
                          trailing: IconButton(
                            tooltip: 'Retirer cet agent',
                            icon: const Icon(Icons.person_remove_outlined),
                            onPressed: _busy ? null : () => _revoke(a),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
