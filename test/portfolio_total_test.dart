// The 24-hour change under the total, items kept in more than one place, and
// the total saved once a day for a value chart.

import 'dart:io';

import 'package:de_portfolio/models/cs2_item.dart';
import 'package:de_portfolio/models/storage_unit.dart';
import 'package:de_portfolio/providers/auth_provider.dart';
import 'package:de_portfolio/providers/inventory_provider.dart';
import 'package:de_portfolio/providers/portfolio_history_provider.dart';
import 'package:de_portfolio/providers/price_provider.dart';
import 'package:de_portfolio/providers/storage_provider.dart';
import 'package:de_portfolio/services/portfolio_history_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  ProviderContainer holding(List<CS2Item> inventory, [List<StorageUnit> units = const []]) {
    final container = ProviderContainer(overrides: [
      mainInventoryProvider.overrideWithValue(inventory),
      storageUnitsProvider.overrideWithValue(units),
    ]);
    addTearDown(container.dispose);
    return container;
  }

  group('the 24-hour change', () {
    test('adds up every copy, in the inventory and in storage units', () {
      final change = holding(
        [item(redline, price: 110, change24h: 10, quantity: 2)], // was 100 each
        [unit('Cases', [item(fever, price: 0.9, change24h: -10, quantity: 100)])], // was 1 each
      ).read(portfolioChangeProvider)!;
      expect(change.dollars, closeTo(2 * 10 - 100 * 0.1, 1e-9));
      expect(change.percent, closeTo(10 / 300 * 100, 1e-9)); // of yesterday's $300
    });

    test('counts items without a known change as unchanged', () {
      final change = holding([
        item(redline, price: 110, change24h: 10),
        item(fever, price: 100),
      ]).read(portfolioChangeProvider)!;
      expect(change.dollars, closeTo(10, 1e-9));
      expect(change.percent, closeTo(5, 1e-9));
    });

    test('is unknown, not 0, while no item has one', () {
      expect(holding([item(redline, price: 110)]).read(portfolioChangeProvider), isNull);
      expect(holding([]).read(portfolioChangeProvider), isNull);
    });
  });

  group('an item kept in several places', () {
    test('is one entry with every copy', () {
      final owned = holding(
        [item(fever, price: 1, quantity: 3).copyWith(copies: const [ItemCopy(0.3, pattern: 3)])],
        [
          unit('A', [item(fever, price: 1, quantity: 100, location: 'storage')]),
          unit('B', [
            item(fever, price: 1, quantity: 20, location: 'storage').copyWith(copies: const [ItemCopy(0.1, pattern: 1), ItemCopy(0.5)]),
            item(redline, price: 30, location: 'storage'),
          ]),
        ],
      ).read(ownedItemsProvider);

      expect(owned.map((i) => i.marketHashName), [fever, redline]);
      expect(owned.first.quantity, 123);
      expect(owned.first.location, 'inventory and storage');
      expect([for (final c in owned.first.copies) (c.float, c.pattern)], [(0.1, 1), (0.3, 3), (0.5, null)]);
      expect(owned.first.floatValue, 0.1);
      expect(owned.last.location, 'storage');
    });

    test('shows the newest price, and never a missing one', () {
      final older = item(fever, price: 1, change24h: 1, pricedAt: threePm);
      final newer = item(fever, price: 2, change24h: 2, pricedAt: sevenPm);
      for (final order in [[older, newer], [newer, older]]) {
        expect(mergeItems(order).single.currentPrice, 2);
        expect(mergeItems(order).single.priceChange24h, 2);
      }
      final unpriced = item(fever);
      final saved = item(fever, price: 5); // from a version that didn't save when
      for (final order in [[unpriced, saved], [saved, unpriced]]) {
        expect(mergeItems(order).single.currentPrice, 5);
      }
    });
  });

  group('the daily total', () {
    late Directory files;
    late PortfolioHistoryService history;

    setUp(() {
      files = useTempFiles();
      history = PortfolioHistoryService();
    });

    test('keeps the last one of each day', () async {
      final evening = DateTime(2026, 12, 22, 23, 59);
      await history.record(owner, (steam: 100, csfloat: 90, buff: null, inventory: null, items: 5), at: DateTime(2026, 12, 22, 8));
      // Saving again right away, before the first one has finished.
      history.record(owner, (steam: 110, csfloat: 95, buff: 92.111, inventory: null, items: 5), at: evening);
      await history.record(owner, (steam: 120.456, csfloat: 99, buff: null, inventory: null, items: 6), at: DateTime(2026, 12, 23, 0, 1));

      expect(await history.load(owner), {
        '2026-12-22': (steam: 110.0, csfloat: 95.0, buff: 92.11, inventory: null, items: 5),
        '2026-12-23': (steam: 120.46, csfloat: 99.0, buff: null, inventory: null, items: 6),
      });
      expect(await history.load('someone else'), isEmpty);
    });

    test('still reads days saved before 1.5.0, which have no Buff163 total', () async {
      File('${files.path}/portfolio_history_$owner.json')
          .writeAsStringSync('{"2026-12-22": {"steam": 5.5, "csfloat": 4, "items": 2}}');
      await history.record(owner, (steam: 6, csfloat: 5, buff: 4, inventory: 2.345, items: 2), at: DateTime(2026, 12, 30));
      expect(await history.load(owner), {
        '2026-12-22': (steam: 5.5, csfloat: 4.0, buff: null, inventory: null, items: 2),
        '2026-12-30': (steam: 6.0, csfloat: 5.0, buff: 4.0, inventory: 2.35, items: 2),
      });
    });

    test('never replaces history it could not read', () async {
      final file = File('${files.path}/portfolio_history_$owner.json')..writeAsStringSync('{"2026-12-01": oops');
      await history.record(owner, (steam: 1, csfloat: 1, buff: null, inventory: null, items: 1), at: threePm);
      expect(file.readAsStringSync(), '{"2026-12-01": oops');
    });

    test('is saved once the server prices are in, and after a fetch rather than during', () async {
      final recorded = <PortfolioTotal>[];
      final container = ProviderContainer(overrides: [
        authProvider.overrideWith(FakeAuth.new),
        firestoreServiceProvider.overrideWithValue(FakeFirestore()),
        steamApiServiceProvider.overrideWithValue(FakeSteam([item(redline, price: 20)])),
        storageProvider.overrideWith(() => FakeStorage([unit('Cases', [item(fever, price: 1, quantity: 10)])])),
        priceFetchProvider.overrideWith(_ManualFetch.new),
        portfolioHistoryServiceProvider.overrideWithValue(_FakeHistory(recorded)),
      ]);
      addTearDown(container.dispose);
      container.listen(portfolioRecorderProvider, (_, _) {});

      container.read(steamIdProvider.notifier).set(owner);
      await pumpEventQueue();
      expect(recorded, isEmpty, reason: 'the saved prices may be days old');

      (container.read(authProvider.notifier) as FakeAuth).signIn();
      await pumpEventQueue();
      expect(recorded.last, (steam: 40.0, csfloat: 38.0, buff: null, inventory: 30.0, items: 11)); // 30 + 10 × 1, 28 + 10 × 1

      final fetch = container.read(priceFetchProvider.notifier) as _ManualFetch;
      final before = recorded.length;
      fetch.isFetching = true;
      container.read(inventoryProvider.notifier).updatePrices({redline: 35}, persist: false);
      await pumpEventQueue();
      expect(recorded, hasLength(before));

      fetch.isFetching = false;
      await pumpEventQueue();
      expect(recorded.last.steam, 45);
    });
  });

  group('the backup of the daily totals', () {
    PortfolioTotal worth(double steam) => (steam: steam, csfloat: 1, buff: null, inventory: null, items: 1);

    test('brings back missing days, uploads missing ones, and keeps yours when they differ', () async {
      useTempFiles();
      final history = PortfolioHistoryService();
      await history.record(owner, worth(20), at: DateTime(2026, 12, 23));
      await history.record(owner, worth(30), at: DateTime(2026, 12, 24));
      final cloud = FakeFirestore()..dailyTotals.addAll({'2026-12-22': worth(10), '2026-12-23': worth(99)});
      final container = ProviderContainer(overrides: [
        authProvider.overrideWith(FakeAuth.new),
        firestoreServiceProvider.overrideWithValue(cloud),
        portfolioHistoryServiceProvider.overrideWithValue(history),
      ]);
      addTearDown(container.dispose);
      container.listen(historyBackupProvider, (_, _) {});
      container.read(steamIdProvider.notifier).set(owner);
      await pumpEventQueue();
      expect(cloud.dailyTotals, hasLength(2), reason: 'not signed in yet');

      (container.read(authProvider.notifier) as FakeAuth).signIn();
      await waitFor(() => cloud.dailyTotals.length == 3);
      expect(cloud.dailyTotals['2026-12-24']!.steam, 30);
      final days = await history.load(owner);
      expect({for (final e in days.entries) e.key: e.value.steam}, {'2026-12-22': 10, '2026-12-23': 20, '2026-12-24': 30});
      expect(days.keys.first, '2026-12-22'); // in order
    });

    test('never mixes in another account', () async {
      useTempFiles();
      final cloud = FakeFirestore()..dailyTotals['2026-12-22'] = worth(10);
      final container = ProviderContainer(overrides: [
        authProvider.overrideWith(FakeAuth.new), firestoreServiceProvider.overrideWithValue(cloud),
      ]);
      addTearDown(container.dispose);
      container.read(steamIdProvider.notifier).set('76561198000000002');
      (container.read(authProvider.notifier) as FakeAuth).signIn(); // as [owner]
      await container.read(historyBackupProvider.future);
      expect(await PortfolioHistoryService().load('76561198000000002'), isEmpty);
    });
  });
}

class _ManualFetch extends PriceFetchNotifier {
  set isFetching(bool value) => state = PriceFetchState(isFetching: value);
}

class _FakeHistory extends PortfolioHistoryService {
  _FakeHistory(this.recorded);
  final List<PortfolioTotal> recorded;
  @override
  Future<void> record(String steamId, PortfolioTotal total, {required DateTime at}) async {
    expect(steamId, owner);
    recorded.add(total);
  }
}
