import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/core/routing/route_access_cache.dart';

void main() {
  const courier = RouteAccessFacts(profileActive: true, roles: {'COURIER'});

  group('accessRedirectFor', () {
    test('profil inactif : compte suspendu', () {
      expect(
        accessRedirectFor('/orders', const RouteAccessFacts(profileActive: false)),
        '/access-status?reason=account_inactive',
      );
    });

    test('livreur, vendeur, admin, modération', () {
      expect(accessRedirectFor('/courier', courier), isNull);
      expect(accessRedirectFor('/seller', courier),
          '/access-status?reason=seller_required');
      expect(
        accessRedirectFor(
          '/seller/shop',
          const RouteAccessFacts(profileActive: true, roles: {}, hasSellerProfile: true),
        ),
        isNull,
      );
      expect(
        accessRedirectFor(
          '/admin',
          const RouteAccessFacts(profileActive: true, isAdmin: false, roles: {'MODERATOR'}),
        ),
        '/access-status?reason=admin_required',
      );
      expect(
        accessRedirectFor(
          '/admin/reviews',
          const RouteAccessFacts(profileActive: true, isAdmin: false, roles: {'MODERATOR'}),
        ),
        isNull,
      );
    });
  });

  test('covers : seulement ce qui a été demandé', () {
    expect(courier.covers('/courier'), isTrue);
    expect(courier.covers('/orders'), isTrue);
    expect(courier.covers('/seller'), isFalse);
    expect(courier.covers('/admin'), isFalse);
  });

  group('RouteAccessCache', () {
    test('frais 2 minutes, secours ensuite, vidé à la déconnexion', () {
      var now = DateTime(2026, 12, 27, 10);
      final cache = RouteAccessCache(now: () => now);
      cache.store('u1', courier);
      expect(cache.fresh('u1'), same(courier));
      expect(cache.fresh('u2'), isNull);

      now = now.add(const Duration(minutes: 3));
      expect(cache.fresh('u1'), isNull);
      expect(cache.fallback('u1'), same(courier));

      cache.clear();
      expect(cache.fallback('u1'), isNull);
    });
  });
}
