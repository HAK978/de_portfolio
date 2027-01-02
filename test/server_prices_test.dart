// The server refreshes prices every 4 hours. These tests cover how they reach
// your items: whichever loads first, without replacing prices you fetched
// yourself, and without the phone fetching anything on its own.

import 'dart:convert';
import 'dart:io';

import 'package:de_portfolio/app.dart';
import 'package:de_portfolio/models/cs2_item.dart';
import 'package:de_portfolio/providers/auth_provider.dart';
import 'package:de_portfolio/providers/inventory_provider.dart';
import 'package:de_portfolio/providers/price_provider.dart';
import 'package:de_portfolio/providers/server_prices_provider.dart';
import 'package:de_portfolio/providers/storage_provider.dart';
import 'package:de_portfolio/services/firestore_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

ServerPrices prices(DateTime at, double redlinePrice) => ServerPrices(refreshedAt: at, byName: {
      redline: ServerPriceData(currentPrice: redlinePrice, csfloatPrice: redlinePrice - 1, priceChange24h: 2.5),
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory files;
  late FakeFirestore firestore;
  late NoFetching steamMarket;

  setUp(() {
    files = useTempFiles();
    firestore = FakeFirestore();
    steamMarket = NoFetching();
  });

  List<dynamic> overrides(FakeSteam steam, [FakeStorageServer? storage]) => [
        authProvider.overrideWith(FakeAuth.new),
        firestoreServiceProvider.overrideWithValue(firestore),
        steamApiServiceProvider.overrideWithValue(steam),
        priceServiceProvider.overrideWithValue(steamMarket),
        if (storage != null) storageServiceProvider.overrideWithValue(storage),
      ];

  ProviderContainer start(FakeSteam steam, [FakeStorageServer? storage]) {
    final container = ProviderContainer(overrides: overrides(steam, storage).cast());
    addTearDown(container.dispose);
    container.listen(inventoryProvider, (_, _) {});
    return container;
  }

  void signIn(ProviderContainer c) => (c.read(authProvider.notifier) as FakeAuth).signIn();
  CS2Item onlyItem(ProviderContainer c) => c.read(inventoryProvider).value!.single;

  group('ServerPrices.applyTo', () {
    test('replaces older prices and says when they are from', () {
      final updated = prices(threePm, 30).applyTo(item(redline, price: 25, pricedAt: threePm.subtract(const Duration(hours: 4))));
      expect(updated.currentPrice, 30);
      expect(updated.csfloatPrice, 29);
      expect(updated.priceChange24h, 2.5);
      expect(updated.pricedAt, threePm);
    });

    test('keeps a price you fetched after the server\'s run, but updates the change', () {
      final fetchedAt4 = threePm.add(const Duration(hours: 1));
      final updated = prices(threePm, 30).applyTo(item(redline, price: 31, pricedAt: fetchedAt4));
      expect(updated.currentPrice, 31);
      expect(updated.pricedAt, fetchedAt4);
      expect(updated.priceChange24h, 2.5);
      // The next run is newer again.
      expect(prices(sevenPm, 32).applyTo(updated).currentPrice, 32);
    });

    test('fills in a missing price even next to one you fetched', () {
      final onlySteam = item(redline, price: 31, pricedAt: sevenPm);
      final updated = prices(threePm, 30).applyTo(onlySteam);
      expect(updated.currentPrice, 31);
      expect(updated.csfloatPrice, 29);
    });

    test('follows the server on Buff163 prices, also when nothing is listed anymore', () {
      ServerPrices at(double? buff) =>
          ServerPrices(refreshedAt: threePm, byName: {redline: ServerPriceData(currentPrice: 30, buffPrice: buff)});
      // Your own fetch is newer, but it can't include Buff163.
      final listed = at(25).applyTo(item(redline, price: 31, pricedAt: sevenPm));
      expect((listed.currentPrice, listed.buffPrice), (31, 25));
      expect(at(null).applyTo(listed).buffPrice, isNull);
    });

    test('returns the same objects when nothing changes', () {
      final list = [prices(threePm, 30).applyTo(item(redline)), item('Not priced')];
      expect(identical(prices(threePm, 30).applyToAll(list), list), isTrue);
    });

    test('the same run still counts as the same after saving and loading', () {
      final withMicroseconds = DateTime.fromMicrosecondsSinceEpoch(threePm.microsecondsSinceEpoch + 123);
      final saved = jsonDecode(jsonEncode(prices(withMicroseconds, 30).applyTo(item(redline)).toJson())) as Map<String, dynamic>;
      final loaded = [CS2Item.fromJson(saved)];
      expect(identical(prices(withMicroseconds, 30).applyToAll(loaded), loaded), isTrue);
    });
  });

  group('opening the app', () {
    test('prices appear when the inventory loads first', () async {
      final c = start(FakeSteam([item(redline, price: 20)]));
      c.read(steamIdProvider.notifier).set(owner);
      await c.read(inventoryProvider.future);
      expect(onlyItem(c).currentPrice, 20);

      signIn(c);
      await pumpEventQueue();
      expect(onlyItem(c).currentPrice, 30);
    });

    test('prices appear when the server answers first', () async {
      final steam = FakeSteam([item(redline, price: 20)]);
      final c = start(steam);
      signIn(c);
      await pumpEventQueue();
      expect(c.read(serverPricesProvider), isNotNull);

      c.read(steamIdProvider.notifier).set(owner);
      await c.read(inventoryProvider.future);
      expect(onlyItem(c).currentPrice, 30);
    });

    testWidgets('shows no error and fetches nothing by itself', (tester) async {
      // The state on the phone when this was reported: a saved inventory that
      // loads a moment after the home page, and no price fetch for days.
      await tester.pumpWidget(ProviderScope(
        overrides: overrides(FakeSteam([item(redline, price: 20)])).cast(),
        child: MaterialApp.router(routerConfig: createRouter()),
      ));
      final c = ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
      await tester.pump(const Duration(seconds: 1));
      c.read(steamIdProvider.notifier).set(owner);
      signIn(c);
      // Open Home, look at the Inventory tab, come straight back.
      for (final tab in [Icons.dashboard, Icons.inventory_2, Icons.dashboard]) {
        await tester.tap(find.byIcon(tab));
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
      }

      expect(find.text('No inventory loaded'), findsNothing);
      expect(c.read(priceFetchProvider).isFetching, isFalse);
      expect(steamMarket.requests, 0);
      expect(find.text('Fetch Steam Market Prices'), findsOneWidget); // the button is still there
      await tester.scrollUntilVisible(find.textContaining('Prices updated'), 100,
          scrollable: find.byType(Scrollable).first);
      expect(find.textContaining('Prices updated'), findsOneWidget);
      expect(onlyItem(c).currentPrice, 30);
    });
  });

  test('downloads the prices again only after the server refreshed them', () async {
    final c = start(FakeSteam([item(redline)]));
    c.read(steamIdProvider.notifier).set(owner);
    signIn(c);
    await pumpEventQueue();
    expect(firestore.downloads, 1);

    await c.read(serverPricesProvider.notifier).refresh();
    expect(firestore.downloads, 1);

    firestore
      ..refreshedAt = sevenPm
      ..serverPrices = {redline: const ServerPriceData(currentPrice: 33)};
    await c.read(serverPricesProvider.notifier).refresh();
    expect(firestore.downloads, 2);
    expect(onlyItem(c).currentPrice, 33);
  });

  test('your own fetch shows right away and survives coming back to Home', () async {
    final c = start(FakeSteam([item(redline)]));
    c.read(steamIdProvider.notifier).set(owner);
    signIn(c);
    await pumpEventQueue();

    c.read(inventoryProvider.notifier).updatePrices({redline: 35});
    await c.read(serverPricesProvider.notifier).refresh();
    expect(onlyItem(c).currentPrice, 35);
  });

  test('loading new items from Steam keeps the prices you had', () async {
    final steam = FakeSteam([item(redline, price: 20, pricedAt: sevenPm)]);
    final c = start(steam);
    c.read(steamIdProvider.notifier).set(owner);
    await c.read(inventoryProvider.future);

    steam.onSteam = [item(redline), item(fever)];
    await c.read(inventoryProvider.notifier).refresh();

    final items = {for (final i in c.read(inventoryProvider).value!) i.marketHashName: i};
    expect(items[redline]!.currentPrice, 20);
    expect(items[fever]!.currentPrice, 0);
    expect(steam.saved.first.currentPrice, 20); // and they're saved
  });

  group('opening a storage unit', () {
    const unitId = '42';
    const deadLink = 'https://community.cloudflare.steamstatic.com/economy/image/econ/default_generated/x';
    const goodLink = 'https://community.akamai.steamstatic.com/economy/image/abc';

    void saveUnit(List<CS2Item> items, {required DateTime at}) {
      File('${files.path}/storage_units_index.json').writeAsStringSync(jsonEncode({
        'units': [{'id': unitId, 'name': 'Cases', 'itemCount': items.length}],
      }));
      File('${files.path}/storage_cache_$unitId.json').writeAsStringSync(jsonEncode({
        'timestamp': at.millisecondsSinceEpoch,
        'items': [for (final i in items) i.toJson()],
      }));
    }

    test('uses the server\'s pictures and prices, and fetches nothing by itself', () async {
      saveUnit(
        [item(redline, price: 20, location: 'storage', imageUrl: deadLink)],
        at: DateTime.now().subtract(const Duration(days: 3)),
      );
      final server = FakeStorageServer([
        item(redline, location: 'storage', imageUrl: goodLink),
        item(fever, location: 'storage', imageUrl: goodLink),
      ]);
      final c = start(FakeSteam([]), server);
      signIn(c);
      c.listen(storageProvider, (_, _) {});
      await waitFor(() => c.read(storageProvider).units.isNotEmpty);
      await pumpEventQueue();

      // Loaded from the phone at startup, with the server's price already.
      var unit = c.read(storageProvider).units.single;
      expect(unit.items.single.currentPrice, 30);
      expect(unit.totalValue, 30);

      await c.read(storageProvider.notifier).fetchContents(unitId);
      await pumpEventQueue();
      unit = c.read(storageProvider).units.single;
      final loaded = {for (final i in unit.items) i.marketHashName: i};
      expect(loaded[redline]!.imageUrl, goodLink);
      expect(loaded[redline]!.currentPrice, 30);
      expect(loaded[redline]!.priceChange24h, 2.5);
      expect(loaded.keys, contains(fever));
      expect(unit.totalValue, 30);
      expect(c.read(storageProvider).pricingCaskets, isEmpty);
    });
  });
}
