import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/security/personal_code.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/format/error_text.dart';
import '../../../core/format/input_parse.dart';
import '../../../core/format/weight_text.dart';
import '../../../core/format/status_text.dart';

String _f(Object? v) {
  final s = (num.tryParse('$v') ?? 0).round().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(' ');
    b.write(s[i]);
  }
  return '$b F';
}

/// « · 500 g la part » pour un article vendu au kilo (catalogue de la caisse).
String _pieceWeight(Map p) {
  final g = int.tryParse('${p['weight_grams']}');
  return g == null || g <= 0 ? '' : ' · ${formatWeight(g)} la part';
}

const _errors = {
  'counter_forbidden': 'Votre rôle ne permet pas de vendre au comptoir.',
  'agent_day_not_open': 'Ouvrez d’abord votre journée avec votre code personnel.',
  'cash_session_not_open': 'Ouvrez la caisse pour encaisser en espèces.',
  'insufficient_stock': 'Stock insuffisant',
  'variant_required': 'Choisissez le conditionnement',
  'amount_received_too_low': 'Le montant reçu est inférieur au total.',
  'void_forbidden': 'Seul le gérant ou le propriétaire peut annuler.',
  'void_same_day_only': 'Seules les ventes du jour peuvent être annulées.',
  'cash_session_closed': 'La caisse de cette vente est déjà clôturée.',
  'void_reason_required': 'Indiquez le motif (5 caractères minimum).',
  'cash_difference_note_required': 'Il y a un écart : expliquez-le.',
  'personal_code_required': 'Code personnel requis.',
  'reason_required': 'Indiquez le motif (3 caractères minimum).',
  'invalid_amount': 'Montant invalide.',
};

String _message(Object e) {
  final t = e.toString();
  for (final x in _errors.entries) {
    if (t.contains(x.key)) {
      final hint = RegExp(r'hint: ([^,)]+)').firstMatch(t)?.group(1);
      return hint == null ? x.value : '${x.value} : $hint';
    }
  }
  return friendlyError(e);
}

/// Contenu d'une vente, toujours écrit de la même façon : deux envois du même
/// panier donnent le même texte, un panier modifié en donne un autre.
String counterSaleSignature(
  Iterable<({String productId, String? variantId, int qty})> lines,
  String method,
  num? received,
  String phone,
) {
  final parts = [for (final l in lines) '${l.productId}|${l.variantId ?? ''}|${l.qty}']..sort();
  return '${parts.join(';')}#$method#${received ?? ''}#${phone.trim()}';
}

/// Référence unique d'une tentative de vente, gardée tant que le panier ne
/// change pas : si le réseau coupe après l'envoi, le renvoi ne compte pas la
/// vente une seconde fois (le serveur rend le reçu déjà fait).
String newCounterSaleRef([Random? random]) {
  final r = random ?? Random();
  return 'caisse-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-'
      '${r.nextInt(1 << 30).toRadixString(36)}';
}

class _Line {
  _Line(this.productId, this.variantId, this.name, this.price, this.available,
      [this.weightGrams]);
  final String productId;
  final String? variantId;
  final String name;
  final num price;
  final int available;

  /// Poids d'une part pour un article vendu au kilo, sinon null.
  final int? weightGrams;
  int qty = 1;
  String get key => '$productId/${variantId ?? ''}';
}

/// Caisse : vente au comptoir, ventes du jour, ouverture et clôture.
class CounterPage extends ConsumerStatefulWidget {
  const CounterPage({super.key});

  @override
  ConsumerState<CounterPage> createState() => _CounterPageState();
}

