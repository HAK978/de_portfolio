// Filters compare their options with each item's own type and rarity, so an
// option spelled differently from Steam ("Mil-Spec", "Machine Gun") shows an
// empty list. Every option offered has to match something.

import 'package:de_portfolio/models/cs2_item.dart';
import 'package:de_portfolio/models/item_filters.dart';
import 'package:de_portfolio/providers/cs2_database_provider.dart';
import 'package:de_portfolio/providers/inventory_provider.dart';
import 'package:de_portfolio/providers/list_filters.dart';
import 'package:de_portfolio/screens/inventory/inventory_screen.dart';
import 'package:de_portfolio/screens/search/search_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

CS2Item item(String name, String type, String rarity, {bool isStatTrak = false}) => CS2Item(
      id: name,
      name: name,
      weaponType: type,
      skinName: '',
      wear: null,
      rarity: rarity,
      rarityColor: '#b0c3d9',
      isStatTrak: isStatTrak,
      currentPrice: 1,
      imageUrl: '',
      marketHashName: name,
    );

/// Types and rarities as Steam's inventory reports them.
final inventory = [
  item('AWP | Atheris', 'Sniper Rifle', 'Mil-Spec Grade'),
  item('M249 | Aztec', 'Machinegun', 'Mil-Spec Grade'),
  item('AK-47 | Redline', 'Rifle', 'Classified'),
  item('Fever Case', 'Container', 'Base Grade'),
  item('Sticker | Lucky 13', 'Sticker', 'High Grade'),
  item('Graffiti | Eco', 'Graffiti', 'Base Grade'),
];

class FakeCatalog extends Cs2DatabaseNotifier {
  @override
  Future<List<CS2Item>> build() async => [
        item('AK-47 | Redline', 'Rifles', 'Classified'),
        item('StatTrak™ AK-47 | Redline', 'Rifles', 'Classified', isStatTrak: true),
        item('Fever Case', 'Container', 'Base Grade'),
      ];
}

void main() {
  test('every type and rarity offered matches at least one of your items', () {
    final c = ProviderContainer(overrides: [mainInventoryProvider.overrideWithValue(inventory)]);
    addTearDown(c.dispose);

    final types = filterOptions(steamItemTypes, inventory.map((i) => i.weaponType), {});
    final rarities = filterOptions(steamRarities, inventory.map((i) => i.rarity), {});
    expect(types, ['Rifle', 'Sniper Rifle', 'Machinegun', 'Container', 'Sticker', 'Graffiti']);
    expect(rarities, ['Classified', 'Mil-Spec Grade', 'High Grade', 'Base Grade']);

    for (final type in types) {
      c.read(inventoryFiltersProvider.notifier).toggleType(type);
      expect(c.read(filteredInventoryProvider), isNotEmpty, reason: type);
      c.read(inventoryFiltersProvider.notifier).clear();
    }
    for (final rarity in rarities) {
      c.read(inventoryFiltersProvider.notifier).toggleRarity(rarity);
      expect(c.read(filteredInventoryProvider), isNotEmpty, reason: rarity);
      c.read(inventoryFiltersProvider.notifier).clear();
    }
  });

  test('a filter that is on stays visible, so it can be turned off', () {
    expect(filterOptions(steamItemTypes, ['Rifle'], {'Knife'}), ['Rifle', 'Knife']);
  });

  test('Top Movers offers the types you own', () {
    final c = ProviderContainer(overrides: [mainInventoryProvider.overrideWithValue(inventory)]);
    addTearDown(c.dispose);
    expect(c.read(moverCategoriesProvider), ['All', 'Rifle', 'Sniper Rifle', 'Machinegun', 'Container', 'Sticker', 'Graffiti']);
  });

  testWidgets('Search shows results for a Quality or Container filter on its own', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [cs2DatabaseProvider.overrideWith(FakeCatalog.new)],
      child: const MaterialApp(home: SearchScreen()),
    ));
    await tester.pumpAndSettle();
    final c = ProviderScope.containerOf(tester.element(find.byType(SearchScreen)));
    expect(find.text('StatTrak™ AK-47 | Redline'), findsNothing); // the start page

    c.read(searchQualityFilterProvider.notifier).toggle('StatTrak');
    await tester.pumpAndSettle();
    expect(find.text('StatTrak™ AK-47 | Redline'), findsOneWidget);
    expect(find.text('Fever Case'), findsNothing);

    c.read(searchQualityFilterProvider.notifier).clear();
    c.read(searchContainerTypeFilterProvider.notifier).toggle('Weapon Cases');
    await tester.pumpAndSettle();
    expect(find.text('Fever Case'), findsOneWidget);
  });
}
