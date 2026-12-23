import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:de_portfolio/main.dart';

void main() {
  testWidgets('App launches without crashing', (WidgetTester tester) async {
    await tester.pumpWidget(
      const ProviderScope(child: DePortfolioApp()),
    );
    expect(find.text('de_portfolio'), findsOneWidget);
    // Signing in is the only way in; there's no Steam ID field to point to.
    expect(find.text('Sign in with Steam'), findsOneWidget);
    expect(find.textContaining('Steam ID'), findsNothing);
  });
}
