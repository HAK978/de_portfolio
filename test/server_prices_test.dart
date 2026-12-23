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
import 'package:de_portfolio/services/price_service.dart';
import 'package:de_portfolio/services/steam_api_service.dart';
import 'package:de_portfolio/services/storage_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const owner = '76561198000000001';
const redline = 'AK-47 | Redline (Field-Tested)';
const fever = 'Fever Case';

final threePm = DateTime(2026, 12, 22, 15);
final sevenPm = DateTime(2026, 12, 22, 19);

CS2Item item(String name, {double price = 0, DateTime? pricedAt, String location = 'inventory', String imageUrl = ''}) =>
    CS2Item(
      id: name,
      name: name,
      weaponType: 'Rifle',
      skinName: '',
      wear: null,
      rarity: 'Classified',
      rarityColor: '#d32ce6',
      currentPrice: price,
      pricedAt: pricedAt,
      location: location,
      imageUrl: imageUrl,
      marketHashName: name,
    );

ServerPrices prices(DateTime at, double redlinePrice) => ServerPrices(refreshedAt: at, byName: {
      redline: ServerPriceData(currentPrice: redlinePrice, csfloatPrice: redlinePrice - 1, priceChange24h: 2.5),
    });

class FakeAuth extends AuthNotifier {
  @override
  AuthState build() => const AuthState();
  void signIn() => state = const AuthState(isLoggedIn: true, steamId: owner);
}

class FakeFirestore implements FirestoreService {
  DateTime refreshedAt = threePm;
  Map<String, ServerPriceData> serverPrices = {redline: const ServerPriceData(currentPrice: 30, csfloatPrice: 28, priceChange24h: 2.5)};
  int downloads = 0;

  @override
  bool get isAuthenticated => true;
  @override
  Future<DateTime?> loadPriceRefreshTime() async => refreshedAt;
  @override
  Future<Map<String, ServerPriceData>> loadServerPrices() async {
    downloads++;
    return serverPrices;
  }

  @override
  Future<void> saveInventory(String steamId, List<CS2Item> items, {bool removeMissing = false}) async {}
  @override
  Future<bool> saveStorageItemNames(List<String> names) async => true;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Serves the saved inventory, and Steam's (which has no prices).
class FakeSteam extends SteamApiService {
  FakeSteam(this.saved);
  List<CS2Item> saved;
  List<CS2Item> onSteam = [];

  @override
  Future<List<CS2Item>?> loadInventoryCache(String steamId) async => saved;
  @override
  Future<void> saveInventoryCache(String steamId, List<CS2Item> items) async => saved = items;
  @override
  Future<List<CS2Item>> fetchInventory(String steamId) async => onSteam;
}

/// Fails the test if anything asks Steam for a price.
class NoFetching extends PriceService {
  int requests = 0;
  @override
  Stream<PriceFetchProgress> fetchPrices(List<String> marketHashNames) {
    requests++;
    return const Stream.empty();
  }
}

class FakeStorageServer extends StorageService {
  FakeStorageServer(this.contents) : super(baseUrl: 'https://vm.test');
  List<CS2Item> contents;
  @override
  Future<List<CS2Item>> getCasketContents(String casketId) async => contents;
  @override
  Future<StorageStatus> getStatus() async => const StorageStatus(reachable: true);
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late Directory files;
  late FakeFirestore firestore;
  late NoFetching steamMarket;

  setUp(() {
    files = Directory.systemTemp.createTempSync('server_prices_test');
    addTearDown(() async {
      await pumpEventQueue(); // let the app finish saving
      try {
        files.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows can still be holding a file; it's in the temp folder anyway.
      }
    });
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => files.path,
    );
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
        child: MaterialApp.router(routerConfig: goRouter),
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

    final items = {for (final i in c.read(inventoryProvider).value!) i.name: i};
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
      await pumpEventQueue(times: 200);

      // Loaded from the phone at startup, with the server's price already.
      var unit = c.read(storageProvider).units.single;
      expect(unit.items.single.currentPrice, 30);
      expect(unit.totalValue, 30);

      await c.read(storageProvider.notifier).fetchContents(unitId);
      await pumpEventQueue();
      unit = c.read(storageProvider).units.single;
      final loaded = {for (final i in unit.items) i.name: i};
      expect(loaded[redline]!.imageUrl, goodLink);
      expect(loaded[redline]!.currentPrice, 30);
      expect(loaded[redline]!.priceChange24h, 2.5);
      expect(loaded.keys, contains(fever));
      expect(unit.totalValue, 30);
      expect(c.read(storageProvider).pricingCaskets, isEmpty);
    });
  });
}
