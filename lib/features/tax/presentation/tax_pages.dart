import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/providers/repository_providers.dart';
import '../data/monthly_csv.dart';

String _fcfa(Object? v) {
  final s = (num.tryParse('$v') ?? 0).round().toString();
  final neg = s.startsWith('-');
  final d = neg ? s.substring(1) : s;
  final b = StringBuffer();
  for (var i = 0; i < d.length; i++) {
    if (i > 0 && (d.length - i) % 3 == 0) b.write(' ');
    b.write(d[i]);
  }
  return '${neg ? '-' : ''}$b FCFA';
}

const _months = [
  'janvier', 'février', 'mars', 'avril', 'mai', 'juin',
  'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre',
];

String monthLabel(DateTime m) => '${_months[m.month - 1]} ${m.year}';

const _errors = {
  'invalid_ifu': 'IFU invalide : 8 chiffres suivis d’une lettre (ex. 00012345A).',
  'ifu_taken': 'Cet IFU est déjà utilisé par un autre vendeur.',
  'invalid_regime': 'Régime fiscal invalide.',
  'seller_required': 'Réservé au propriétaire de la boutique.',
  'invalid_company_email': 'E-mail de contact invalide.',
  'invalid_dpo_email': 'E-mail du délégué aux données invalide.',
  'invalid_company_phone': 'Téléphone de contact invalide.',
  'invalid_vat_rate': 'Taux de TVA invalide (entre 0 et 50 %).',
};

String _error(Object e) {
  final t = e.toString();
  for (final x in _errors.entries) {
    if (t.contains(x.key)) return x.value;
  }
  return 'Erreur : $t';
}

// ---------------------------------------------------------------------------
// Vendeur → Informations fiscales (IFU)
// ---------------------------------------------------------------------------
class SellerTaxInfoPage extends ConsumerStatefulWidget {
  const SellerTaxInfoPage({super.key});

  @override
  ConsumerState<SellerTaxInfoPage> createState() => _SellerTaxInfoPageState();
}

