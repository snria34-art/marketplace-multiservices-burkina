import 'package:flutter_test/flutter_test.dart';

import 'package:marketplace_multiservices_burkina/core/auth/auth_recovery_state.dart';

void main() {
  setUp(AuthRecoveryState.clear);

  tearDown(AuthRecoveryState.clear);

  test('recovery form is closed until a password recovery event arrives', () {
    expect(AuthRecoveryState.pending.value, isFalse);
  });

  test('password recovery event activates the recovery form', () {
    AuthRecoveryState.activate();

    expect(AuthRecoveryState.pending.value, isTrue);
  });

  test('recovery form closes after a password update completes', () {
    AuthRecoveryState.activate();
    AuthRecoveryState.clear();

    expect(AuthRecoveryState.pending.value, isFalse);
  });

  group('AuthRecoveryRedirect', () {
    test('opens the recovery form once when the recovery link arrives', () {
      final redirect = AuthRecoveryRedirect();
      expect(redirect.redirect(pending: false, path: '/'), isNull);
      expect(redirect.redirect(pending: true, path: '/'), '/auth/recovery');
      // The user may leave the form afterwards.
      expect(redirect.redirect(pending: true, path: '/'), isNull);
    });

    test('does nothing when already on the recovery form', () {
      final redirect = AuthRecoveryRedirect();
      expect(redirect.redirect(pending: true, path: '/auth/recovery'), isNull);
      expect(redirect.redirect(pending: true, path: '/'), isNull);
    });

    test('opens again for a new recovery link', () {
      final redirect = AuthRecoveryRedirect();
      expect(redirect.redirect(pending: true, path: '/'), '/auth/recovery');
      expect(redirect.redirect(pending: false, path: '/'), isNull);
      expect(redirect.redirect(pending: true, path: '/moi'), '/auth/recovery');
    });
  });
}
