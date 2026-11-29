import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/catalog/data/demo_catalog.dart';

void main() {
  group('DemoCatalog', () {
    test('provides ten demo category groups and forty demo subcategories', () {
      expect(DemoCatalog.categoryTypes, hasLength(10));
      expect(DemoCatalog.categories, hasLength(40));
      expect(
        DemoCatalog.categories.every(
          (category) => category['id'].toString().startsWith('demo-category-'),
        ),
        isTrue,
      );
    });

    test('contains a fictional product for every commerce subcategory', () {
      expect(DemoCatalog.products, hasLength(40));
      expect(
        DemoCatalog.products.map((product) => product['category_slug']).toSet(),
        hasLength(40),
      );
      expect(
        DemoCatalog.products.every((product) => product['is_demo'] == true),
        isTrue,
      );
    });

    test('filters products by category and search query', () {
      final electronics = DemoCatalog.filter(categorySlug: 'telephones');
      expect(electronics, hasLength(1));
      expect(electronics.single['name'], contains('Smartphone'));

      final searched = DemoCatalog.filter(searchQuery: 'karité');
      expect(searched, hasLength(2));
    });

    test('supports pagination without duplicate items', () {
      final firstPage = DemoCatalog.filter(offset: 0, limit: 12);
      final secondPage = DemoCatalog.filter(offset: 12, limit: 12);
      expect(firstPage, hasLength(12));
      expect(secondPage, hasLength(12));
      expect(
        firstPage.map((product) => product['id']).toSet()
            .intersection(secondPage.map((product) => product['id']).toSet()),
        isEmpty,
      );
    });

    test('marks all examples with Burkina Faso CFA prices', () {
      expect(
        DemoCatalog.products.every(
          (product) =>
              product['price'] is int &&
              (product['price'] as int) > 0 &&
              (product['compare_at_price'] as int) >
                  (product['price'] as int),
        ),
        isTrue,
      );
    });
  });
}
