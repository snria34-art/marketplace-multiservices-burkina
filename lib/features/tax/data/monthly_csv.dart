/// Export CSV du rapport mensuel, pour le comptable et la déclaration
/// eSINTAX : séparateur « ; » (Excel en français), UTF-8 avec BOM, montants
/// en FCFA entiers, IFU en texte.
library;

const regimeLabels = <String, String>{
  'RNI': 'Réel normal (RNI)',
  'RSI': 'Réel simplifié (RSI)',
  'CME_DECLARATIF': 'CME déclaratif',
  'CME_FORFAIT': 'CME forfait',
  'CSE': 'CSE (élevage)',
  'RND': 'Non déterminé (RND)',
};

const ifuStatusLabels = <String, String>{
  'NONE': 'Sans IFU',
  'FORMAT_OK': 'À vérifier',
  'VERIFIED': 'Vérifié',
  'REJECTED': 'Refusé',
};

/// IFU : 8 chiffres + 1 lettre. Accepte « IFU : 00012345-a ».
String? normalizeIfu(String? raw) {
  if (raw == null) return null;
  var v = raw.trim().toUpperCase().replaceFirst(RegExp(r'^IFU\s*[:°N]*'), '');
  v = v.replaceAll(RegExp(r'[^0-9A-Z]'), '');
  return v.isEmpty ? null : v;
}

bool isValidIfu(String? raw) {
  final v = normalizeIfu(raw);
  return v != null && RegExp(r'^[0-9]{8}[A-Z]$').hasMatch(v);
}

String _cell(Object? v) {
  final s = v == null ? '' : '$v';
  if (s.contains(';') || s.contains('"') || s.contains('\n')) {
    return '"${s.replaceAll('"', '""')}"';
  }
  return s;
}

int _int(Object? v) => (num.tryParse('$v') ?? 0).round();

/// Contenu du fichier CSV (une ligne par vendeur + une ligne TOTAL).
String buildMonthlyCsv(Map<String, dynamic> report) {
  final rows = [
    for (final r in (report['rows'] as List? ?? const []))
      if (r is Map) Map<String, dynamic>.from(r)
  ];
  final company = report['company'] is Map ? Map<String, dynamic>.from(report['company'] as Map) : null;
  final b = StringBuffer('﻿');
  void line(List<Object?> cells) => b.writeln(cells.map(_cell).join(';'));
  line(['Rapport mensuel', report['month'], 'Taux TVA %', report['vat_rate'], 'Échéance eSINTAX', report['deadline']]);
  if (company != null) {
    line(['Plateforme', company['name'], 'IFU', company['ifu'], 'RCCM', company['rccm'], 'Régime', company['regime']]);
  }
  line([]);
  line([
    'Vendeur', 'IFU', 'Statut IFU', 'RCCM', 'Régime', 'Assujetti TVA', 'Commandes',
    'Ventes en ligne TTC', 'Ventes boutique TTC', 'dont espèces', 'dont Mobile Money',
    'Remboursements', 'Ventes nettes TTC', 'Montant HT', 'TVA', 'Commissions plateforme', 'Versements reçus',
  ]);
  for (final r in rows) {
    line([
      r['name'], r['ifu'], ifuStatusLabels[r['ifu_status']] ?? r['ifu_status'], r['rccm'],
      regimeLabels[r['regime']] ?? r['regime'] ?? '', r['vat_registered'] == true ? 'oui' : 'non',
      _int(r['orders']), _int(r['online_ttc']), _int(r['counter_ttc']), _int(r['counter_cash']),
      _int(r['counter_mobile']), _int(r['refunds']), _int(r['net_sales_ttc']), _int(r['ht']),
      _int(r['vat']), _int(r['commissions']), _int(r['payouts']),
    ]);
  }
  final t = report['totals'] is Map ? Map<String, dynamic>.from(report['totals'] as Map) : const <String, dynamic>{};
  line([
    'TOTAL', '', '', '', '', '', _int(t['orders']), _int(t['online_ttc']), _int(t['counter_ttc']), '', '',
    _int(t['refunds']), _int(t['net_sales_ttc']), '', _int(t['vat']), _int(t['commissions']), _int(t['payouts']),
  ]);
  if (company != null) {
    line([]);
    line(['TVA sur commissions (plateforme)', _int(t['commissions_vat'])]);
    line(['Frais de livraison encaissés', _int(t['delivery_fees'])]);
    final payments = report['payments'] is Map ? Map<String, dynamic>.from(report['payments'] as Map) : const {};
    for (final e in payments.entries) {
      line(['Encaissements ${e.key}', _int(e.value)]);
    }
  }
  line([]);
  line(['Chiffres préparés par l’application : à vérifier par votre comptable avant déclaration sur eSINTAX.']);
  return b.toString();
}
