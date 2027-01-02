// Stand-ins for Steam, the storage server and Firebase, for tests that run
// several parts of the app together.

import 'dart:io';

import 'package:de_portfolio/app.dart';
import 'package:de_portfolio/models/cs2_item.dart';
import 'package:de_portfolio/models/storage_unit.dart';
import 'package:de_portfolio/providers/auth_provider.dart';
import 'package:de_portfolio/providers/inventory_provider.dart';
import 'package:de_portfolio/providers/preferences_provider.dart';
import 'package:de_portfolio/providers/price_history_provider.dart';
import 'package:de_portfolio/providers/price_provider.dart';
import 'package:de_portfolio/providers/storage_provider.dart';
import 'package:de_portfolio/services/firestore_service.dart';
import 'package:de_portfolio/services/portfolio_history_service.dart';
import 'package:de_portfolio/services/preferences.dart';
import 'package:de_portfolio/services/price_service.dart';
import 'package:de_portfolio/services/steam_api_service.dart';
import 'package:de_portfolio/services/steam_market_service.dart';
import 'package:de_portfolio/services/steam_web_login.dart';
import 'package:de_portfolio/services/storage_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const owner = '76561198000000001';
const redline = 'AK-47 | Redline (Field-Tested)';
const fever = 'Fever Case';

final threePm = DateTime(2026, 12, 22, 15);
final sevenPm = DateTime(2026, 12, 22, 19);

CS2Item item(
  String name, {
  String type = 'Rifle',
  double price = 0,
  double? csfloat,
  double? buff,
  double? change24h,
  double? change7d,
  double? change30d,
  DateTime? pricedAt,
  int quantity = 1,
  String location = 'inventory',
  String imageUrl = '',
  bool? marketable,
}) {
  final wear = RegExp(r' \((Factory New|Minimal Wear|Field-Tested|Well-Worn|Battle-Scarred)\)$').firstMatch(name);
  return CS2Item(
    id: name,
    name: wear == null ? name : name.substring(0, wear.start),
    weaponType: type,
    skinName: '',
    wear: wear?.group(1),
    rarity: 'Classified',
    rarityColor: '#d32ce6',
    currentPrice: price,
    csfloatPrice: csfloat,
    buffPrice: buff,
    priceChange24h: change24h,
    priceChange7d: change7d,
    priceChange30d: change30d,
    pricedAt: pricedAt,
    quantity: quantity,
    location: location,
    imageUrl: imageUrl,
    marketHashName: name,
    marketable: marketable,
  );
}

StorageUnit unit(String name, List<CS2Item> items) => StorageUnit(
      id: name,
      name: name,
      itemCount: items.fold(0, (sum, item) => sum + item.quantity),
      totalValue: 0,
      items: const [],
    ).withItems(items);

class FakeAuth extends AuthNotifier {
  @override
  AuthState build() => const AuthState();
  void signIn() => state = const AuthState(isLoggedIn: true, steamId: owner);
}

class FakeFirestore implements FirestoreService {
  DateTime refreshedAt = threePm;
  Map<String, ServerPriceData> serverPrices = {
    redline: const ServerPriceData(currentPrice: 30, csfloatPrice: 28, priceChange24h: 2.5),
  };

  /// How often the app asked whether there are new prices, and downloaded them.
  int checks = 0;
  int downloads = 0;

  @override
  bool get isAuthenticated => true;
  @override
  Future<DateTime?> loadPriceRefreshTime() async {
    checks++;
    return refreshedAt;
  }

  @override
  Future<Map<String, ServerPriceData>> loadServerPrices() async {
    downloads++;
    return serverPrices;
  }

  @override
  Future<void> saveInventory(String steamId, List<CS2Item> items, {bool removeMissing = false}) async {}
  @override
  Future<bool> saveStorageItemNames(List<String> names) async => true;

  /// The cloud's copy of the portfolio history.
  final dailyTotals = <String, PortfolioTotal>{};
  @override
  Future<Map<String, PortfolioTotal>> loadDailyTotals(String steamId) async => {...dailyTotals};
  @override
  Future<void> saveDailyTotals(String steamId, Map<String, PortfolioTotal> days) async => dailyTotals.addAll(days);

  /// The cloud's copy of the prices the user typed in.
  Map<String, double> paidPrices = {};
  @override
  Future<Map<String, double>> loadPaidPrices(String steamId) async => {...paidPrices};
  @override
  Future<void> savePaidPrices(String steamId, Map<String, double> prices) async => paidPrices = {...prices};
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Serves the saved inventory, and Steam's (which has no prices).
class FakeSteam extends SteamApiService {
  FakeSteam(this.saved);
  List<CS2Item> saved;
  List<CS2Item> onSteam = [];

  /// Makes fetching from Steam fail.
  Object? error;
  int fetches = 0;

  @override
  Future<List<CS2Item>?> loadInventoryCache(String steamId) async => saved;
  @override
  Future<void> saveInventoryCache(String steamId, List<CS2Item> items) async => saved = items;
  @override
  Future<List<CS2Item>> fetchInventory(String steamId) async {
    fetches++;
    if (error case final error?) throw error;
    return onSteam;
  }
}

/// Counts requests to Steam for prices, which only a Fetch button may cause.
class NoFetching extends PriceService {
  int requests = 0;
  @override
  Stream<PriceFetchProgress> fetchPrices(List<String> marketHashNames) {
    requests++;
    return const Stream.empty();
  }
}

/// Steam's public item pages. Questions without an [answers] entry are turned
/// down, like when there were too many.
class FakeItemPages extends SteamMarketService {
  final answers = <String, Object?>{};
  final asked = <(String, List<Object?>)>[];

