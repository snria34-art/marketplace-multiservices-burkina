/// Paiement mobile (Orange Money, Moov Money, Wave) : modèles et règles
/// pures, sans réseau, pour les écrans et les tests.
library;

import 'package:material_ui/material_ui.dart';

/// Opérateurs proposés au Burkina.
enum MobileMoneyOperator {
  orange('ORANGE_MONEY', 'Orange Money', Color(0xFFFF7900), 'O'),
  moov('MOOV_MONEY', 'Moov Money', Color(0xFF0066B3), 'M'),
  wave('WAVE', 'Wave', Color(0xFF1DC8F2), 'W');

  const MobileMoneyOperator(this.code, this.label, this.color, this.initial);

  /// Code envoyé au serveur.
  final String code;
  final String label;
  final Color color;
  final String initial;

  static MobileMoneyOperator? fromCode(Object? raw) {
    final value = raw?.toString().trim().toUpperCase();
    for (final op in values) {
      if (op.code == value) return op;
    }
    return null;
  }
}

/// Comment le client valide : code tapé dans l'App (OTP), demande reçue sur
/// le téléphone (PUSH) ou page sécurisée du prestataire (REDIRECT).
enum MobileMoneyFlow { otp, push, redirect }

MobileMoneyFlow? flowFromCode(Object? raw) => switch (raw?.toString().toUpperCase()) {
      'OTP' => MobileMoneyFlow.otp,
      'PUSH' => MobileMoneyFlow.push,
      'REDIRECT' => MobileMoneyFlow.redirect,
      _ => null,
    };

/// Disponibilité d'un opérateur, renvoyée par le serveur.
class MobileMoneyOption {
  const MobileMoneyOption({required this.operator, required this.available, this.flow});

  final MobileMoneyOperator operator;
  final bool available;
  final MobileMoneyFlow? flow;
}

class MobileMoneyOptions {
  const MobileMoneyOptions({required this.testMode, required this.options});

  /// Aucun opérateur ouvert (situation actuelle tant que les comptes
  /// marchands ne sont pas branchés).
  static const closed = MobileMoneyOptions(testMode: false, options: []);

  final bool testMode;
  final List<MobileMoneyOption> options;

  bool get anyAvailable => options.any((o) => o.available);

  MobileMoneyOption? of(MobileMoneyOperator op) {
    for (final o in options) {
      if (o.operator == op) return o;
    }
    return null;
  }

  bool isAvailable(MobileMoneyOperator op) => of(op)?.available ?? false;

  factory MobileMoneyOptions.fromJson(Object? raw) {
    if (raw is! Map) return closed;
    final list = <MobileMoneyOption>[];
    final ops = raw['operators'];
    if (ops is List) {
      for (final item in ops) {
        if (item is! Map) continue;
        final op = MobileMoneyOperator.fromCode(item['code']);
        if (op == null) continue;
        list.add(MobileMoneyOption(
          operator: op,
          available: item['available'] == true,
          flow: flowFromCode(item['flow']),
        ));
      }
    }
    return MobileMoneyOptions(testMode: raw['test_mode'] == true, options: list);
  }
}

/// Où en est le paiement d'une commande.
enum MobileMoneyStep {
  /// Rien de lancé, ou tentative refusée : le client peut (re)payer.
  ready,

  /// Tentative en cours chez l'opérateur.
  waiting,

  /// Argent reçu.
  paid,

  /// Commande annulée ou plus à payer.
  closed,
}

class MobileMoneyState {
  const MobileMoneyState({
    required this.orderId,
    required this.orderStatus,
    required this.amount,
    required this.paymentStatus,
    this.operator,
    this.flow,
    this.actionType,
    this.actionUrl,
    this.actionMessage,
    this.phoneHint,
    this.lastError,
    this.failedAttempts = 0,
    this.testMode = false,
  });

  final String orderId;
  final String orderStatus;
  final num amount;
  final String paymentStatus;
  final MobileMoneyOperator? operator;
  final MobileMoneyFlow? flow;
  final String? actionType;
  final String? actionUrl;
  final String? actionMessage;
  final String? phoneHint;
  final String? lastError;
  final int failedAttempts;
  final bool testMode;

  MobileMoneyStep get step {
    if (paymentStatus == 'SUCCEEDED') return MobileMoneyStep.paid;
    if (orderStatus != 'PENDING_PAYMENT') return MobileMoneyStep.closed;
    return paymentStatus == 'PROCESSING' ? MobileMoneyStep.waiting : MobileMoneyStep.ready;
  }

