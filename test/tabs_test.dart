// Tabs stay alive in the background, so each keeps its place. What used to
// happen because a tab was rebuilt, like checking for new prices, has to
// happen when it's opened instead.

import 'package:de_portfolio/models/cs2_item.dart';
import 'package:de_portfolio/providers/cs2_database_provider.dart';
import 'package:de_portfolio/screens/inventory/item_detail_screen.dart';
import 'package:de_portfolio/screens/search/search_screen.dart';
import 'package:de_portfolio/services/firestore_service.dart';
import 'package:de_portfolio/widgets/item_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

class FakeCatalog extends Cs2DatabaseNotifier {
  @override
  Future<List<CS2Item>> build() async => [
        item('AK-47 | Redline (Minimal Wear)', location: 'search'),
        item('AK-47 | Redline (Field-Tested)', location: 'search'),
        item('StatTrak™ AK-47 | Redline (Field-Tested)', location: 'search').copyWith(isStatTrak: true),
        item('AWP | Atheris (Field-Tested)', location: 'search'),
      ];
}

void main() {
  testWidgets('a tab keeps its scroll position and its open item', (tester) async {
    final app = TestApp(inventory: [
      for (var i = 10; i < 50; i++) item('Item $i', price: 100.0 - i),
    ]);
    await app.open(tester);
    await app.openTab(tester, 'Inventory');
    await tester.scrollUntilVisible(find.text('Item 40'), 300,
        scrollable: find.byType(Scrollable).last);
    await settle(tester);
    await tester.tap(find.text('Item 40'));
    await settle(tester);
    expect(find.byType(ItemDetailScreen), findsOneWidget);

    await app.openTab(tester, 'Search');
    expect(find.byType(ItemDetailScreen), findsNothing);
    await app.openTab(tester, 'Inventory');
    expect(find.byType(ItemDetailScreen), findsOneWidget);

    // Tapping the open tab goes back to the list, where you left it.
    await app.openTab(tester, 'Inventory');
    expect(find.byType(ItemDetailScreen), findsNothing);
    expect(find.text('Item 40'), findsOneWidget);
    expect(find.text('Item 10'), findsNothing);
  });

  testWidgets('an item opened from Home goes back to Home', (tester) async {
    final app = TestApp(
      units: [unit('Cases', [item(fever, type: 'Container', price: 2, change24h: 50, quantity: 7, location: 'storage')])],
      inventory: [item('Some coin')],
    );
    await app.open(tester);
    await tester.scrollUntilVisible(find.text(fever), 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text(fever));
    await settle(tester);
    final page = tester.widget<ItemDetailScreen>(find.byType(ItemDetailScreen));
    expect(page.passedItem!.quantity, 7); // it's only in a storage unit

    await tester.pageBack();
    await settle(tester);
    expect(find.text('Total Portfolio'), findsOneWidget);
  });

  testWidgets('coming back to Home picks up prices the server refreshed meanwhile', (tester) async {
    final app = TestApp(inventory: [item(redline, price: 20)]);
    await app.open(tester);
    expect(find.text('\$30.00'), findsWidgets);

    await app.openTab(tester, 'Search');
    app.firestore
      ..refreshedAt = sevenPm
      ..serverPrices = {redline: const ServerPriceData(currentPrice: 33)};
    await app.openTab(tester, 'Home');
    expect(find.text('\$33.00'), findsWidgets);
    expect(app.steamMarket.requests, 0);
  });

  testWidgets('opening Storage checks the connection each time', (tester) async {
    final app = TestApp(units: [unit('Cases', [item(fever, price: 1)])]);
    await app.open(tester);
    expect(app.storageServer.statusChecks, 0);
    await app.openTab(tester, 'Storage');
    expect(app.storageServer.statusChecks, 1);
    await app.openTab(tester, 'Home');
    await app.openTab(tester, 'Storage');
    expect(app.storageServer.statusChecks, 2);
    // Its server is only asked about units when you want it to be.
    expect(app.storageServer.asked, isEmpty);
  });

  testWidgets('leaving a tab closes the keyboard', (tester) async {
    final app = TestApp(inventory: [item(redline, price: 1)]);
    await app.open(tester);
    await app.openTab(tester, 'Inventory');
    await tester.tap(find.byType(TextField));
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue);
    await app.openTab(tester, 'Home');
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets('Settings opens over the tabs and returns to the one you were on', (tester) async {
    final app = TestApp(inventory: [item(redline, price: 1)]);
    await app.open(tester);
    await app.openTab(tester, 'Inventory');
    await tester.tap(find.byTooltip('Settings'));
    await settle(tester);
    expect(find.byType(NavigationBar), findsNothing);
    await tester.pageBack();
    await settle(tester);
    expect(find.text('Inventory (1)'), findsOneWidget);
  });

  group('"Other wears"', () {
    testWidgets('finds every version, even with an old search and filters on', (tester) async {
      final app = TestApp(
        inventory: [item('StatTrak™ AK-47 | Redline (Field-Tested)', price: 60)],
        extraOverrides: [cs2DatabaseProvider.overrideWith(FakeCatalog.new)],
      );
      await app.open(tester);
      await app.openTab(tester, 'Search');
      await tester.enterText(find.byType(TextField), 'atheris');
      app.container.read(searchWearFilterProvider.notifier).toggle('Field-Tested');
      await settle(tester);
      expect(find.text('AWP | Atheris (Field-Tested)'), findsOneWidget);

      await app.openTab(tester, 'Inventory');
      await tester.tap(find.byType(ItemCard));
      await settle(tester);
      await tester.scrollUntilVisible(find.text('Other wears'), 100, scrollable: find.byType(Scrollable).first);
      await tester.tap(find.text('Other wears'));
      await settle(tester);

      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, 'AK-47 | Redline');
      expect(find.text('AK-47 | Redline (Minimal Wear)'), findsOneWidget);
      expect(find.text('AK-47 | Redline (Field-Tested)'), findsOneWidget);
      expect(find.text('StatTrak™ AK-47 | Redline (Field-Tested)'), findsOneWidget);
      expect(find.text('AWP | Atheris (Field-Tested)'), findsNothing);
    });

    testWidgets('works from an item opened in Search too', (tester) async {
      final app = TestApp(extraOverrides: [cs2DatabaseProvider.overrideWith(FakeCatalog.new)]);
      await app.open(tester);
      await app.openTab(tester, 'Search');
      await tester.enterText(find.byType(TextField), 'redline minimal');
      await settle(tester);
      await tester.tap(find.text('AK-47 | Redline (Minimal Wear)'));
      await settle(tester);
      await tester.scrollUntilVisible(find.text('Other wears'), 100, scrollable: find.byType(Scrollable).first);
      await tester.tap(find.text('Other wears'));
      await settle(tester);
      expect(find.byType(ItemDetailScreen), findsNothing);
      expect(find.text('AK-47 | Redline (Field-Tested)'), findsOneWidget);
    });

    testWidgets('is only offered for items that have a wear', (tester) async {
      final app = TestApp(inventory: [item(fever, type: 'Container', price: 1)]);
      await app.open(tester);
      await app.openTab(tester, 'Inventory');
      await tester.tap(find.byType(ItemCard));
      await settle(tester);
      expect(find.text('Steam'), findsOneWidget);
      expect(find.text('Other wears'), findsNothing);
    });
  });
}
