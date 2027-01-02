// Keeping what the user paid: saving it, adding new purchases to known ones,
// backing up typed-in prices, and the Profit page.

import 'dart:async';
import 'dart:io';

import 'package:de_portfolio/models/cs2_item.dart';
import 'package:de_portfolio/models/purchase.dart';
import 'package:de_portfolio/providers/auth_provider.dart';
import 'package:de_portfolio/providers/inventory_provider.dart';
import 'package:de_portfolio/providers/preferences_provider.dart';
import 'package:de_portfolio/providers/purchases_provider.dart';
import 'package:de_portfolio/services/past_exchange_rates.dart';
import 'package:de_portfolio/services/purchase_readers.dart';
import 'package:de_portfolio/services/purchase_store.dart';
import 'package:de_portfolio/services/steam_market_service.dart';
import 'package:de_portfolio/widgets/item_card.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

Purchase bought(
  String name,
  double price, {
  int day = 1,
  int quantity = 1,
  PurchaseSource source = PurchaseSource.steam,
}) =>
    Purchase(
      id: '$name-$day',
      source: source,
      name: name,
      price: price,
      at: DateTime(2026, 12, day),
      quantity: quantity,
    );

/// Hands out [pages], then fails with [problem] if there is one.
class FakeSteamReader extends SteamPurchaseReader {
  FakeSteamReader() : super(market: FakeItemPages(), rates: PastExchangeRates());

  List<PurchasePage> pages = [];
  Object? problem;
  Completer<void>? hold;
  (DateTime?, int)? asked;

  @override
  Stream<PurchasePage> read({DateTime? until, int unread = 0}) async* {
    asked = (until, unread);
    yield* Stream.fromIterable(pages);
    await hold?.future;
    if (problem case final problem?) throw problem;
  }
}

class FakeCsfloatReader extends CsfloatPurchaseReader {
  List<PurchasePage> pages = [];
  Object? problem;

  @override
  Stream<PurchasePage> read() async* {
    yield* Stream.fromIterable(pages);
    if (problem case final problem?) throw problem;
  }
}

