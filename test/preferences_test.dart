// Sorting, the Top Movers settings and hidden amounts are remembered between
// launches, in one file.

import 'dart:convert';
import 'dart:io';

import 'package:de_portfolio/models/cs2_item.dart';
import 'package:de_portfolio/providers/inventory_provider.dart';
import 'package:de_portfolio/providers/list_filters.dart';
import 'package:de_portfolio/providers/preferences_provider.dart';
import 'package:de_portfolio/screens/search/search_screen.dart';
import 'package:de_portfolio/services/preferences.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late File file;

  setUp(() => file = File('${useTempFiles().path}/preferences.json'));

  /// The app as it is right after opening.
  Future<(ProviderContainer, Preferences)> launch() async {
    final preferences = await Preferences.load();
    final container = ProviderContainer(
      overrides: [preferencesProvider.overrideWithValue(preferences)],
    );
    addTearDown(container.dispose);
    return (container, preferences);
  }

  test('every choice is still there after closing the app', () async {
    final (first, preferences) = await launch();
    first.read(inventoryFiltersProvider.notifier).sortBy(SortOption.nameAsc);
    first.read(searchSortProvider.notifier).set(SearchSortOption.priceAsc);
    first.read(moversFilterProvider.notifier)
      ..setPeriod(PricePeriod.month)
      ..setMinPrice(12.5)
      ..setRankByDollar(true)
      ..setCategory('Knife');
    first.read(hideAmountsProvider.notifier).toggle();
    first.read(hideUnsellableProvider.notifier).set(true);
    await preferences.saved;

    final (second, _) = await launch();
    expect(second.read(inventoryFiltersProvider).sort, SortOption.nameAsc);
    expect(second.read(searchSortProvider), SearchSortOption.priceAsc);
    final movers = second.read(moversFilterProvider);
    expect(movers.period, PricePeriod.month);
    expect(movers.minPrice, 12.5);
    expect(movers.rankByDollar, isTrue);
    expect(movers.category, 'All'); // on purpose: it would hide most movers
    expect(second.read(hideAmountsProvider), isTrue);
    expect(second.read(hideUnsellableProvider), isTrue);
  });

  test('the first launch uses the defaults', () async {
    final (container, _) = await launch();
    expect(container.read(inventoryFiltersProvider).sort, SortOption.priceDesc);
    expect(container.read(moversFilterProvider).period, PricePeriod.day);
    expect(container.read(moversFilterProvider).minPrice, 1);
    expect(container.read(hideAmountsProvider), isFalse);
    expect(container.read(hideUnsellableProvider), isFalse);
  });

  test('dragging a slider ends with the last value saved', () async {
    final preferences = await Preferences.load();
    for (var i = 0; i <= 50; i++) {
      preferences.write('price', i / 2);
    }
    await preferences.saved;
    expect(jsonDecode(file.readAsStringSync()), {'price': 25.0});
  });

  test('a broken file or an unknown value gives the defaults, not a crash', () async {
    file.writeAsStringSync('{"inventorySort": ');
    expect((await launch()).$1.read(inventoryFiltersProvider).sort, SortOption.priceDesc);

    file.writeAsStringSync('{"inventorySort": "byMagic", "hideAmounts": "yes", "moversMinPrice": 3}');
    final (container, _) = await launch();
    expect(container.read(inventoryFiltersProvider).sort, SortOption.priceDesc);
    expect(container.read(hideAmountsProvider), isFalse);
    expect(container.read(moversFilterProvider).minPrice, 3);
  });
}
