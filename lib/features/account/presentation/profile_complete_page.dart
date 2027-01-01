import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/format/error_text.dart';
import '../../../core/providers/repository_providers.dart';
import '../../../core/routing/route_access.dart';
import '../../../core/theme/app_colors.dart';
import '../../auth/presentation/customer_details.dart';
import '../../geo/geo_repository.dart';

/// « Complétez votre profil » : après la première connexion (téléphone, ou
/// compte créé avant), demande le prénom, le nom et l'adresse s'ils manquent.
class ProfileCompletePage extends ConsumerStatefulWidget {
  const ProfileCompletePage({super.key, this.returnTo});

  /// Page à ouvrir ensuite (sinon l'accueil).
  final String? returnTo;

  @override
  ConsumerState<ProfileCompletePage> createState() =>
      _ProfileCompletePageState();
}

class _ProfileCompletePageState extends ConsumerState<ProfileCompletePage> {
  final _first = TextEditingController();
  final _last = TextEditingController();
  final _phone = TextEditingController();
  final _line = TextEditingController();
  GeoSelection? _geo;
  bool _loading = true;
  bool _busy = false;
  bool _hasAddress = false;
  // Lecture impossible (réseau lent ou coupé) : on ne sait pas si une
  // adresse existe déjà, donc pas de formulaire (pas de doublon possible).
  bool _loadFailed = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _first.dispose();
    _last.dispose();
    _phone.dispose();
    _line.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final client = ref.read(supabaseProvider);
    final user = client?.auth.currentUser;
    if (client == null || user == null) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    if (mounted && !_loading) {
      setState(() {
        _loading = true;
        _loadFailed = false;
      });
    }
    try {
      final row = await client
          .from('profiles')
          .select('first_name,last_name,phone')
          .eq('id', user.id)
          .maybeSingle()
          .timeout(profileCheckTimeout);
      final addresses = await client
          .from('delivery_addresses')
          .select('id')
          .eq('customer_id', user.id)
          .limit(1)
          .timeout(profileCheckTimeout);
      _first.text = row?['first_name']?.toString() ?? '';
      _last.text = row?['last_name']?.toString() ?? '';
      final phone = (row?['phone'] ?? user.phone ?? '').toString();
      _phone.text = phone.replaceFirst(RegExp(r'^\+?226'), '');
      _hasAddress = (addresses as List).isNotEmpty;
      _loadFailed = false;
    } catch (_) {
      _loadFailed = true;
    }
    if (mounted) setState(() => _loading = false);
  }

  void _leave() {
    context.go(sanitizeInternalLocation(widget.returnTo) ?? '/');
  }

  Future<void> _save() async {
    if (_loadFailed) return;
    final details = CustomerDetails(
      firstName: _first.text,
      lastName: _last.text,
      phone: _phone.text,
      addressLine: _line.text,
      geo: _geo,
    );
    final error = customerDetailsError(details, withAddress: !_hasAddress);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    final client = ref.read(supabaseProvider);
    final user = client?.auth.currentUser;
    if (client == null || user == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await client
          .from('profiles')
          .update({
            'first_name': details.firstName.trim(),
            'last_name': details.lastName.trim(),
          })
          .eq('id', user.id);
      if (!_hasAddress) {
        final geo = details.geo!;
        await ref
            .read(checkoutRepositoryProvider)
            ?.createAddress(
              label: 'Maison',
              recipientName: details.fullName,
              phone: details.normalizedPhone,
              addressLine: details.addressLine.trim(),
              city: geo.commune.name,
              region: geo.region.name,
              province: geo.province.name,
              sector: geo.sector?.name,
              isDefault: true,
            );
      }
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Profil enregistré.')));
      _leave();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Enregistrement impossible. ${friendlyError(e)}';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Complétez votre profil'),
        automaticallyImplyLeading: false,
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _loadFailed
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'Votre profil n’a pas pu être vérifié. Vérifiez votre connexion.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: _load,
                      child: const Text('Réessayer'),
                    ),
                    TextButton(
                      onPressed: _leave,
                      child: const Text('Plus tard'),
                    ),
                  ],
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Text(
                  _hasAddress
                      ? 'Votre nom aide les boutiques et les livreurs à vous reconnaître.'
                      : 'Votre nom et votre adresse servent à vous livrer.',
                  style: const TextStyle(color: AppColors.textMuted),
                ),
                const SizedBox(height: 16),
                CustomerDetailsFields(
                  firstName: _first,
                  lastName: _last,
                  phone: _phone,
                  addressLine: _line,
                  withAddress: !_hasAddress,
                  onGeoChanged: (g) => setState(() => _geo = g),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      _error!,
                      style: const TextStyle(color: AppColors.red),
                    ),
                  ),
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: _busy ? null : _save,
                  child: Text(_busy ? 'Enregistrement…' : 'Enregistrer'),
                ),
                TextButton(
                  onPressed: _busy ? null : _leave,
                  child: const Text('Plus tard'),
                ),
              ],
            ),
    );
  }
}