class _CounterPageState extends ConsumerState<CounterPage> {
  Map<String, dynamic>? _ctx;
  Map<String, dynamic>? _session;
  String? _shopId;
  List<Map<String, dynamic>> _catalog = const [];
  List<Map<String, dynamic>> _today = const [];
  final Map<String, _Line> _cart = {};
  String _method = 'CASH';
  String _search = '';
  final _received = TextEditingController();
  final _phone = TextEditingController();
  Object? _error;
  bool _busy = false;
  String? _saleRef;
  String? _saleRefFor;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _received.dispose();
    _phone.dispose();
    super.dispose();
  }

  dynamic get _client => ref.read(supabaseProvider);

  Future<void> _reload() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    try {
      final ctx = await client.rpc('counter_context');
      final session = await client.rpc('my_cash_session');
      final ctxMap = ctx is Map ? Map<String, dynamic>.from(ctx) : <String, dynamic>{};
      final shops = (ctxMap['shops'] as List? ?? const []).whereType<Map>().toList();
      final sessionMap = session is Map ? Map<String, dynamic>.from(session) : null;
      final shopId = sessionMap?['shop_id']?.toString() ??
          _shopId ??
          (shops.isEmpty ? null : shops.first['id']?.toString());
      List<Map<String, dynamic>> catalog = const [];
      if (shopId != null) {
        final c = await client.rpc('counter_catalog', params: {'p_shop_id': shopId});
        catalog = [for (final p in (c is List ? c : const [])) if (p is Map) Map<String, dynamic>.from(p)];
      }
      final today = await client.rpc('counter_sales_today');
      if (!mounted) return;
      setState(() {
        _ctx = ctxMap;
        _session = sessionMap;
        _shopId = shopId;
        _catalog = catalog;
        _today = [for (final s in (today is List ? today : const [])) if (s is Map) Map<String, dynamic>.from(s)];
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _snack(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  num get _total => _cart.values.fold<num>(0, (a, l) => a + l.price * l.qty);

  Future<void> _addProduct(Map<String, dynamic> p) async {
    final variants = (p['variants'] as List? ?? const []).whereType<Map>().toList();
    Map? chosen;
    if (variants.isNotEmpty) {
      chosen = await showModalBottomSheet<Map>(
        context: context,
        showDragHandle: true,
        builder: (_) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final v in variants)
                ListTile(
                  enabled: (num.tryParse('${v['available']}') ?? 0) > 0,
                  title: Text('${v['name']}'),
                  subtitle: Text('${_f(v['price'])} · ${v['available']} dispo'),
                  onTap: () => Navigator.pop(context, v),
                ),
            ],
          ),
        ),
      );
      if (chosen == null) return;
    }
    final available = int.tryParse('${(chosen ?? p)['available']}') ?? 0;
    if (available <= 0) {
      _snack('Rupture de stock.');
      return;
    }
    final line = _Line(
      '${p['id']}',
      chosen?['id']?.toString(),
      chosen == null ? '${p['name']}' : '${p['name']} — ${chosen['name']}',
      num.tryParse('${(chosen ?? p)['price']}') ?? 0,
      available,
      chosen == null ? int.tryParse('${p['weight_grams']}') : null,
    );
    setState(() {
      final existing = _cart[line.key];
      if (existing != null) {
        if (existing.qty < existing.available) existing.qty++;
      } else {
        _cart[line.key] = line;
      }
    });
  }

  Future<void> _openSession() async {
    final float = TextEditingController(text: '0');
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Ouvrir la caisse'),
        content: TextField(
          controller: float,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'Fond de caisse (FCFA)'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Ouvrir')),
        ],
      ),
    );
    final amount = parseFcfa(float.text, allowZero: true);
    float.dispose();
    if (ok != true || _shopId == null) return;
    if (amount == null) {
      _snack('Fond de caisse invalide. Indiquez un montant en FCFA, ex. 10 000.');
      return;
    }
    try {
      await _client.rpc('open_cash_session', params: {'p_shop_id': _shopId, 'p_opening_float': amount});
      await _reload();
    } catch (e) {
      if (mounted) _snack(_message(e));
    }
  }

  /// Entrées (apport de monnaie) et sorties (dépense, retrait du patron)
  /// d'argent : elles sont comptées dans l'argent attendu à la clôture.
  Future<void> _movements() async {
    List<Map<String, dynamic>> items = const [];
    try {
      final r = await _client.rpc('my_cash_movements');
      items = [for (final m in (r is List ? r : const [])) if (m is Map) Map<String, dynamic>.from(m)];
    } catch (e) {
      if (mounted) _snack(_message(e));
      return;
    }
    if (!mounted) return;
    final kind = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(sheet).size.height * 0.7),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Entrées et sorties d’argent',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => Navigator.pop(sheet, 'OUT'),
                        icon: const Icon(Icons.remove_circle_outline, color: AppColors.danger),
                        label: const Text('Sortie'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => Navigator.pop(sheet, 'IN'),
                        icon: const Icon(Icons.add_circle_outline, color: AppColors.green),
                        label: const Text('Entrée'),
                      ),
                    ),
                  ],
                ),
              ),
              if (items.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('Aucun mouvement pour cette caisse.'),
                )
              else
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final m in items)
                        ListTile(
                          dense: true,
                          leading: Icon(
                            m['kind'] == 'IN' ? Icons.south_west : Icons.north_east,
                            color: m['kind'] == 'IN' ? AppColors.green : AppColors.danger,
                          ),
                          title: Text('${m['reason']}'),
                          trailing: Text(
                            '${m['kind'] == 'IN' ? '+' : '−'} ${_f(m['amount'])}',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (kind == null || !mounted) return;
    final amount = TextEditingController();
    final reason = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(kind == 'IN' ? 'Entrée d’argent' : 'Sortie d’argent'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: amount,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Montant (FCFA)'),
            ),
            TextField(
              controller: reason,
              decoration: InputDecoration(
                labelText: 'Motif',
                hintText: kind == 'IN' ? 'Ex. : apport de monnaie' : 'Ex. : achat de sachets, retrait patron',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Enregistrer')),
        ],
      ),
    );
    final a = parseFcfa(amount.text);
    final why = reason.text.trim();
    amount.dispose();
    reason.dispose();
    if (ok != true) return;
    if (a == null) {
      _snack('Montant invalide. Indiquez un montant en FCFA, ex. 2 500.');
      return;
    }
    try {
      await _client.rpc('record_cash_movement', params: {'p_kind': kind, 'p_amount': a, 'p_reason': why});
      _snack(kind == 'IN' ? 'Entrée enregistrée.' : 'Sortie enregistrée.');
      await _reload();
    } catch (e) {
      if (mounted) _snack(_message(e));
    }
  }

  Future<void> _closeSession() async {
    final s = _session;
    if (s == null) return;
    final counted = TextEditingController();
    final note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Clôturer la caisse'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Fond de caisse : ${_f(s['opening_float'])}'),
            Text('Ventes espèces : ${_f(s['cash_sales'])}'),
            Text('Mobile Money : ${_f(s['mobile_money_sales'])}'),
            if ((num.tryParse('${s['cash_in']}') ?? 0) > 0)
              Text('Entrées d’argent : + ${_f(s['cash_in'])}'),
            if ((num.tryParse('${s['cash_out']}') ?? 0) > 0)
              Text('Sorties d’argent : − ${_f(s['cash_out'])}'),
            Text('Attendu en caisse : ${_f(s['expected_cash'])}',
                style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            TextField(
              controller: counted,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Espèces comptées (FCFA)'),
            ),
            TextField(
              controller: note,
              decoration: const InputDecoration(labelText: 'Explication en cas d’écart'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Clôturer')),
        ],
      ),
    );
    final c = parseFcfa(counted.text, allowZero: true);
    final n = note.text.trim();
    counted.dispose();
    note.dispose();
    if (ok != true) return;
    if (c == null) {
      _snack('Saisissez le montant compté en FCFA, ex. 25 000.');
      return;
    }
    try {
      final r = await _client.rpc('close_cash_session', params: {'p_counted_cash': c, 'p_note': n});
      if (!mounted) return;
      final diff = num.tryParse('${(r as Map)['difference']}') ?? 0;
      _snack(diff == 0 ? 'Caisse clôturée sans écart.' : 'Caisse clôturée. Écart : ${_f(diff)}.');
      await _reload();
    } catch (e) {
      if (mounted) _snack(_message(e));
    }
  }

  Future<void> _checkout() async {
    if (_cart.isEmpty || _shopId == null) return;
    final received = parseOptionalFcfa(_received.text);
    if (_method == 'CASH' && received == -1) {
      _snack('Montant reçu invalide. Indiquez un montant en FCFA, ex. 5 000.');
      return;
    }
    final signature = counterSaleSignature(
      [for (final l in _cart.values) (productId: l.productId, variantId: l.variantId, qty: l.qty)],
      _method,
      _method == 'CASH' ? received : null,
      _phone.text,
    );
    if (_saleRef == null || _saleRefFor != signature) {
      _saleRef = newCounterSaleRef();
      _saleRefFor = signature;
    }
    setState(() => _busy = true);
    try {
      final r = await _client.rpc('record_counter_sale_once', params: {
        'p_shop_id': _shopId,
        'p_items': [
          for (final l in _cart.values)
            {'product_id': l.productId, 'variant_id': l.variantId, 'quantity': l.qty},
        ],
        'p_payment_method': _method,
        'p_amount_received': _method == 'CASH' ? received : null,
        'p_customer_phone': _phone.text.trim(),
        'p_client_ref': _saleRef,
      });
      _saleRef = null;
      _saleRefFor = null;
      if (!mounted) return;
      final receipt = Map<String, dynamic>.from(r as Map);
      if (receipt['already_recorded'] == true) {
        _snack('Cette vente était déjà enregistrée : voici son reçu.');
      }
      setState(() {
        _cart.clear();
        _received.clear();
        _phone.clear();
      });
      await _showReceipt(receipt);
      await _reload();
    } catch (e) {
      if (mounted) _snack(_message(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _receiptText(Map<String, dynamic> r) {
    final b = StringBuffer()
      ..writeln('${r['shop_name']}${r['shop_phone'] == null ? '' : ' • ${r['shop_phone']}'}')
      ..writeln('Reçu ${r['ref']} — ${DateTime.tryParse('${r['created_at']}')?.toLocal().toString().substring(0, 16) ?? ''}');
    for (final i in (r['items'] as List? ?? const []).whereType<Map>()) {
      b.writeln('${receiptLineLabel(i['quantity'], i['name'], i['weight_grams'])} : ${_f(i['total'])}');
    }
    b.writeln('TOTAL : ${_f(r['total'])}');
    if (r['payment_method'] == 'CASH') {
      b.writeln('Reçu : ${_f(r['amount_received'])} • Monnaie : ${_f(r['change_given'])}');
    } else {
      b.writeln('Payé par ${r['payment_method'] == 'MOBILE_MONEY' ? 'Mobile Money' : 'autre moyen'}');
    }
    b.writeln('Servi par ${r['sold_by'] ?? '—'}. Merci !');
    return b.toString();
  }

  Future<void> _showReceipt(Map<String, dynamic> r) async {
    final text = _receiptText(r);
    await showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Vente ${r['ref']}'),
        content: SingleChildScrollView(child: Text(text)),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: text));
              if (d.mounted) Navigator.pop(d);
              if (mounted) _snack('Reçu copié : collez-le dans WhatsApp ou un SMS.');
            },
            child: const Text('Copier le reçu'),
          ),
          FilledButton(onPressed: () => Navigator.pop(d), child: const Text('Terminé')),
        ],
      ),
    );
  }

  Future<void> _openSale(Map<String, dynamic> s) async {
    try {
      final r = await _client.rpc('counter_sale_receipt', params: {'p_sale_id': s['id']});
      if (!mounted) return;
      final receipt = Map<String, dynamic>.from(r as Map);
      final canVoid = _ctx?['can_void'] == true && receipt['status'] == 'COMPLETED';
      final action = await showDialog<String>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text('Vente ${receipt['ref']}${receipt['status'] == 'VOIDED' ? ' (annulée)' : ''}'),
          content: SingleChildScrollView(child: Text(_receiptText(receipt))),
          actions: [
            if (canVoid)
              TextButton(
                onPressed: () => Navigator.pop(d, 'void'),
                child: const Text('Annuler la vente', style: TextStyle(color: AppColors.danger)),
              ),
            TextButton(onPressed: () => Navigator.pop(d, 'copy'), child: const Text('Copier')),
            FilledButton(onPressed: () => Navigator.pop(d), child: const Text('Fermer')),
          ],
        ),
      );
      if (!mounted) return;
      if (action == 'copy') {
        await Clipboard.setData(ClipboardData(text: _receiptText(receipt)));
        if (mounted) _snack('Reçu copié.');
      } else if (action == 'void') {
        await _void(receipt);
      }
    } catch (e) {
      if (mounted) _snack(_message(e));
    }
  }

  Future<void> _void(Map<String, dynamic> receipt) async {
    final reason = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Annuler ${receipt['ref']} ?'),
        content: TextField(
          controller: reason,
          decoration: const InputDecoration(labelText: 'Motif (obligatoire)'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Retour')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Annuler la vente')),
        ],
      ),
    );
    final r = reason.text.trim();
    reason.dispose();
    if (ok != true || !mounted) return;
    final confirmed = await confirmWithPersonalCode(context, ref,
        reason: 'Annulation d’une vente : confirmez avec votre code.');
    if (!confirmed || !mounted) return;
    try {
      await _client.rpc('void_counter_sale', params: {'p_sale_id': receipt['id'], 'p_reason': r});
      if (!mounted) return;
      _snack('Vente annulée, stock remis.');
      await _reload();
    } catch (e) {
      if (mounted) _snack(_message(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final shops = (_ctx?['shops'] as List? ?? const []).whereType<Map>().toList();
    final session = _session;
    final filtered = _search.isEmpty
        ? _catalog
        : _catalog
            .where((p) => '${p['name']}'.toLowerCase().contains(_search.toLowerCase()))
            .toList();
    final change = (parseFcfa(_received.text, allowZero: true) ?? 0) - _total;
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Caisse'),
          actions: [
            if (_ctx?['can_report'] == true)
              IconButton(
                tooltip: 'Rapport équipe',
                onPressed: () => context.push('/caisse/rapport'),
                icon: const Icon(Icons.groups_outlined),
              ),
            if (_session != null)
              IconButton(
                tooltip: 'Entrées / sorties d’argent',
                onPressed: _movements,
                icon: const Icon(Icons.swap_vert),
              ),
            IconButton(onPressed: _reload, icon: const Icon(Icons.refresh)),
          ],
          bottom: const TabBar(tabs: [Tab(text: 'Vendre'), Tab(text: 'Ventes du jour')]),
        ),
        body: _error != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_message(_error!), textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                      OutlinedButton(onPressed: _reload, child: const Text('Réessayer')),
                    ],
                  ),
                ),
              )
            : _ctx == null
                ? const Center(child: CircularProgressIndicator())
                : TabBarView(
                    children: [
                      Column(
                        children: [
                          Material(
                            color: session == null ? AppColors.yellowSoft : AppColors.greenSoft,
                            child: ListTile(
                              leading: Icon(session == null ? Icons.lock_outline : Icons.point_of_sale),
                              title: Text(session == null
                                  ? 'Caisse fermée'
                                  : 'Caisse ouverte · ${session['shop_name']}'),
                              subtitle: Text(session == null
                                  ? 'Ouvrez-la pour encaisser en espèces.'
                                  : '${countText(session['sales_count'], 'vente(s)')} · espèces ${_f(session['cash_sales'])}'
                                      ' · attendu ${_f(session['expected_cash'])}'),
                              trailing: session == null
                                  ? FilledButton(onPressed: _openSession, child: const Text('Ouvrir'))
                                  : OutlinedButton(onPressed: _closeSession, child: const Text('Clôturer')),
                            ),
                          ),
                          if (session == null && shops.length > 1)
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 12),
                              child: DropdownButton<String>(
                                isExpanded: true,
                                value: _shopId,
                                items: [
                                  for (final s in shops)
                                    DropdownMenuItem(value: '${s['id']}', child: Text('${s['name']}')),
                                ],
                                onChanged: (v) {
                                  setState(() {
                                    _shopId = v;
                                    _cart.clear();
                                  });
                                  _reload();
                                },
                              ),
                            ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                            child: TextField(
                              decoration: const InputDecoration(
                                prefixIcon: Icon(Icons.search),
                                hintText: 'Chercher un produit',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                              onChanged: (v) => setState(() => _search = v.trim()),
                            ),
                          ),
                          Expanded(
                            child: ListView(
                              children: [
                                for (final p in filtered)
                                  ListTile(
                                    dense: true,
                                    title: Text('${p['name']}'),
                                    subtitle: Text(
                                      (p['variants'] as List? ?? const []).isEmpty
                                          ? '${_f(p['price'])}${_pieceWeight(p)} · ${p['available']} dispo'
                                          : countText((p['variants'] as List).length, 'conditionnement(s)'),
                                    ),
                                    trailing: const Icon(Icons.add_circle_outline),
                                    onTap: () => _addProduct(p),
                                  ),
                                if (filtered.isEmpty)
                                  const Padding(
                                    padding: EdgeInsets.all(24),
                                    child: Text('Aucun produit.', textAlign: TextAlign.center),
                                  ),
                              ],
                            ),
                          ),
                          if (_cart.isNotEmpty)
                            Container(
                              decoration: const BoxDecoration(
                                color: Colors.white,
                                border: Border(top: BorderSide(color: Color(0xFFDDDDDD))),
                              ),
                              padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
                              child: SafeArea(
                                top: false,
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    ConstrainedBox(
                                      constraints: const BoxConstraints(maxHeight: 150),
                                      child: ListView(
                                        shrinkWrap: true,
                                        children: [
                                          for (final l in _cart.values.toList())
                                            Row(
                                              children: [
                                                Expanded(child: Text(l.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
                                                IconButton(
                                                  visualDensity: VisualDensity.compact,
                                                  icon: const Icon(Icons.remove),
                                                  onPressed: () => setState(() {
                                                    if (l.qty > 1) {
                                                      l.qty--;
                                                    } else {
                                                      _cart.remove(l.key);
                                                    }
                                                  }),
                                                ),
                                                Text(l.weightGrams == null ? '${l.qty}' : formatWeight(l.qty * l.weightGrams!)),
                                                IconButton(
                                                  visualDensity: VisualDensity.compact,
                                                  icon: const Icon(Icons.add),
                                                  onPressed: l.qty < l.available
                                                      ? () => setState(() => l.qty++)
                                                      : null,
                                                ),
                                                SizedBox(width: 80, child: Text(_f(l.price * l.qty), textAlign: TextAlign.right)),
                                              ],
                                            ),
                                        ],
                                      ),
                                    ),
                                    Wrap(
                                      spacing: 6,
                                      children: [
                                        for (final m in const [('CASH', 'Espèces'), ('MOBILE_MONEY', 'Mobile Money'), ('OTHER', 'Autre')])
                                          ChoiceChip(
                                            label: Text(m.$2),
                                            selected: _method == m.$1,
                                            onSelected: (_) => setState(() => _method = m.$1),
                                          ),
                                      ],
                                    ),
                                    Row(
                                      children: [
                                        if (_method == 'CASH')
                                          Expanded(
                                            child: TextField(
                                              controller: _received,
                                              keyboardType: TextInputType.number,
                                              onChanged: (_) => setState(() {}),
                                              decoration: InputDecoration(
                                                isDense: true,
                                                labelText: 'Reçu du client',
                                                helperText: _received.text.isEmpty
                                                    ? null
                                                    : change < 0
                                                        ? 'Manque ${_f(-change)}'
                                                        : 'Monnaie à rendre : ${_f(change)}',
                                              ),
                                            ),
                                          ),
                                        if (_method == 'CASH') const SizedBox(width: 8),
                                        Expanded(
                                          child: TextField(
                                            controller: _phone,
                                            keyboardType: TextInputType.phone,
                                            decoration: const InputDecoration(
                                                isDense: true, labelText: 'Tél. client (facultatif)'),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 8),
                                    SizedBox(
                                      width: double.infinity,
                                      child: FilledButton(
                                        onPressed: _busy ? null : _checkout,
                                        child: Text(_busy ? 'Encaissement…' : 'Encaisser ${_f(_total)}'),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                      RefreshIndicator(
                        onRefresh: _reload,
                        child: ListView(
                          children: [
                            if (_today.isEmpty)
                              const Padding(
                                padding: EdgeInsets.all(24),
                                child: Text('Aucune vente aujourd’hui.', textAlign: TextAlign.center),
                              ),
                            for (final s in _today)
                              ListTile(
                                title: Text('${s['ref']} · ${_f(s['total'])}'),
                                subtitle: Text(
                                  '${countText(s['items_count'], 'article(s)')} · ${s['payment_method'] == 'CASH' ? 'Espèces' : s['payment_method'] == 'MOBILE_MONEY' ? 'Mobile Money' : 'Autre'}'
                                  ' · ${s['sold_by'] ?? ''}'
                                  ' · ${DateTime.tryParse('${s['created_at']}')?.toLocal().toString().substring(11, 16) ?? ''}',
                                ),
                                trailing: s['status'] == 'VOIDED'
                                    ? const Text('Annulée', style: TextStyle(color: AppColors.danger))
                                    : const Icon(Icons.receipt_long_outlined),
                                onTap: () => _openSale(s),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
      ),
    );
  }
}
