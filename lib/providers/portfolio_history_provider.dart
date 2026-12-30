import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/portfolio_history_service.dart';
import 'inventory_provider.dart';
import 'price_provider.dart';
import 'server_prices_provider.dart';

final portfolioHistoryServiceProvider =
    Provider<PortfolioHistoryService>((ref) => PortfolioHistoryService());

/// The saved totals by day ("2026-12-22"), oldest first.
final portfolioHistoryProvider = FutureProvider<Map<String, PortfolioTotal>>((ref) async {
  final steamId = ref.watch(steamIdProvider);
  if (steamId.isEmpty) return {};
  return ref.watch(portfolioHistoryServiceProvider).load(steamId);
}, retry: (_, _) => null);

/// The current total, or null while it isn't worth saving: items or prices are
/// still loading, or a price fetch is halfway through.
final _settledTotalProvider = Provider<({String steamId, PortfolioTotal total})?>((ref) {
  final steamId = ref.watch(steamIdProvider);
  final settled = steamId.isNotEmpty &&
      ref.watch(serverPricesProvider) != null &&
      (ref.watch(inventoryProvider).asData?.value.isNotEmpty ?? false) &&
      !ref.watch(anyPriceFetchInProgressProvider);
  if (!settled) return null;
  return (
    steamId: steamId,
    total: (
      steam: ref.watch(portfolioValueProvider),
      csfloat: ref.watch(csfloatPortfolioValueProvider),
      buff: ref.watch(buffPortfolioValueProvider),
      inventory: ref.watch(inventorySteamValueProvider),
      items: ref.watch(totalItemCountProvider),
    ),
  );
});

/// Saves the day's total each time it changes, so the last one of the day
/// stays. The app's root widget keeps this running.
final portfolioRecorderProvider = Provider<void>((ref) {
  final history = ref.watch(portfolioHistoryServiceProvider);
  ref.listen(_settledTotalProvider, (_, settled) async {
    if (settled == null) return;
    await history.record(settled.steamId, settled.total, at: DateTime.now());
    if (ref.mounted) ref.invalidate(portfolioHistoryProvider); // the chart shows it too
  }, fireImmediately: true);
});
