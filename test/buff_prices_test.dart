// Buff163 prices come only from the server. They show next to Steam's and
// CSFloat's: in the total, in lists, on the item page and when sorting.

import 'package:de_portfolio/providers/inventory_provider.dart';
import 'package:de_portfolio/providers/list_filters.dart';
import 'package:de_portfolio/screens/inventory/inventory_screen.dart';
import 'package:de_portfolio/services/firestore_service.dart';
import 'package:de_portfolio/widgets/item_card.dart';
import 'package:de_portfolio/widgets/portfolio_summary_v2.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

void main() {
  test('the total uses the Steam price for items not listed on Buff163', () {
    expect(buffValueOf([item(redline, price: 30, buff: 25, quantity: 2), item(fever, price: 1, quantity: 3)]), 53);
    expect(buffValueOf([item(fever, price: 1)]), isNull); // no Buff163 prices at all
  });

  test('sorts by Buff163 price, with unlisted items last', () {
    final c = ProviderContainer(overrides: [
      mainInventoryProvider.overrideWithValue([
        item('none', price: 99), item('low', price: 5, buff: 1), item('high', price: 4, buff: 3),
      ]),
    ]);
    addTearDown(c.dispose);
    List<String> sorted(SortOption by) {
      c.read(inventoryFiltersProvider.notifier).sortBy(by);
      return c.read(filteredInventoryProvider).map((i) => i.name).toList();
    }

    expect(sorted(SortOption.buffDesc), ['high', 'low', 'none']);
    expect(sorted(SortOption.buffAsc), ['low', 'high', 'none']);
  });

  testWidgets('show everywhere, and hide with the other amounts', (tester) async {
    final app = TestApp(
      inventory: [item(redline, price: 30)],
      units: [unit('Cases', [item(fever, type: 'Container', price: 1, buff: 0.5, quantity: 10, location: 'storage')])],
    )..firestore.serverPrices = {
        redline: const ServerPriceData(currentPrice: 30, csfloatPrice: 27, buffPrice: 24),
      };
    await app.open(tester);
    expect(find.text('Buff163 \$29.00'), findsOneWidget);
    await tester.tap(find.text('Total Portfolio'));
    await settle(tester);
    final total = find.byType(PortfolioSummaryV2);
    expect(find.descendant(of: total, matching: find.text('\$24.00')), findsOneWidget);
    expect(find.descendant(of: total, matching: find.text('\$5.00')), findsOneWidget);

    await app.openTab(tester, 'Inventory');
    expect(find.text('Buff \$24.00 -20%', findRichText: true), findsOneWidget);
    expect(find.text('CSF \$27.00 -10%', findRichText: true), findsOneWidget);
    await tester.tap(find.byType(ItemCard));
    await settle(tester);
    expect(find.text('-20.0% vs Steam'), findsOneWidget);
    expect(find.text('-10.0% vs Steam'), findsOneWidget);

    await app.openTab(tester, 'Home');
    await tester.tap(find.byTooltip('Hide amounts'));
    await settle(tester);
    expect(find.text('Buff163 \$••••'), findsOneWidget);
    expect(find.descendant(of: total, matching: find.textContaining(RegExp(r'\$\d'))), findsNothing);
  });

  testWidgets('leave no trace when the server has none', (tester) async {
    final app = TestApp(inventory: [item(redline, price: 30)]);
    await app.open(tester);
    expect(find.textContaining('Buff163 \$'), findsNothing);
    await app.openTab(tester, 'Inventory');
    expect(find.textContaining('Buff ', findRichText: true), findsNothing);
  });

  testWidgets('the breakdown fits a narrow phone with large text', (tester) async {
    final app = TestApp(inventory: [item(redline, price: 123456, csfloat: 123456, buff: 123456)])
      ..firestore.serverPrices = {};
    await app.open(tester);
    tester.view
      ..physicalSize = const Size(720, 1600)
      ..devicePixelRatio = 2.25;
    tester.platformDispatcher.textScaleFactorTestValue = 1;
    await tester.tap(find.text('Total Portfolio'));
    await settle(tester);
    expect(tester.takeException(), isNull);
  });
}