PurchasePage page(List<Purchase> purchases, {int unread = 0, bool caughtUp = true, int unconverted = 0}) => PurchasePage(
      purchases: purchases,
      read: purchases.length,
      total: purchases.length + unread,
      unread: unread,
      caughtUp: caughtUp,
      unconverted: unconverted,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('saving', () {
    test('keeps everything, separately for each account', () async {
      useTempFiles();
      final store = PurchaseStore();
      expect((await store.load(owner)).typedIn, isEmpty);
      final purchase = Purchase(
        id: '1',
        source: PurchaseSource.csfloat,
        name: redline,
        price: 12.34,
        at: DateTime(2026, 12, 24, 15),
        quantity: 2,
        float: 0.25,
      );
      await store.save(
        owner,
        PurchaseRecords(typedIn: {fever: 1.5}, bought: {
          PurchaseSource.csfloat: PurchaseList(purchases: [purchase], updatedAt: DateTime(2027), unread: 7),
        }),
      );

      final loaded = await PurchaseStore().load(owner);
      expect(loaded.typedIn, {fever: 1.5});
      final list = loaded.bought[PurchaseSource.csfloat]!;
      expect((list.updatedAt, list.unread, list.newest), (DateTime(2027), 7, purchase.at));
      expect(list.purchases.single.toJson(), purchase.toJson());
      expect(list.purchases.single.source, PurchaseSource.csfloat);
      expect((await store.load('76561198000000002')).bought, isEmpty);
    });

    test('doesn\'t replace a file it can\'t read', () async {
      final files = useTempFiles();
      File('${files.path}/purchases_$owner.json').writeAsStringSync('{"typedIn":');
      await expectLater(PurchaseStore().load(owner), throwsFormatException);
    });
  });

  group('looking up purchases', () {
    late FakeSteamReader steam;
    late FakeCsfloatReader csfloat;
    late FakeFirestore cloud;
    late ProviderContainer app;

    ProviderContainer start() {
      final app = ProviderContainer(overrides: [
        authProvider.overrideWith(FakeAuth.new),
        firestoreServiceProvider.overrideWithValue(cloud),
        steamPurchaseReaderProvider.overrideWithValue(steam),
        csfloatPurchaseReaderProvider.overrideWithValue(csfloat),
      ]);
      addTearDown(app.dispose);
      app.read(steamIdProvider.notifier).set(owner);
      (app.read(authProvider.notifier) as FakeAuth).signIn();
      return app;
    }

    setUp(() {
      useTempFiles();
      steam = FakeSteamReader();
      csfloat = FakeCsfloatReader();
      cloud = FakeFirestore();
      app = start();
    });

    Future<void> lookUp(PurchaseSource source) => app.read(purchaseLookupProvider(source).notifier).run();
    Future<PurchaseList?> known(PurchaseSource source) async =>
        (await app.read(purchasesProvider.future)).bought[source];
    Future<List<String>?> ids(PurchaseSource source) async =>
        (await known(source))?.purchases.map((p) => p.id).toList();

    test('adds new Steam purchases to the known ones', () async {
      steam.pages = [page([bought(fever, 1, day: 2), bought(fever, 1)])];
      await lookUp(PurchaseSource.steam);
      expect(steam.asked, (null, 0));
      steam.pages = [page([bought(fever, 2, day: 9), bought(fever, 1, day: 2)])];
      await lookUp(PurchaseSource.steam);
      expect(steam.asked, (DateTime(2026, 12, 2), 0));
      expect(await ids(PurchaseSource.steam), ['$fever-9', '$fever-2', '$fever-1']);

      // Also after a restart.
      app = start();
      expect(await ids(PurchaseSource.steam), hasLength(3));
    });

    test('keeps what was read when Steam stops halfway, and continues there', () async {
      steam
        ..pages = [page([bought(fever, 1, day: 9)], unread: 40)]
        ..problem = const SteamBusyException();
      await lookUp(PurchaseSource.steam);
      expect(app.read(purchaseLookupProvider(PurchaseSource.steam)).problem, contains('limiting requests'));
      expect((await known(PurchaseSource.steam))!.unread, 40);

      steam
        ..pages = [page([bought(fever, 1, day: 3)])]
        ..problem = null;
      await lookUp(PurchaseSource.steam);
      expect(steam.asked, (DateTime(2026, 12, 9), 40));
      expect((await known(PurchaseSource.steam))!.unread, 0);
      expect(await ids(PurchaseSource.steam), ['$fever-3', '$fever-9']);
      expect(app.read(purchaseLookupProvider(PurchaseSource.steam)).problem, isNull);
    });

    test('doesn\'t leave a hole if it stops before reaching what was known', () async {
      steam.pages = [page([bought(fever, 1)])];
      await lookUp(PurchaseSource.steam);
      steam
        ..pages = [page([bought(fever, 1, day: 20)], unread: 5, caughtUp: false)]
        ..problem = const SteamBusyException();
      await lookUp(PurchaseSource.steam);
      expect(await ids(PurchaseSource.steam), ['$fever-1']);
    });

    test('CSFloat\'s list replaces the old one, but not with half of it', () async {
      csfloat.pages = [page([bought(redline, 5), bought(redline, 6, day: 2)])];
      await lookUp(PurchaseSource.csfloat);
      csfloat.pages = [page([bought(redline, 5)])]; // the other trade was cancelled
      await lookUp(PurchaseSource.csfloat);
      expect(await ids(PurchaseSource.csfloat), ['$redline-1']);

      csfloat
        ..pages = [page([bought(redline, 7, day: 3)])]
        ..problem = const FormatException('CSFloat had a problem (500). Try again later.');
      await lookUp(PurchaseSource.csfloat);
      expect(await ids(PurchaseSource.csfloat), ['$redline-1']);
      expect(app.read(purchaseLookupProvider(PurchaseSource.csfloat)).problem, startsWith('CSFloat had a problem'));
    });

    test('stops, and saves nothing, if someone else signs in meanwhile', () async {
      const other = '76561198000000002';
      steam
        ..pages = [page([bought(fever, 1)])]
        ..hold = Completer();
      final running = lookUp(PurchaseSource.steam);
      await pumpEventQueue();
      app.read(steamIdProvider.notifier).set(other);
      steam.hold!.complete();
      await running;
      expect((await PurchaseStore().load(other)).bought, isEmpty);
      expect((await PurchaseStore().load(owner)).bought, isEmpty);
    });

    test('doesn\'t hang if the saved prices can\'t be read', () async {
      final files = useTempFiles();
      File('${files.path}/purchases_$owner.json').writeAsStringSync('broken');
      app = start();
      await lookUp(PurchaseSource.steam);
      final lookup = app.read(purchaseLookupProvider(PurchaseSource.steam));
      expect(lookup.isRunning, isFalse);
      expect(lookup.problem, isNotNull);
      expect(steam.asked, isNull);
    });

    test('once a day, markets that were looked up before are checked by themselves', () async {
      await app.read(purchaseUpdaterProvider.future);
      expect(steam.asked, isNull); // never looked up, so it's not touched

      final notifier = app.read(purchasesProvider.notifier);
      await notifier.setBought(
          PurchaseSource.steam, PurchaseList(purchases: const [], updatedAt: DateTime.now()));
      app.invalidate(purchaseUpdaterProvider);
      await app.read(purchaseUpdaterProvider.future);
      expect(steam.asked, isNull); // just done

      await notifier.setBought(PurchaseSource.steam,
          PurchaseList(purchases: const [], updatedAt: DateTime.now().subtract(const Duration(hours: 25))));
      app.invalidate(purchaseUpdaterProvider);
      await app.read(purchaseUpdaterProvider.future);
      expect(steam.asked, isNotNull);
    });

    test('typed-in prices are backed up, and come back on a new phone', () async {
      final notifier = app.read(purchasesProvider.notifier);
      await notifier.setPaid(fever, 2.5);
      await notifier.setPaid(redline, 20);
      await notifier.setPaid(redline, null);
      expect(cloud.paidPrices, {fever: 2.5});

      useTempFiles(); // a phone without any files
      app = start();
      expect((await app.read(purchasesProvider.future)).typedIn, isEmpty);
      await app.read(paidPricesRestoreProvider.future);
      expect((await app.read(purchasesProvider.future)).typedIn, {fever: 2.5});
    });

    test('a backup never replaces prices on this phone', () async {
      await app.read(purchasesProvider.notifier).setPaid(fever, 3);
      cloud.paidPrices = {fever: 1, redline: 9};
      await app.read(paidPricesRestoreProvider.future);
      expect((await app.read(purchasesProvider.future)).typedIn, {fever: 3});
    });
  });

  group('the Profit page', () {
    late FakeSteamReader steam;
    late FakeCsfloatReader csfloat;

    Future<TestApp> open(WidgetTester tester, List<CS2Item> inventory) async {
      steam = FakeSteamReader();
      csfloat = FakeCsfloatReader();
      final app = TestApp(inventory: inventory, extraOverrides: [
        steamPurchaseReaderProvider.overrideWithValue(steam),
        csfloatPurchaseReaderProvider.overrideWithValue(csfloat),
      ])
        ..firestore.serverPrices = {};
      await app.open(tester);
      await tester.tap(find.text('Profit'));
      await settle(tester);
      return app;
    }

    Future<void> see(WidgetTester tester, Finder finder) =>
        settleUntil(tester, () => finder.evaluate().isNotEmpty);

    testWidgets('fills in prices from a market and adds them up', (tester) async {
      await open(tester, [
        item(redline, price: 30),
        item(fever, type: 'Container', price: 2, quantity: 10),
        item('Chroma Case', type: 'Container', price: 5),
      ]);
      expect(find.text('Look up what you paid below, or type prices in yourself.'), findsOneWidget);
      expect(find.text('Not looked up yet'), findsNWidgets(2));

      steam.pages = [page([bought(redline, 40), bought(fever, 0.5, quantity: 4)], unconverted: 3)];
      await tester.tap(find.text('Look up').last); // CSFloat is first
      await see(tester, find.textContaining('2 purchases, updated'));
      // Paid 40 + 4 × 0.50 = 42, worth 30 + 4 × 2 = 38.
      expect(find.text('-\$4.00 (-9.5%)'), findsOneWidget);
      expect(find.text('You paid \$42.00. Now worth \$38.00 on Steam.'), findsOneWidget);
      expect(find.text('Based on 5 of your 12 items.'), findsOneWidget);
      expect(find.textContaining('3 in another currency'), findsOneWidget);
      expect(find.text('4 × \$0.50 → \$2.00'), findsOneWidget);
      expect(find.text('+\$6.00'), findsOneWidget);
      expect(find.text('Known (2)'), findsOneWidget);

      // Gains first, until you ask for losses.
      double top(String text) => tester.getTopLeft(find.text(text)).dy;
      expect(top('+\$6.00'), lessThan(top('-\$10.00')));
      await tester.tap(find.byTooltip('Show losses first'));
      await settle(tester);
      expect(top('-\$10.00'), lessThan(top('+\$6.00')));

      // Home shows it too.
      await tester.pageBack();
      await settle(tester);
      expect(find.text('-\$4.00 (-9.5%)'), findsOneWidget);
    });

    testWidgets('lists what has no price yet, and takes one typed in', (tester) async {
      final app = await open(tester, [
        item(fever, type: 'Container', price: 2, quantity: 10),
        item(redline, price: 30),
        item('2026 Service Medal', type: 'Collectible', marketable: false),
      ]);
      await tester.tap(find.text('Missing (2)'));
      await settle(tester);
      await tester.tap(find.text('Add price').first); // the Redline is worth the most
      await settle(tester);
      expect(find.text('What did you pay?'), findsOneWidget);
      await tester.tap(find.text('Save'));
      await settle(tester);
      expect(find.text('Enter a price, like 12.50'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '12,50');
      await tester.tap(find.text('Save'));
      await see(tester, find.text('Missing (1)'));
      expect(find.text('+\$17.50 (+140.0%)'), findsOneWidget);
      // The backup follows once it's saved on the phone.
      await settleUntil(tester, () => app.firestore.paidPrices.isNotEmpty);
      expect(app.firestore.paidPrices, {redline: 12.5});
    });

    testWidgets('says what went wrong, and how much is missing', (tester) async {
      await open(tester, [item(fever, type: 'Container', price: 2)]);
      csfloat.problem = const FormatException('CSFloat is limiting requests right now. Try again in a few minutes.');
      await tester.tap(find.text('Look up').first);
      await see(tester, find.textContaining('CSFloat is limiting requests right now'));
      expect(find.text('Not looked up yet'), findsNWidgets(2));

      steam
        ..pages = [page([bought(fever, 1)], unread: 1200)]
        ..problem = const SteamBusyException();
      await tester.tap(find.text('Look up').last);
      await see(tester, find.text('1,200 older entries are still missing.'));
      expect(find.text('Continue'), findsOneWidget);
    });

    testWidgets('hides amounts when asked to', (tester) async {
      await open(tester, [item(redline, price: 30)]);
      final app = ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
      await tester.runAsync(() => app.read(purchasesProvider.notifier).setPaid(redline, 20));
      app.read(hideAmountsProvider.notifier).toggle();
      await settle(tester);
      expect(find.text('+50.0%'), findsNWidgets(2)); // the total and the item
      expect(find.textContaining('\$20.00'), findsNothing);
      expect(find.textContaining('\$10.00'), findsNothing);
    });
  });

  group('the item page', () {
    Future<TestApp> openItem(WidgetTester tester, CS2Item item) async {
      final app = TestApp(inventory: [item])..firestore.serverPrices = {};
      await app.open(tester);
      await app.openTab(tester, 'Inventory');
      await tester.tap(find.byType(ItemCard));
      await settle(tester);
      return app;
    }

    testWidgets('shows what was paid and where', (tester) async {
      final app = await openItem(tester, item(fever, type: 'Container', price: 3, quantity: 14));
      expect(find.text('Not known yet'), findsOneWidget);
      await tester.runAsync(() => app.container.read(purchasesProvider.notifier).setBought(
            PurchaseSource.steam,
            PurchaseList(
              purchases: [for (var day = 1; day <= 7; day++) bought(fever, 2, day: day)],
              updatedAt: DateTime.now(),
            ),
          ));
      await settle(tester);
      expect(find.text('\$2.00 each'), findsOneWidget);
      expect(find.text('+\$7.00 (+50.0%) on 7'), findsOneWidget);
      expect(find.text('Only known for 7 of your 14'), findsOneWidget);
      expect(find.text('Dec 7, 2026 on Steam: \$2.00'), findsOneWidget);
      expect(find.text('and 2 more'), findsOneWidget);
    });

    testWidgets('a price can be typed in, changed and removed', (tester) async {
      await openItem(tester, item(redline, price: 30));
      await tester.tap(find.text('Add price'));
      await settle(tester);
      await tester.enterText(find.byType(TextField).last, '0');
      await tester.tap(find.text('Save'));
      await settleUntil(tester, () => find.text('Typed in by you').evaluate().isNotEmpty);
      expect(find.text('+\$30.00'), findsOneWidget); // free, so there's no percentage

      await tester.tap(find.text('Edit'));
      await settle(tester);
      expect(find.text('0.00'), findsOneWidget);
      await tester.tap(find.text('Remove'));
      await settleUntil(tester, () => find.text('Not known yet').evaluate().isNotEmpty);
    });
  });
}