  @override
  Future<Object?> ask(String question, List<Object?> about, {bool signedIn = false}) async {
    asked.add((question, about));
    if (!answers.containsKey(question)) throw const SteamBusyException();
    return answers[question];
  }
}

class FakeStorageServer extends StorageService {
  FakeStorageServer([this.contents = const []]) : super(baseUrl: 'https://vm.test');

  /// What every unit holds, unless [byUnit] says otherwise.
  List<CS2Item> contents;
  final byUnit = <String, List<CS2Item>>{};
  int statusChecks = 0;

  /// The units asked for, in order; '' is the list of units.
  final asked = <String>[];

  /// Makes every request but the status check fail.
  Object? error;

  @override
  Future<List<CasketInfo>> getCaskets() async {
    asked.add('');
    if (error case final error?) throw error;
    return [
      for (final MapEntry(key: name, value: items) in byUnit.entries)
        CasketInfo(casketId: name, name: name, itemCount: items.length),
    ];
  }

  @override
  Future<List<CS2Item>> getCasketContents(String casketId) async {
    asked.add(casketId);
    if (error case final error?) throw error;
    return byUnit[casketId] ?? contents;
  }

  @override
  Future<StorageStatus> getStatus() async {
    statusChecks++;
    return const StorageStatus(reachable: true);
  }
}

/// Storage units that are there from the start, without reading files.
class FakeStorage extends StorageNotifier {
  FakeStorage(this.units, {this.ownerId});
  final List<StorageUnit> units;
  final String? ownerId;
  @override
  StorageState build() => StorageState(units: units, ownerId: ownerId);
}

/// Waits for something that takes real time, such as reading a file.
Future<void> waitFor(bool Function() isReady) async {
  for (var i = 0; i < 500 && !isReady(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(isReady(), isTrue, reason: 'still not ready after 5 seconds');
}

/// Lets loading and animations finish, including files, which need real time.
/// Unlike pumpAndSettle, this ends even while a picture that can't load in
/// tests keeps its spinner going.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    await tester.pump(const Duration(milliseconds: 200));
  }
}

/// Like [settle], for as long as it takes until [isDone].
Future<void> settleUntil(WidgetTester tester, bool Function() isDone) async {
  for (var i = 0; i < 50 && !isDone(); i++) {
    await settle(tester);
  }
  expect(isDone(), isTrue, reason: 'still not done after 10 seconds');
}

/// Gives the app a folder of its own to save files in, removed afterwards.
Directory useTempFiles() {
  final files = Directory.systemTemp.createTempSync('de_portfolio_test');
  addTearDown(() async {
    await pumpEventQueue(); // let the app finish saving
    try {
      files.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows can still be holding a file; it's in the temp folder anyway.
    }
  });
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('plugins.flutter.io/path_provider'),
    (call) async => files.path,
  );
  return files;
}

/// The whole app on a phone-sized screen, signed in, with everything above
/// standing in for the outside world.
class TestApp {
  TestApp({
    List<CS2Item> inventory = const [],
    this.units = const [],
    Preferences? preferences,
    this.extraOverrides = const [],
  })  : steam = FakeSteam(inventory),
        preferences = preferences ?? Preferences() {
    for (final unit in units) {
      storageServer.byUnit[unit.id] = unit.items;
    }
  }

  final FakeSteam steam;
  final List<StorageUnit> units;
  final Preferences preferences;
  final List<Override> extraOverrides;
  final firestore = FakeFirestore();
  final steamMarket = NoFetching();
  final itemPages = FakeItemPages();
  final storageServer = FakeStorageServer();
  late ProviderContainer container;

  Future<void> open(WidgetTester tester) async {
    useTempFiles();
    // A tall phone. The test font is wide, so the text is made smaller.
    tester.view
      ..physicalSize = const Size(1080, 2400)
      ..devicePixelRatio = 2.625;
    tester.platformDispatcher.textScaleFactorTestValue = 0.7;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await tester.pumpWidget(ProviderScope(
      overrides: [
        authProvider.overrideWith(FakeAuth.new),
        firestoreServiceProvider.overrideWithValue(firestore),
        steamApiServiceProvider.overrideWithValue(steam),
        priceServiceProvider.overrideWithValue(steamMarket),
        steamMarketProvider.overrideWithValue(itemPages),
        steamWebLoginProvider
            .overrideWithValue(SteamWebLogin(readCookies: (_) async => null, openHidden: (_) async {})),
        storageProvider.overrideWith(() => FakeStorage(units)),
        storageServiceProvider.overrideWithValue(storageServer),
        preferencesProvider.overrideWithValue(preferences),
        ...extraOverrides,
      ],
      child: MaterialApp.router(routerConfig: createRouter()),
    ));
    container = ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
    container.read(steamIdProvider.notifier).set(owner);
    (container.read(authProvider.notifier) as FakeAuth).signIn();
    await settle(tester);
  }

  /// Taps a tab in the bottom bar: Home, Inventory, Storage or Search.
  Future<void> openTab(WidgetTester tester, String name) async {
    await tester.tap(find.descendant(
      of: find.byType(NavigationBar),
      matching: find.text(name),
    ));
    await settle(tester);
  }
}
