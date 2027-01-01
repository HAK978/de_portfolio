// The item page: links to the markets, the full-screen picture, the price
// history, the float bar, average prices, and what it says when there's no
// price.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show ImageByteFormat;

import 'package:de_portfolio/models/cs2_item.dart';
import 'package:de_portfolio/providers/listing_picture_provider.dart';
import 'package:de_portfolio/services/firestore_service.dart';
import 'package:de_portfolio/services/listing_picture_service.dart';
import 'package:de_portfolio/services/market_links.dart';
import 'package:de_portfolio/services/steam_market_service.dart';
import 'package:de_portfolio/widgets/float_bar.dart';
import 'package:de_portfolio/widgets/image_viewer.dart';
import 'package:de_portfolio/widgets/item_card.dart';
import 'package:de_portfolio/widgets/price_chart.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'fakes.dart';

/// Large pictures that come from the test instead of Steam.
class FakePictures extends ListingPictureService {
  FakePictures(this.answer) : super(market: FakeItemPages());

  final Future<File?> Function() answer;

  @override
  Future<File?> find(CS2Item item) => answer();
}

void main() {
  /// Opens the page of an inventory item.
  Future<TestApp> openPage(WidgetTester tester, CS2Item item, {ServerPriceData? server}) async {
    final app = TestApp(inventory: [item])
      ..firestore.serverPrices = {item.marketHashName: server ?? const ServerPriceData()};
    await app.open(tester);
    await app.openTab(tester, 'Inventory');
    await tester.tap(find.byType(ItemCard));
    await settle(tester);
    return app;
  }

  group('market links', () {
    test('lead to the item on each site', () {
      expect('${MarketSite.steam.urlFor(redline)}',
          'https://steamcommunity.com/market/listings/730/AK-47%20%7C%20Redline%20(Field-Tested)');
      expect('${MarketSite.csfloat.urlFor(redline)}',
          'https://csfloat.com/search?sort_by=lowest_price&type=buy_now'
          '&market_hash_name=AK-47%20%7C%20Redline%20(Field-Tested)');
      expect('${MarketSite.buff.urlFor(redline)}',
          'https://buff.163.com/market/csgo#tab=selling&page_num=1'
          '&search=AK-47%20%7C%20Redline%20(Field-Tested)');
    });

    test('survive names with ★, ™, & and /', () {
      const knife = '★ StatTrak™ Karambit | Doppler (Factory New)';
      expect(MarketSite.steam.urlFor(knife).pathSegments.last, knife);
      expect(MarketSite.csfloat.urlFor(knife).queryParameters['market_hash_name'], knife);
      const andCase = 'Dreams & Nightmares Case';
      expect(MarketSite.csfloat.urlFor(andCase).queryParameters['market_hash_name'], andCase);
      expect(MarketSite.buff.urlFor(andCase).fragment, endsWith('search=Dreams%20%26%20Nightmares%20Case'));
      // Steam's own links have a dash where the name has a slash.
      const capsule = 'London 2018 Legends (Holo/Foil)';
      expect(MarketSite.steam.urlFor(capsule).pathSegments.last, 'London 2018 Legends (Holo-Foil)');
      expect(MarketSite.csfloat.urlFor(capsule).queryParameters['market_hash_name'], capsule);
    });

    testWidgets('open outside the app, and say so if nothing can open them', (tester) async {
      final opened = <Map<Object?, Object?>>[];
      var canOpen = true;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/url_launcher'),
        (call) async {
          if (call.method == 'launch') opened.add(call.arguments as Map<Object?, Object?>);
          return canOpen;
        },
      );
      await openPage(tester, item(redline, price: 30));
      await tester.tap(find.text('CSFloat'));
      await settle(tester);
      expect(opened.single['url'], '${MarketSite.csfloat.urlFor(redline)}');
      expect(opened.single['useWebView'], isFalse);
      expect(find.textContaining('Could not open'), findsNothing);

      canOpen = false;
      await tester.tap(find.text('Buff163'));
      await settle(tester);
      expect(find.textContaining('Could not open Buff163'), findsOneWidget);
    });
  });

  group('without a price', () {
    testWidgets('a medal says it can\'t be sold, and has no links', (tester) async {
      await openPage(tester, item('2026 Service Medal', type: 'Collectible', marketable: false));
      expect(find.text("Can't be sold"), findsOneWidget);
      expect(find.text('Steam'), findsNothing);
      expect(find.text('24h'), findsNothing);
    });

    testWidgets('a new skin says there is none yet', (tester) async {
      await openPage(tester, item(redline, marketable: false));
      expect(find.text('No price yet'), findsOneWidget);
      expect(find.text('Steam'), findsOneWidget);
    });
  });

  testWidgets('shows the average prices the server has', (tester) async {
    await openPage(
      tester,
      item(redline),
      server: const ServerPriceData(currentPrice: 31, average7d: 30.5, average90d: 1028),
    );
    expect(find.text('Average Steam price'), findsOneWidget);
    expect(find.text('\$30.50'), findsOneWidget);
    expect(find.text('\$1,028.00'), findsOneWidget);
    expect(find.text('90d'), findsOneWidget);
    expect(find.text('30d'), findsOneWidget); // only the change; it had no sales
  });

  testWidgets('has no averages section without any', (tester) async {
    await openPage(tester, item(redline, price: 30));
    expect(find.text('Average Steam price'), findsNothing);
  });

  group('the float bar', () {
    /// Where each marker points, on the bar's own 0 to 1 scale.
    List<double> markers(WidgetTester tester) {
      final bar = tester.getRect(find.byType(FloatBar));
      return tester
          .widgetList<Positioned>(find.descendant(of: find.byType(FloatBar), matching: find.byType(Positioned)))
          .where((p) => p.child is CustomPaint)
          .map((p) => (p.left! + 5) / bar.width)
          .toList();
    }

    testWidgets('marks every copy', (tester) async {
      await openPage(
        tester,
        item(redline, price: 30).copyWith(copies: const [ItemCopy(0.16, pattern: 661), ItemCopy(0.25), ItemCopy(0.379, pattern: 0)]),
      );
      final marks = markers(tester);
      expect(marks, hasLength(3));
      for (final (i, float) in [0.16, 0.25, 0.379].indexed) {
        expect(marks[i], closeTo(float, 1e-6));
      }
      // Field-Tested runs from 0.15 to 0.38, so its label sits under them.
      final bar = tester.getRect(find.byType(FloatBar));
      final label = tester.getCenter(find.text('FT')).dx;
      expect((label - bar.left) / bar.width, closeTo((0.15 + 0.38) / 2, 0.01));
      // The list below names them, pattern numbers included.
      await tester.scrollUntilVisible(find.text('0.379000'), 100, scrollable: find.byType(Scrollable).first);
      expect(find.text('Your copies (3)'), findsOneWidget);
      expect(find.text('0.379000'), findsOneWidget);
      expect(find.text('661'), findsOneWidget);
      expect(find.text('0'), findsOneWidget);
    });

    testWidgets('works for one copy', (tester) async {
      await openPage(tester, item(redline, price: 30).copyWith(copies: const [ItemCopy(0.2, pattern: 323)]));
      expect(markers(tester).single, closeTo(0.2, 1e-6));
      expect(find.text('Pattern'), findsOneWidget);
      expect(find.text('323'), findsOneWidget);
      expect(find.textContaining('Your copies'), findsNothing);
    });

    testWidgets('is left out for items without a float', (tester) async {
      await openPage(tester, item(fever, type: 'Container', price: 1));
      expect(find.byType(FloatBar), findsNothing);
    });
  });

  group('the full-screen picture', () {
    double zoom(WidgetTester tester) => tester
        .widget<InteractiveViewer>(find.byType(InteractiveViewer))
        .transformationController!
        .value
        .getMaxScaleOnAxis();

    Future<void> openPicture(WidgetTester tester) async {
      await openPage(tester, item(redline, price: 30, imageUrl: 'https://pictures.test/redline'));
      await tester.tap(find.byIcon(Icons.fullscreen));
      await settle(tester);
      expect(find.byType(ImageViewer), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing); // it covers the bottom bar too
    }

    /// The picture cache tidies up after 10 seconds.
    Future<void> finish(WidgetTester tester) => tester.pump(const Duration(seconds: 11));

    testWidgets('zooms in where you double-tap, and back out', (tester) async {
      await openPicture(tester);
      Future<void> doubleTap(Offset at) async {
        await tester.tapAt(at);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tapAt(at);
        await settle(tester);
      }

      const spot = Offset(100, 300);
      final viewer = find.byType(InteractiveViewer);
      final controller = tester.widget<InteractiveViewer>(viewer).transformationController!;
      final before = controller.toScene(spot);
      await doubleTap(spot);
      expect(zoom(tester), closeTo(3, 1e-6));
      expect((controller.toScene(spot) - before).distance, lessThan(0.01)); // the spot stays put
      await doubleTap(spot);
      expect(zoom(tester), closeTo(1, 1e-6));
      await finish(tester);
    });

    testWidgets('closes with a swipe down, but not while zoomed in or from a tap', (tester) async {
      await openPicture(tester);
      final viewer = find.byType(InteractiveViewer);
      await tester.tap(viewer);
      await settle(tester);
      expect(find.byType(ImageViewer), findsOneWidget);

      tester.widget<InteractiveViewer>(viewer).transformationController!.value = Matrix4.diagonal3Values(2, 2, 1);
      await tester.fling(viewer, const Offset(0, 300), 1500);
      await settle(tester);
      expect(find.byType(ImageViewer), findsOneWidget);

      tester.widget<InteractiveViewer>(viewer).transformationController!.value = Matrix4.identity();
      await tester.fling(viewer, const Offset(300, 0), 1500); // sideways
      await settle(tester);
      expect(find.byType(ImageViewer), findsOneWidget);
      await tester.fling(viewer, const Offset(0, 300), 1500);
      await settle(tester);
      expect(find.byType(ImageViewer), findsNothing);
      expect(find.byType(NavigationBar), findsOneWidget);
      await finish(tester);
    });

    testWidgets('closes with the X', (tester) async {
      await openPicture(tester);
      await tester.tap(find.byTooltip('Close'));
      await settle(tester);
      expect(find.byType(ImageViewer), findsNothing);
      await finish(tester);
    });

    testWidgets('works with the same item open in two tabs', (tester) async {
      final app = TestApp(inventory: [
        item(redline, price: 30, change24h: 5, imageUrl: 'https://pictures.test/redline'),
      ])..firestore.serverPrices = {};
      await app.open(tester);
      await tester.scrollUntilVisible(find.byType(ItemCard), 200, scrollable: find.byType(Scrollable).first);
      await tester.tap(find.byType(ItemCard)); // from Top Movers
      await settle(tester);
      await app.openTab(tester, 'Inventory');
      await tester.tap(find.byType(ItemCard));
      await settle(tester);
      await tester.tap(find.byIcon(Icons.fullscreen));
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.byType(ImageViewer), findsOneWidget);
      await finish(tester);
    });

    testWidgets('isn\'t offered when there is no picture', (tester) async {
      await openPage(tester, item(redline, price: 30));
      expect(find.byIcon(Icons.fullscreen), findsNothing);
    });

    group('of a skin', () {
      /// How visible the small (0) and large (1) pictures are.
      List<double> visible(WidgetTester tester) => [
            for (final picture in tester.widgetList<AnimatedOpacity>(find.descendant(
              of: find.byType(InteractiveViewer),
              matching: find.byType(AnimatedOpacity),
            )))
              picture.opacity,
          ];

      Future<void> openPictureOf(WidgetTester tester, CS2Item item, FakePictures pictures) async {
        final app = TestApp(
          inventory: [item],
          extraOverrides: [listingPictureServiceProvider.overrideWithValue(pictures)],
        )..firestore.serverPrices = {};
        await app.open(tester);
        await app.openTab(tester, 'Inventory');
        await tester.tap(find.byType(ItemCard));
        await settle(tester);
        await tester.tap(find.byIcon(Icons.fullscreen));
        await settle(tester);
      }

      testWidgets('changes to a sharper one from Steam, and says it\'s another copy', (tester) async {
        final file = File('${Directory.systemTemp.createTempSync('large_picture').path}/picture');
        addTearDown(() => file.parent.deleteSync(recursive: true));
        addTearDown(imageCache.clear);
        await tester.runAsync(() async {
          final image = await createTestImage(width: 192, height: 108);
          file.writeAsBytesSync((await image.toByteData(format: ImageByteFormat.png))!.buffer.asUint8List());
        });
        final answer = Completer<File?>();
        await openPictureOf(tester, item(redline, price: 30, imageUrl: 'https://pictures.test/redline'),
            FakePictures(() => answer.future));
        expect(find.text('Loading a sharper picture...'), findsOneWidget);
        expect(visible(tester), [1, 0]);

        answer.complete(file);
        await settleUntil(tester, () => find.textContaining('another copy with the same wear').evaluate().isNotEmpty);
        expect(visible(tester), [0, 1]);
        await finish(tester);
      });

      testWidgets('stays as it is if Steam has none right now', (tester) async {
        await openPictureOf(tester, item(redline, price: 30, imageUrl: 'https://pictures.test/redline'),
            FakePictures(() => throw const SteamBusyException()));
        expect(find.text('No sharper picture right now'), findsOneWidget);
        expect(visible(tester), [1, 0]);
        await finish(tester);
      });

      testWidgets('isn\'t looked for when it\'s not a skin', (tester) async {
        await openPictureOf(tester, item(fever, type: 'Container', price: 1, imageUrl: 'https://pictures.test/fever'),
            FakePictures(() => fail('asked about a case')));
        expect(find.textContaining('sharper'), findsNothing);
        await finish(tester);
      });
    });
  });

  group('the price history', () {
    const history = {
      'ecurrency': 1,
      'prices': [
        {'time': 1798600000, 'price_median': 30, 'purchases': 5},
        {'time': 1798700000, 'price_median': 31, 'purchases': 7},
        {'time': 1798800000, 'price_median': 32, 'purchases': 2},
      ],
    };

    /// Waits for [finder], since the history is read from a file first.
    Future<void> waitToSee(WidgetTester tester, Finder finder) =>
        settleUntil(tester, () => finder.evaluate().isNotEmpty);

    Future<void> scrollToIt(WidgetTester tester) async {
      await tester.scrollUntilVisible(find.text('Price History'), 200, scrollable: find.byType(Scrollable).last);
      await tester.drag(find.byType(Scrollable).last, const Offset(0, -250));
      await settle(tester);
    }

    testWidgets('shows a chart without a Steam login', (tester) async {
      final app = TestApp(inventory: [item(redline, price: 30)])
        ..firestore.serverPrices = {}
        ..itemPages.answers['QueryPriceHistory'] = history;
      await app.open(tester);
      await app.openTab(tester, 'Inventory');
      await tester.tap(find.byType(ItemCard));
      await settle(tester);
      await scrollToIt(tester);
      await waitToSee(tester, find.byType(PriceChart));
      expect(find.textContaining('Saved'), findsNothing);
    });

    testWidgets('says why there is no chart, and can be tried again', (tester) async {
      final app = await openPage(tester, item(redline, price: 30));
      await scrollToIt(tester);
      await waitToSee(tester, find.textContaining('Steam is limiting requests right now'));
      app.itemPages.answers['QueryPriceHistory'] = history;
      await tester.tap(find.text('Try again'));
      await waitToSee(tester, find.byType(PriceChart));
    });

    testWidgets('shows an older copy with its date if Steam can\'t be reached', (tester) async {
      final app = TestApp(inventory: [item(fever, type: 'Container', price: 1)])..firestore.serverPrices = {};
      await app.open(tester);
      await tester.runAsync(() async {
        final folder = Directory('${(await getApplicationDocumentsDirectory()).path}/price_history');
        folder.createSync(recursive: true);
        File('${folder.path}/fever_case.json').writeAsStringSync(jsonEncode({
          'version': 6,
          'timestamp': DateTime(2026, 12, 24, 15, 5).millisecondsSinceEpoch,
          'points': [
            for (var day = 1; day <= 5; day++)
              {'date': DateTime.utc(2026, 12, day).millisecondsSinceEpoch, 'price': day, 'volume': 1},
          ],
        }));
      });
      await app.openTab(tester, 'Inventory');
      await tester.tap(find.byType(ItemCard));
      await settle(tester);
      await scrollToIt(tester);
      await waitToSee(tester, find.byType(PriceChart));
      expect(find.text('Saved Dec 24, 3:05 PM. Steam isn\'t answering right now.'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
    });

    testWidgets('isn\'t asked for when an item can\'t be sold', (tester) async {
      final app = await openPage(tester, item('2026 Service Medal', type: 'Collectible', marketable: false));
      await scrollToIt(tester);
      expect(find.text('This item isn\'t sold on Steam'), findsOneWidget);
      expect(app.itemPages.asked, isEmpty);
    });
  });
}