  factory MobileMoneyState.fromJson(Object? raw) {
    if (raw is! Map) throw const FormatException('Réponse de paiement invalide.');
    final action = raw['next_action'];
    return MobileMoneyState(
      orderId: '${raw['order_id'] ?? ''}',
      orderStatus: '${raw['order_status'] ?? ''}',
      amount: num.tryParse('${raw['amount']}') ?? 0,
      paymentStatus: '${raw['status'] ?? 'NONE'}',
      operator: MobileMoneyOperator.fromCode(raw['operator']),
      flow: flowFromCode(raw['flow']),
      actionType: action is Map ? action['type']?.toString() : null,
      actionUrl: action is Map ? action['url']?.toString() : null,
      actionMessage: action is Map ? action['message']?.toString() : null,
      phoneHint: raw['phone_hint']?.toString(),
      lastError: raw['last_error']?.toString(),
      failedAttempts: int.tryParse('${raw['failed_attempts']}') ?? 0,
      testMode: raw['test_mode'] == true,
    );
  }
}

/// Numéro burkinabè sur 8 chiffres (espaces, +226 ou 00226 acceptés), ou null.
/// Mêmes règles que le serveur.
String? normalizeBurkinaPhone(String? raw) {
  var digits = (raw ?? '').replaceAll(RegExp(r'[\s.\-()]'), '');
  if (digits.startsWith('+')) digits = digits.substring(1);
  if (digits.startsWith('00')) digits = digits.substring(2);
  if (digits.length == 11 && digits.startsWith('226')) digits = digits.substring(3);
  if (!RegExp(r'^[0567][0-9]{7}$').hasMatch(digits)) return null;
  return digits;
}

/// « 70 12 34 56 ».
String formatBurkinaPhone(String digits) {
  final b = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && i.isEven) b.write(' ');
    b.write(digits[i]);
  }
  return b.toString();
}

/// Code à composer chez Orange Money Burkina pour obtenir le code de paiement.
String orangeOtpUssd(num amount) => '*144*4*6*${amount.round()}#';

/// Phrase claire pour un refus de l'opérateur (raison renvoyée par le serveur).
String failureReasonText(String? reason) => switch (reason) {
      'insufficient_funds' => 'Solde insuffisant sur ce compte Mobile Money.',
      'refused_by_customer' => 'Le paiement a été refusé sur le téléphone.',
      'timeout' => 'Pas de réponse à temps : le paiement n’a pas été validé.',
      'otp_invalid' => 'Code incorrect ou expiré. Générez un nouveau code et réessayez.',
      'cancelled_by_customer' => 'Vous avez arrêté le paiement. Rien n’a été prélevé.',
      null || '' => 'Le paiement n’a pas abouti.',
      _ => 'L’opérateur a refusé le paiement. Réessayez ou choisissez un autre moyen.',
    };

/// Phrase claire pour une erreur renvoyée en lançant ou en suivant le paiement.
String mobileMoneyErrorText(Object error) {
  final raw = error.toString().toLowerCase();
  if (raw.contains('phone_invalid')) {
    return 'Numéro invalide : tapez les 8 chiffres de votre numéro Mobile Money.';
  }
  if (raw.contains('otp_required')) return 'Tapez le code reçu d’Orange Money.';
  if (raw.contains('otp_format_invalid')) return 'Le code doit contenir de 4 à 8 chiffres.';
  if (raw.contains('otp_invalid')) return failureReasonText('otp_invalid');
  if (raw.contains('insufficient_funds')) return failureReasonText('insufficient_funds');
  if (raw.contains('too_many_attempts')) {
    return 'Trop d’essais refusés. Choisissez un autre moyen ou payez à la livraison.';
  }
  if (raw.contains('operator_not_configured') || raw.contains('not_configured') || raw.contains('status: 503')) {
    return 'Ce moyen de paiement n’est pas encore ouvert. Pour l’instant, payez à la livraison.';
  }
  if (raw.contains('order_not_payable')) return 'Cette commande n’est plus à payer.';
  if (raw.contains('cannot_cancel_hosted_payment')) {
    return 'Le paiement est en cours sur la page sécurisée. S’il n’est pas fait, '
        'annulez la commande.';
  }
  if (raw.contains('socketexception') || raw.contains('failed host lookup') || raw.contains('clientexception')) {
    return 'Pas de connexion internet. Vérifiez votre réseau et réessayez.';
  }
  return 'Le paiement n’a pas pu être lancé. Réessayez dans un instant.';
}
