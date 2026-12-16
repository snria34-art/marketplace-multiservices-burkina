/// Normalisation des numéros mobiles du Burkina Faso (+226) pour la
/// connexion par SMS (AUD-19).
///
/// Un numéro burkinabè compte 8 chiffres après l'indicatif. Les numéros
/// mobiles commencent par 5, 6 ou 7 (Orange, Moov, Telecel) ; les fixes
/// (2x) ne reçoivent pas de SMS et sont refusés.
class BurkinaPhoneNumber {
  const BurkinaPhoneNumber._(this.nationalNumber);

  static const countryCode = '226';

  /// Les 8 chiffres nationaux, sans indicatif.
  final String nationalNumber;

  /// Format E.164 attendu par Supabase Auth : `+22670123456`.
  String get e164 => '+$countryCode$nationalNumber';

  /// Format lisible : `+226 70 12 34 56`.
  String get display {
    final n = nationalNumber;
    return '+$countryCode ${n.substring(0, 2)} ${n.substring(2, 4)} '
        '${n.substring(4, 6)} ${n.substring(6, 8)}';
  }

  /// Retourne `null` si la saisie n'est pas un mobile burkinabè valide.
  ///
  /// Accepte : `70123456`, `70 12 34 56`, `+226 70 12 34 56`,
  /// `0022670123456`, `226-70-12-34-56`.
  static BurkinaPhoneNumber? tryParse(String? input) {
    if (input == null) return null;
    var digits = input.replaceAll(RegExp(r'[\s\-\.\(\)]'), '');
    if (digits.startsWith('+')) {
      digits = digits.substring(1);
    } else if (digits.startsWith('00')) {
      digits = digits.substring(2);
    }
    if (!RegExp(r'^\d+$').hasMatch(digits)) return null;

    if (digits.length == 11 && digits.startsWith(countryCode)) {
      digits = digits.substring(3);
    }
    if (digits.length != 8) return null;
    if (!'567'.contains(digits[0])) return null;
    return BurkinaPhoneNumber._(digits);
  }
}

/// Un code SMS Supabase compte 6 chiffres.
bool isValidSmsCode(String? code) =>
    code != null && RegExp(r'^\d{6}$').hasMatch(code.trim());

/// Traduit les erreurs Auth courantes en message utilisateur, sans exposer
/// de détail technique.
String describePhoneAuthError(Object error) {
  final text = error.toString().toLowerCase();
  if (text.contains('phone') && (text.contains('provider') || text.contains('disabled') || text.contains('unsupported'))) {
    return 'La connexion par SMS n\'est pas encore activée sur la plateforme. '
        'Utilisez l\'email pour le moment.';
  }
  if (text.contains('expired') || (text.contains('invalid') && (text.contains('otp') || text.contains('token')))) {
    return 'Code incorrect ou expiré. Demandez un nouveau code.';
  }
  if (text.contains('rate') || text.contains('too many') || text.contains('429')) {
    return 'Trop de tentatives. Patientez quelques minutes avant de réessayer.';
  }
  return 'Échec de la connexion par SMS. Réessayez.';
}
