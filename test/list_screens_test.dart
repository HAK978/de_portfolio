// The Inventory and Storage lists: what the items on screen are worth, hiding
// what you can't sell, and pulling down to refresh.

import 'package:de_portfolio/models/cs2_item.dart';
import 'package:de_portfolio/providers/preferences_provider.dart';
import 'package:de_portfolio/widgets/item_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

void main() {
  final inventory = [
    item(redline, price: 30),
    item(fever, type: 'Container', price: 0.5, quantity: 10),
    item('Clutch Case', type: 'Container', price: 1, quantity: 5),
    item('5 Year Veteran Coin', type: 'Collectible', marketable: false),
    item('Graffiti | Eco (Monarch Blue)', type: 'Graffiti').copyWith(marketable: false),
  ];

  List<String> names(WidgetTester tester) => tester
      .widgetList<ItemCard>(find.byType(ItemCard))
      .map((card) => card.item.marketHashName)
      .toList();

  Future<void> pullDown(WidgetTester tester, Type list) async {
    await tester.drag(find.byType(list).last, const Offset(0, 400));
    await settle(tester);
  }

  group('Inventory', () {
    testWidgets('says what the items a search leaves are worth', (tester) async {
      final app = TestApp(inventory: inventory);
      await app.open(tester);
      await app.openTab(tester, 'Inventory');
      expect(find.text('5 unique · 18 total · \$40.00'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'case');
      await settle(tester);
      expect(find.text('2 unique · 15 total · \$10.00'), findsOneWidget);
    });

    testWidgets('shows a dash, not \$0.00, for an item without a price', (tester) async {
      final app = TestApp(inventory: [inventory[3]]);
      await app.open(tester);
      await app.openTab(tester, 'Inventory');
      expect(find.descendant(of: find.byType(ItemCard), matching: find.text('—')), findsOneWidget);
      expect(find.descendant(of: find.byType(ItemCard), matching: find.text('?')), findsNothing);
    });

    testWidgets('can hide items you can\'t sell, whatever "Clear All" does', (tester) async {
      final app = TestApp(inventory: inventory);
      await app.open(tester);
      await app.openTab(tester, 'Inventory');
      expect(names(tester), hasLength(5));

      await tester.tap(find.byIcon(Icons.filter_list));
      await settle(tester);
      await tester.tap(find.text("Hide items you can't sell"));
      await tester.tap(find.text('Clear All'));
      await settle(tester);
      await tester.tapAt(const Offset(200, 60)); // close the sheet
      await settle(tester);

      expect(names(tester), [redline, 'Clutch Case', fever]);
      expect(find.text('3 unique · 16 total · \$40.00 · 2 hidden'), findsOneWidget);
      expect(tester.widget<Badge>(find.byType(Badge)).isLabelVisible, isFalse); // not a filter
      expect(app.preferences.readBool('hideUnsellable', or: false), isTrue);

      // An item that's too new to have a price stays.
      app.steam.onSteam = [
        ...inventory,
        item('M4A4 | Howl (Factory New)', marketable: false),
      ];
      await pullDown(tester, ListView);
      expect(names(tester), contains('M4A4 | Howl (Factory New)'));
      expect(names(tester), hasLength(4));
    });

    testWidgets('pulling down loads new items, and keeps the old ones if that fails', (tester) async {
      final app = TestApp(inventory: [item(redline, price: 30)]);
      await app.open(tester);
      await app.openTab(tester, 'Inventory');
      app.steam.onSteam = [item(redline), item(fever)];
      await pullDown(tester, ListView);
      expect(app.steam.fetches, 1);
      expect(names(tester), [redline, fever]);
      expect(find.text('\$30.00'), findsOneWidget);

      app.steam.error = http.ClientException('Connection failed');
      await pullDown(tester, ListView);
      expect(app.steam.fetches, 2);
      expect(names(tester), [redline, fever]);
      expect(find.text('Could not reach Steam. Check your connection and try again.'), findsOneWidget);
    });

    testWidgets('without any items, a failure takes the whole screen and can be retried', (tester) async {
      final app = TestApp()..steam.error = Exception('Inventory is private.');
      await app.open(tester);
      await app.openTab(tester, 'Inventory');
      await tester.tap(find.byTooltip('Fetch inventory from Steam'));
      await settle(tester);
      expect(find.textContaining('Inventory is private.'), findsOneWidget);
      app.steam
        ..error = null
        ..onSteam = [item(fever)];
      await tester.tap(find.text('Retry'));
      await settle(tester);
      expect(names(tester), [fever]);
    });
  });

  group('Storage', () {
    CS2Item stored(String name, double price, int quantity) =>
        item(name, type: 'Container', price: price, quantity: quantity, location: 'storage');

    testWidgets('adds up what a search finds in all units, open or not', (tester) async {
      final app = TestApp(units: [
        unit('Cases', [stored(fever, 0.5, 100), stored('Clutch Case', 1, 20)]),
        unit('More', [stored(fever, 0.5, 10), stored('Paris 2023 Capsule', 2, 1)]),
      ]);
      await app.open(tester);
      await app.openTab(tester, 'Storage');
      expect(find.text('3 unique · 131 total · \$77.00'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'fever');
      await settle(tester);
      expect(find.text('1 unique · 110 total · \$55.00'), findsOneWidget);

      await tester.tap(find.text('More'));
      await settle(tester);
      expect(find.text('1 unique · 10 total · \$5.00'), findsOneWidget); // of this unit
    });

    testWidgets('pulling down asks for the units, then for what is in the open ones', (tester) async {
      final app = TestApp(units: [unit('Cases', [stored(fever, 1, 1)]), unit('More', [stored(fever, 1, 1)])]);
      await app.open(tester);
      await app.openTab(tester, 'Storage');
      await tester.tap(find.text('Cases'));
      await settle(tester);
      app.storageServer
        ..asked.clear()
        ..byUnit['Cases'] = [stored(fever, 0, 1), stored('Clutch Case', 0, 1)];
      final checks = app.storageServer.statusChecks;

      await pullDown(tester, CustomScrollView);
      await settleUntil(tester, () => names(tester).length == 2);
      expect(app.storageServer.asked, ['', 'Cases']);
      expect(app.storageServer.statusChecks, greaterThan(checks));
      expect(names(tester), containsAll([fever, 'Clutch Case']));
    });

    testWidgets('when the server is down, pulling down says so once and stops', (tester) async {
      final app = TestApp(units: [unit('Cases', [stored(fever, 1, 1)])]);
      await app.open(tester);
      await app.openTab(tester, 'Storage');
      await tester.tap(find.text('Cases'));
      await settle(tester);
      app.storageServer
        ..asked.clear()
        ..error = Exception('Steam is down');
      await pullDown(tester, CustomScrollView);
      expect(app.storageServer.asked, ['']); // no point in asking for the unit too
      expect(find.textContaining('Steam is down'), findsOneWidget);
      expect(names(tester), [fever]);
    });
  });

  testWidgets('a preference changed on one tab applies on the others', (tester) async {
    final app = TestApp(inventory: inventory);
    await app.open(tester);
    await app.openTab(tester, 'Inventory');
    await app.openTab(tester, 'Home');
    app.container.read(hideAmountsProvider.notifier).toggle();
    await app.openTab(tester, 'Inventory');
    expect(find.text('5 unique · 18 total · \$••••'), findsOneWidget);
  });
}