class _SellerTaxInfoPageState extends ConsumerState<SellerTaxInfoPage> {
  final _ifu = TextEditingController();
  final _rccm = TextEditingController();
  final _office = TextEditingController();
  String? _regime;
  bool _vat = false;
  String _status = 'NONE';
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _ifu.dispose();
    _rccm.dispose();
    _office.dispose();
    super.dispose();
  }

  void _apply(Object? r) {
    if (r is! Map) return;
    _ifu.text = r['ifu']?.toString() ?? '';
    _rccm.text = r['rccm']?.toString() ?? '';
    _office.text = r['tax_office']?.toString() ?? '';
    _regime = r['tax_regime']?.toString();
    _vat = r['vat_registered'] == true;
    _status = r['ifu_status']?.toString() ?? 'NONE';
  }

  Future<void> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    try {
      final r = await client.rpc('my_tax_info');
      if (!mounted) return;
      setState(() {
        _apply(r);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_error(e))));
    }
  }

  Future<void> _save() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    final messenger = ScaffoldMessenger.of(context);
    if (_ifu.text.trim().isNotEmpty && !isValidIfu(_ifu.text)) {
      messenger.showSnackBar(SnackBar(content: Text(_errors['invalid_ifu']!)));
      return;
    }
    setState(() => _saving = true);
    try {
      final r = await client.rpc('seller_set_tax_info', params: {
        'p_ifu': _ifu.text,
        'p_rccm': _rccm.text,
        'p_regime': _regime,
        'p_vat_registered': _vat,
        'p_tax_office': _office.text,
      });
      if (!mounted) return;
      setState(() => _apply(r));
      messenger.showSnackBar(const SnackBar(content: Text('Informations fiscales enregistrées.')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(_error(e))));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final color = switch (_status) {
      'VERIFIED' => Colors.green,
      'REJECTED' => Colors.red,
      'FORMAT_OK' => Colors.orange,
      _ => Colors.grey,
    };
    return Scaffold(
      appBar: AppBar(title: const Text('Informations fiscales')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Row(
                  children: [
                    Icon(Icons.verified_outlined, color: color),
                    const SizedBox(width: 6),
                    Text('IFU : ${ifuStatusLabels[_status] ?? _status}',
                        style: TextStyle(color: color, fontWeight: FontWeight.w700)),
                  ],
                ),
                const SizedBox(height: 4),
                const Text(
                  'Votre IFU permet à la plateforme de préparer les chiffres du mois pour '
                  'les impôts (DGI) et pour votre comptable.',
                  style: TextStyle(color: Colors.black54),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _ifu,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(labelText: 'IFU', hintText: '8 chiffres + 1 lettre, ex. 00012345A'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _rccm,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(labelText: 'RCCM (facultatif)', hintText: 'BF-OUA-2024-B-…'),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String?>(
                  initialValue: _regime,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Régime d’imposition'),
                  items: [
                    const DropdownMenuItem<String?>(value: null, child: Text('Je ne sais pas')),
                    for (final e in regimeLabels.entries)
                      DropdownMenuItem<String?>(value: e.key, child: Text(e.value)),
                  ],
                  onChanged: (v) => setState(() => _regime = v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Assujetti à la TVA'),
                  subtitle: const Text('En général : régime du réel normal (RNI)'),
                  value: _vat,
                  onChanged: (v) => setState(() => _vat = v),
                ),
                TextField(
                  controller: _office,
                  decoration: const InputDecoration(
                      labelText: 'Service des impôts (facultatif)', hintText: 'DGE, DME Centre, CI Ouaga…'),
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: _saving ? null : _save,
                  icon: const Icon(Icons.save_outlined),
                  label: const Text('Enregistrer'),
                ),
              ],
            ),
    );
  }
}

// ---------------------------------------------------------------------------
// Rapport mensuel (admin : toute la plateforme ; vendeur : sa boutique)
// ---------------------------------------------------------------------------
class MonthlyReportPage extends ConsumerStatefulWidget {
  const MonthlyReportPage({super.key, required this.admin});

  final bool admin;

  @override
  ConsumerState<MonthlyReportPage> createState() => _MonthlyReportPageState();
}

class _MonthlyReportPageState extends ConsumerState<MonthlyReportPage> {
  late DateTime _month = () {
    final now = DateTime.now();
    // Au début du mois, on prépare surtout le mois précédent.
    return now.day <= 15 ? DateTime(now.year, now.month - 1) : DateTime(now.year, now.month);
  }();
  Map<String, dynamic> _report = const {};
  bool _loading = true;
  bool _exporting = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  String get _monthParam =>
      '${_month.year}-${_month.month.toString().padLeft(2, '0')}-01';

  Future<void> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    setState(() => _loading = true);
    try {
      final r = await client.rpc(widget.admin ? 'admin_monthly_report' : 'seller_monthly_report',
          params: {'p_month': _monthParam});
      if (!mounted) return;
      setState(() {
        _report = r is Map ? Map<String, dynamic>.from(r) : const {};
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_error(e))));
    }
  }

  Future<void> _export() async {
    final client = ref.read(supabaseProvider);
    if (client == null || _report.isEmpty) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _exporting = true);
    try {
      final csv = buildMonthlyCsv(_report);
      final stamp = DateTime.now().millisecondsSinceEpoch;
      String folder = 'admin';
      if (!widget.admin) {
        final rows = _report['rows'] as List? ?? const [];
        final sellerId = rows.isEmpty ? null : (rows.first as Map)['seller_id'];
        if (sellerId == null) {
          messenger.showSnackBar(const SnackBar(content: Text('Aucune vente ce mois-ci : rien à exporter.')));
          return;
        }
        folder = 'sellers/$sellerId';
      }
      final path = '$folder/rapport-${_report['month']}-$stamp.csv';
      final bucket = client.storage.from('reports');
      await bucket.uploadBinary(
        path,
        utf8.encode(csv),
        fileOptions: const FileOptions(contentType: 'text/csv', upsert: true),
      );
      final url = await bucket.createSignedUrl(path, 60 * 60);
      final opened = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
      if (!opened) {
        messenger.showSnackBar(const SnackBar(content: Text('Fichier créé, mais impossible de l’ouvrir.')));
      }
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Export impossible : $e')));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _verify(Map<String, dynamic> row, bool ok) async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await client.rpc('admin_verify_seller_ifu', params: {'p_seller_id': row['seller_id'], 'p_ok': ok});
      messenger.showSnackBar(SnackBar(content: Text(ok ? 'IFU vérifié.' : 'Vendeur prévenu de corriger son IFU.')));
      await _load();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(_error(e))));
    }
  }

  Future<void> _company() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    final current = await client.rpc('admin_company_info');
    final info = current is Map ? Map<String, dynamic>.from(current) : <String, dynamic>{};
    final fields = {
      'name': TextEditingController(text: info['name']?.toString() ?? ''),
      'legal_form': TextEditingController(text: info['legal_form']?.toString() ?? ''),
      'capital': TextEditingController(text: info['capital']?.toString() ?? ''),
      'ifu': TextEditingController(text: info['ifu']?.toString() ?? ''),
      'rccm': TextEditingController(text: info['rccm']?.toString() ?? ''),
      'regime': TextEditingController(text: info['regime']?.toString() ?? ''),
      'tax_office': TextEditingController(text: info['tax_office']?.toString() ?? ''),
      'address': TextEditingController(text: info['address']?.toString() ?? ''),
      'email': TextEditingController(text: info['email']?.toString() ?? ''),
      'phone': TextEditingController(text: info['phone']?.toString() ?? ''),
      'dpo_name': TextEditingController(text: info['dpo_name']?.toString() ?? ''),
      'dpo_email': TextEditingController(text: info['dpo_email']?.toString() ?? ''),
      'vat_rate': TextEditingController(text: '${info['vat_rate'] ?? 18}'),
    };
    const labels = {
      'name': 'Raison sociale',
      'legal_form': 'Forme juridique (SARL, SA, SAS…)',
      'capital': 'Capital (FCFA)',
      'ifu': 'IFU de la société',
      'rccm': 'RCCM',
      'regime': 'Régime (RNI, RSI…)',
      'tax_office': 'Service des impôts (DGE, DME…)',
      'address': 'Adresse exacte du siège',
      'email': 'E-mail de contact (affiché dans les CGU)',
      'phone': 'Téléphone de contact (affiché dans les CGU)',
      'dpo_name': 'Délégué à la protection des données',
      'dpo_email': 'E-mail du délégué aux données',
      'vat_rate': 'Taux de TVA (%)',
    };
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Informations de la société'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final e in fields.entries)
                TextField(
                  controller: e.value,
                  keyboardType: switch (e.key) {
                    'vat_rate' || 'capital' => TextInputType.number,
                    'email' || 'dpo_email' => TextInputType.emailAddress,
                    'phone' => TextInputType.phone,
                    _ => TextInputType.text,
                  },
                  decoration: InputDecoration(labelText: labels[e.key]),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Enregistrer')),
        ],
      ),
    );
    final values = {for (final e in fields.entries) e.key: e.value.text.trim()};
    for (final c in fields.values) {
      c.dispose();
    }
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await client.rpc('admin_set_company_info', params: {'p_info': values});
      messenger.showSnackBar(const SnackBar(content: Text('Informations enregistrées.')));
      await _load();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(_error(e))));
    }
  }

  Widget _stat(String label, Object? value, {Color? color}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          children: [
            Expanded(child: Text(label)),
            Text(_fcfa(value), style: TextStyle(fontWeight: FontWeight.w700, color: color)),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final totals = _report['totals'] is Map ? Map<String, dynamic>.from(_report['totals'] as Map) : const <String, dynamic>{};
    final rows = [
      for (final r in (_report['rows'] as List? ?? const []))
        if (r is Map) Map<String, dynamic>.from(r)
    ];
    final company = _report['company'] is Map ? Map<String, dynamic>.from(_report['company'] as Map) : null;
    final now = DateTime.now();
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.admin ? 'Rapport mensuel (impôts)' : 'Mon rapport du mois'),
        actions: [
          if (widget.admin)
            IconButton(tooltip: 'Informations de la société', onPressed: _company, icon: const Icon(Icons.business)),
        ],
      ),
      floatingActionButton: _report.isEmpty
          ? null
          : FloatingActionButton.extended(
              onPressed: _exporting ? null : _export,
              icon: _exporting
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.download),
              label: const Text('Exporter (Excel / CSV)'),
            ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 100),
          children: [
            SizedBox(
              height: 40,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (var i = 0; i < 12; i++)
                    Builder(builder: (_) {
                      final m = DateTime(now.year, now.month - i);
                      final selected = m.year == _month.year && m.month == _month.month;
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(monthLabel(m)),
                          selected: selected,
                          onSelected: (_) {
                            setState(() => _month = m);
                            _load();
                          },
                        ),
                      );
                    }),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Card(
              color: const Color(0xFFFFF8E1),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  'L’application ne déclare rien à votre place : elle prépare les chiffres de '
                  '${monthLabel(_month)} par IFU. Votre comptable les reporte sur eSINTAX '
                  '(TVA et retenues au plus tard le ${_report['deadline'] ?? '15 du mois suivant'}).',
                ),
              ),
            ),
            if (widget.admin && (company == null || company['ifu'] == null))
              Card(
                color: const Color(0xFFFFEBEE),
                child: ListTile(
                  leading: const Icon(Icons.warning_amber, color: Colors.red),
                  title: const Text('IFU de la société non renseigné'),
                  subtitle: const Text('Touchez pour ajouter raison sociale, IFU, RCCM, régime.'),
                  onTap: _company,
                ),
              ),
            if (_loading)
              const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
            else ...[
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Synthèse ${monthLabel(_month)}',
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 6),
                      Text('${totals['orders'] ?? 0} commande(s) payée(s) en ligne'),
                      _stat('Ventes en ligne TTC', totals['online_ttc']),
                      _stat('Ventes en boutique TTC', totals['counter_ttc']),
                      _stat('Remboursements', totals['refunds'], color: Colors.red),
                      _stat('Ventes nettes TTC', totals['net_sales_ttc']),
                      _stat('TVA (vendeurs assujettis, ${_report['vat_rate'] ?? 18} %)', totals['vat']),
                      _stat('Commissions de la plateforme', totals['commissions']),
                      if (widget.admin) _stat('TVA sur commissions', totals['commissions_vat']),
                      if (widget.admin) _stat('Frais de livraison', totals['delivery_fees']),
                      _stat('Versements aux vendeurs', totals['payouts']),
                      if (widget.admin && (totals['sellers_without_ifu'] ?? 0) != 0)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text('⚠ ${totals['sellers_without_ifu']} vendeur(s) sans IFU',
                              style: const TextStyle(color: Colors.red, fontWeight: FontWeight.w600)),
                        ),
                    ],
                  ),
                ),
              ),
              if (widget.admin && _report['payments'] is Map && (_report['payments'] as Map).isNotEmpty)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Encaissements par moyen de paiement',
                            style: TextStyle(fontWeight: FontWeight.w700)),
                        for (final e in (_report['payments'] as Map).entries) _stat('${e.key}', e.value),
                      ],
                    ),
                  ),
                ),
              if (rows.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('Aucune vente ce mois-ci.', textAlign: TextAlign.center),
                ),
              for (final r in rows)
                Card(
                  child: ExpansionTile(
                    title: Text('${r['name'] ?? 'Vendeur'}', style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text(
                      'IFU ${r['ifu'] ?? '—'} · ${ifuStatusLabels[r['ifu_status']] ?? ''} · '
                      '${_fcfa(r['net_sales_ttc'])}',
                    ),
                    childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    children: [
                      _stat('Ventes en ligne TTC (${r['orders']} cmd)', r['online_ttc']),
                      _stat('Ventes boutique TTC (${r['counter_count']})', r['counter_ttc']),
                      _stat('Remboursements', r['refunds'], color: Colors.red),
                      _stat('Montant HT', r['ht']),
                      _stat('TVA', r['vat']),
                      _stat('Commissions', r['commissions']),
                      _stat('Versements reçus', r['payouts']),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          '${regimeLabels[r['regime']] ?? 'Régime non renseigné'} · '
                          '${r['vat_registered'] == true ? 'assujetti TVA' : 'non assujetti TVA'}'
                          '${(r['rccm'] ?? '').toString().isEmpty ? '' : ' · RCCM ${r['rccm']}'}',
                          style: const TextStyle(color: Colors.black54),
                        ),
                      ),
                      if (widget.admin && r['ifu'] != null && r['ifu_status'] != 'VERIFIED')
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            TextButton(onPressed: () => _verify(r, false), child: const Text('IFU incorrect')),
                            FilledButton(onPressed: () => _verify(r, true), child: const Text('IFU vérifié')),
                          ],
                        ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
