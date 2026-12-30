// Home: the change under the total, hiding amounts, and Top Movers over
// 24 hours, 7 days or 30 days.

import 'package:de_portfolio/models/cs2_item.dart';
import 'package:de_portfolio/services/firestore_service.dart';
import 'package:de_portfolio/services/preferences.dart';
import 'package:de_portfolio/widgets/item_card.dart';
import 'package:de_portfolio/widgets/portfolio_summary_v2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

void main() {
  /// $110 of rifles (up $10 today) and $90 of cases (down $10).
  TestApp portfolio({Preferences? preferences}) => TestApp(
        preferences: preferences,
        inventory: [
          item(redline, price: 110, csfloat: 100, change24h: 10, change7d: -4, change30d: 60, pricedAt: sevenPm),
        ],
        units: [
          unit('Cases', [
            item(fever, type: 'Container', price: 1.8, change24h: -10, change7d: 25, quantity: 50, location: 'storage'),
          ]),
        ],
      )..firestore.serverPrices = {fever: const ServerPriceData(currentPrice: 1.8, priceChange24h: -10, priceChange7d: 25)};

  Future<void> scrollTo(WidgetTester tester, String text) => tester.scrollUntilVisible(
        find.text(text), 200, scrollable: find.byType(Scrollable).first);

  group('the total', () {
    testWidgets('shows the change over 24 hours, storage units included', (tester) async {
      final app = portfolio();
      await app.open(tester);
      expect(find.text('\$200.00'), findsOneWidget);
      expect(find.text('+\$0.00 (+0.0%) in 24h'), findsOneWidget); // +$10 and -$10
      app.firestore
        ..refreshedAt = sevenPm.add(const Duration(hours: 4))
        ..serverPrices = {redline: const ServerPriceData(currentPrice: 120, priceChange24h: 20)};
      await tester.drag(find.byType(ListView).first, const Offset(0, 400)); // pull to refresh
      await settle(tester);
      expect(find.text('+\$10.00 (+5.0%) in 24h'), findsOneWidget); // +$20 and -$10, of $200
      expect(app.steamMarket.requests, 0);
    });

    testWidgets('has no change line while the change is unknown', (tester) async {
      await TestApp(inventory: [item(fever, price: 1)]).open(tester);
      expect(find.textContaining('in 24h'), findsNothing);
    });

    testWidgets('hides every amount when you hold it, on all tabs, until you undo it', (tester) async {
      final preferences = Preferences();
      final app = portfolio(preferences: preferences);
      await app.open(tester);
      await tester.tap(find.text('Total Portfolio')); // open the breakdown
      await settle(tester);
      expect(find.text('\$90.00'), findsWidgets);

      await tester.longPress(find.text('Total Portfolio'));
      await settle(tester);
      final total = find.byType(PortfolioSummaryV2);
      expect(find.descendant(of: total, matching: find.textContaining(RegExp(r'\$\d'))), findsNothing);
      expect(find.descendant(of: total, matching: find.text('\$••••')), findsNWidgets(5)); // and 2 units' CSFloat
      expect(find.text('+0.0% in 24h'), findsOneWidget); // a percentage gives nothing away
      expect(find.text('51 items across 2 sources'), findsOneWidget);

      await app.openTab(tester, 'Inventory');
      expect(find.text('1 unique · 1 total · \$••••'), findsOneWidget);
      expect(find.text('\$110.00'), findsOneWidget); // the price of one item isn't a secret
      await tester.tap(find.byType(ItemCard));
      await settle(tester);

      await app.openTab(tester, 'Storage');
      expect(find.text('Steam \$••••'), findsOneWidget);
      expect(find.text('1 unique · 50 total · \$••••'), findsOneWidget);
      await tester.tap(find.text('Cases'));
      await settle(tester);
      await tester.tap(find.byType(ItemCard));
      await settle(tester);
      await scrollTo(tester, 'Total Value');
      expect(find.text('\$90.00'), findsNothing);

      // It's remembered, and the eye button undoes it.
      expect(preferences.readBool('hideAmounts', or: false), isTrue);
      await app.openTab(tester, 'Home');
      await tester.tap(find.byTooltip('Show amounts'));
      await settle(tester);
      expect(find.text('\$200.00'), findsOneWidget);
      expect(preferences.readBool('hideAmounts', or: true), isFalse);
    });
  });

  group('Top Movers', () {
    List<String> names(WidgetTester tester) =>
        tester.widgetList<ItemCard>(find.byType(ItemCard)).map((card) => card.item.marketHashName).toList();

    testWidgets('compares over the period you pick', (tester) async {
      final preferences = Preferences();
      final app = portfolio(preferences: preferences);
      await app.open(tester);
      await scrollTo(tester, 'Top Losers (24h)');
      await tester.drag(find.byType(ListView).first, const Offset(0, -600));
      await settle(tester);
      expect(names(tester), [redline, fever]); // up today, down today
      expect(find.text('+10.0%'), findsOneWidget);

      await tester.tap(find.text('7d'));
      await settle(tester);
      expect(find.text('Top Gainers (7d)'), findsOneWidget);
      expect(find.text('Top Losers (7d)'), findsOneWidget);
      expect(names(tester), [fever, redline]);
      expect(find.text('+25.0%'), findsOneWidget);
      expect(find.text('-4.0%'), findsOneWidget);

      await tester.tap(find.text('30d'));
      await settle(tester);
      expect(names(tester), [redline]);
      expect(find.text('+60.0%'), findsOneWidget);
      expect(find.textContaining('No items match the filter'), findsOneWidget); // no losers

      expect(preferences.readEnum('moversPeriod', PricePeriod.values, or: PricePeriod.day), PricePeriod.month);
    });

    testWidgets('says so when the server has no prices from that long ago', (tester) async {
      final app = TestApp(inventory: [item(redline, price: 110, change24h: 10)])
        ..firestore.serverPrices = {};
      await app.open(tester);
      await scrollTo(tester, '30d');
      await tester.tap(find.text('30d'));
      await settle(tester);
      expect(find.textContaining('No 30d changes yet'), findsWidgets);
    });

    testWidgets('fits a narrow phone with large text', (tester) async {
      final app = portfolio();
      await app.open(tester);
      tester.view
        ..physicalSize = const Size(720, 1600)
        ..devicePixelRatio = 2.25; // 320 wide
      tester.platformDispatcher.textScaleFactorTestValue = 1;
      await settle(tester);
      expect(tester.takeException(), isNull);
    });
  });
}
