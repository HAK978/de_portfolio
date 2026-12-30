// The filters Inventory and Storage share.

import 'package:de_portfolio/models/cs2_item.dart';
import 'package:de_portfolio/providers/list_filters.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

void main() {
  final items = [
    item('b (Factory New)', price: 10, csfloat: 5, change24h: 1),
    item('a (Field-Tested)', type: 'Knife', price: 100, csfloat: 90, quantity: 3, change24h: -2),
    item('c', type: 'Container', price: 1),
    item('d', price: 0, csfloat: 4, change24h: 9),
  ];
  String names(ListFilters filters) => filters.apply(items).map((CS2Item i) => i.name).join();

  test('sorts every way, with unknown prices last', () {
    expect({for (final sort in SortOption.values) sort.name: names(ListFilters(sort: sort))}, {
      'priceDesc': 'abcd',
      'priceAsc': 'dcba',
      'csfloatDesc': 'abdc',
      'csfloatAsc': 'dbac',
      'buffDesc': anything,
      'buffAsc': anything,
      'savingsDesc': startsWith('ba'), // 50% off, 10% off
      'savingsRevDesc': startsWith('d'),
      'nameAsc': 'abcd',
      'quantityDesc': startsWith('a'),
      'changeDesc': 'dbca',
    });
  });

  test('each filter narrows the list, and they combine', () {
    expect(names(const ListFilters(query: 'A')), 'a');
    expect(names(const ListFilters(types: {'Rifle', 'Knife'})), 'abd');
    expect(names(const ListFilters(wears: {'Factory New'})), 'b');
    expect(names(const ListFilters(priceRange: PriceRange.under50)), 'b'); // $10 counts as "$10 - $50"
    expect(names(const ListFilters(types: {'Rifle'}, wears: {'Field-Tested'})), '');
  });

  test('Clear All keeps the search and sorting, and the lists are independent', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final inventory = c.read(inventoryFiltersProvider.notifier)
      ..search('x')
      ..sortBy(SortOption.nameAsc)
      ..toggleWear('Factory New')
      ..setPriceRange(PriceRange.under1);
    expect(c.read(inventoryFiltersProvider).isActive, isTrue);
    expect(c.read(storageFiltersProvider).isActive, isFalse);
    inventory.clear();
    final after = c.read(inventoryFiltersProvider);
    expect((after.isActive, after.query, after.sort), (false, 'x', SortOption.nameAsc));
  });

  testWidgets('the sheet filters both lists', (tester) async {
    final app = TestApp(
      inventory: items,
      units: [unit('Cases', [item(fever, type: 'Container', price: 1), item(redline, price: 5)])],
    )..firestore.serverPrices = {};
    await app.open(tester);
    for (final (tab, before, after) in [('Inventory', '4 unique', '1 unique'), ('Storage', '2 unique', '1 unique')]) {
      await app.openTab(tester, tab);
      expect(find.textContaining(before), findsOneWidget);
      await tester.tap(find.byIcon(Icons.filter_list));
      await settle(tester);
      final container = find.widgetWithText(FilterChip, 'Container');
      await tester.ensureVisible(container);
      await tester.tap(container);
      await settle(tester);
      await tester.tapAt(const Offset(200, 60));
      await settle(tester);
      expect(find.textContaining(after), findsOneWidget);
      expect(tester.widget<Badge>(find.byType(Badge)).isLabelVisible, isTrue);
    }
  });
}
