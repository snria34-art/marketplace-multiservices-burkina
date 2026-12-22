import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/core/diagnostics/error_reporter.dart';

void main() {
  group('redactSensitive', () {
    test('masks e-mails, phone numbers and login tokens', () {
      const raw = 'PostgrestException: Key (email)=(awa.k@example.com) '
          'already exists; phone +226 70 12 34 56; '
          'jwt eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NSJ9.abcDEF123';
      final out = redactSensitive(raw);
      expect(out, isNot(contains('awa.k@example.com')));
      expect(out, isNot(contains('70 12 34 56')));
      expect(out, isNot(contains('eyJhbGciOiJIUzI1NiJ9')));
      expect(out, contains('[e-mail]'));
      expect(out, contains('[numéro]'));
      expect(out, contains('[jeton]'));
    });

    test('masks secrets carried in links', () {
      final out = redactSensitive(
          'https://site.test/recovery?code=987654&type=recovery&access_token=abc');
      expect(out, isNot(contains('987654')));
      expect(out, isNot(contains('access_token=abc')));
    });

    test('keeps ids, dates and stack positions readable', () {
      const raw = 'order 10000000-0000-4000-8000-000000000001 at 2026-12-19 '
          '(package:app/x.dart:340:7)';
      expect(redactSensitive(raw), raw);
    });
  });

  test('routeWithoutQuery drops parameters and anchors', () {
    expect(routeWithoutQuery('/recovery?code=123#access_token=x'), '/recovery');
    expect(routeWithoutQuery('/orders/abc'), '/orders/abc');
    expect(routeWithoutQuery(null), isNull);
  });

  test('errorSummary is redacted and short', () {
    final summary = errorSummary(Exception('mail a@b.co ${'x' * 400}'));
    expect(summary, isNot(contains('a@b.co')));
    expect(summary.length, lessThanOrEqualTo(300));
  });
}
