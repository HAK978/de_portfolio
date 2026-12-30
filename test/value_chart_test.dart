// The value-over-time chart on Home: the whole portfolio and the inventory,
// from the totals saved each day.

import 'package:de_portfolio/providers/portfolio_history_provider.dart';
import 'package:de_portfolio/services/portfolio_history_service.dart';
import 'package:de_portfolio/widgets/value_chart.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

PortfolioTotal total(double steam, double? inventory) =>
    (steam: steam, csfloat: steam, buff: null, inventory: inventory, items: 1);

class FakeHistory extends PortfolioHistoryService {
  FakeHistory(this.days);
  final Map<String, PortfolioTotal> days;
  @override
  Future<Map<String, PortfolioTotal>> load(String steamId) async => {...days};
  @override
  Future<void> record(String steamId, PortfolioTotal total, {required DateTime at}) async =>
      days['2027-01-03'] = total;
}

void main() {
  Future<TestApp> open(WidgetTester tester, Map<String, PortfolioTotal> days) async {
    final app = TestApp(
      inventory: [item(redline, price: 30)],
      extraOverrides: [portfolioHistoryServiceProvider.overrideWithValue(FakeHistory(days))],
    );
    await app.open(tester);
    return app;
  }

  LineChartData chart(WidgetTester tester) => tester.widget<LineChart>(find.byType(LineChart)).data;
  Finder inChart(String text) => find.descendant(of: find.byType(ValueChart), matching: find.text(text));

  final days = {
    '2026-11-01': total(50, null), // saved before the inventory was
    '2026-12-31': total(60, null),
    '2027-01-02': total(100, 40),
    '2027-01-03': total(110, 45),
  };

  testWidgets('draws both lines by date, the inventory from when it was first saved', (tester) async {
    await open(tester, {...days});
    final [whole, inventory] = chart(tester).lineBarsData;
    expect([for (final s in whole.spots) (s.x, s.y)], [(0, 50), (60, 60), (62, 100), (63, 110)]);
    expect([for (final s in inventory.spots) (s.x, s.y)], [(62, 40), (63, 45)]);
    expect(chart(tester).minY, lessThanOrEqualTo(40));
    expect(chart(tester).maxY, greaterThanOrEqualTo(110));
    expect(inChart('\$110.00'), findsOneWidget); // the latest day
    expect(inChart('\$45.00'), findsOneWidget);

    await tester.tap(inChart('1M'));
    await settle(tester);
    expect(chart(tester).lineBarsData.first.spots, hasLength(3));
  });

  testWidgets('tapping a name hides its line, but never both', (tester) async {
    await open(tester, {...days});
    await tester.tap(inChart('Total '));
    await settle(tester);
    expect(chart(tester).lineBarsData.single.spots.last.y, 45);
    expect(chart(tester).maxY, lessThan(60)); // the inventory gets the full height
    await tester.tap(inChart('Inventory '));
    await settle(tester);
    expect(chart(tester).lineBarsData.single.spots.last.y, 110);
  });

  testWidgets('touching the chart reads that day', (tester) async {
    await open(tester, {...days});
    final box = tester.getRect(find.byType(LineChart));
    final gesture = await tester.startGesture(Offset(box.left + 60, box.center.dy));
    await tester.pump(const Duration(milliseconds: 600));
    expect(inChart('Nov 1, 2026'), findsOneWidget);
    expect(inChart('\$50.00'), findsOneWidget);
    expect(inChart('—'), findsOneWidget); // no inventory value yet
    await gesture.up();
    await settle(tester);
    expect(inChart('Nov 1, 2026'), findsNothing);
  });

  testWidgets('hides amounts, on the axis too', (tester) async {
    await open(tester, {...days});
    await tester.tap(find.byTooltip('Hide amounts'));
    await settle(tester);
    expect(find.descendant(of: find.byType(ValueChart), matching: find.textContaining(RegExp(r'\$\d'))), findsNothing);
    expect(chart(tester).lineBarsData, hasLength(2));
  });

  testWidgets('shows today as soon as it is saved', (tester) async {
    final app = await open(tester, {'2027-01-02': total(20, 20)});
    expect(find.byType(LineChart), findsNothing);
    app.container.listen(portfolioRecorderProvider, (_, _) {}); // the app's root does this
    await settle(tester);
    expect(chart(tester).lineBarsData.first.spots.last.y, 30);
    expect(chart(tester).lineBarsData.last.spots.last.y, 30);
  });

  testWidgets('with one saved day it says when the chart starts', (tester) async {
    await open(tester, {'2027-01-03': total(30, 30)});
    expect(find.textContaining('starts once there are two days'), findsOneWidget);
    expect(find.byType(LineChart), findsNothing);
  });
}
