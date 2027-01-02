import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/cs2_item.dart';
import '../models/purchase.dart';
import '../services/past_exchange_rates.dart';
import '../services/profit.dart';
import '../services/purchase_readers.dart';
import '../services/purchase_store.dart';
import '../utils/errors.dart';
import 'auth_provider.dart';
import 'inventory_provider.dart';
import 'price_history_provider.dart';
import 'price_provider.dart';

final purchaseStoreProvider = Provider<PurchaseStore>((ref) => PurchaseStore());

/// What the signed-in user paid for things, from this phone.
final purchasesProvider =
    AsyncNotifierProvider<PurchasesNotifier, PurchaseRecords>(PurchasesNotifier.new, retry: (_, _) => null);

class PurchasesNotifier extends AsyncNotifier<PurchaseRecords> {
  @override
  Future<PurchaseRecords> build() async {
    final steamId = ref.watch(steamIdProvider);
    return steamId.isEmpty ? const PurchaseRecords() : ref.watch(purchaseStoreProvider).load(steamId);
  }

  /// Sets what one copy of an item cost, or with null goes back to the
  /// purchases the app found.
  Future<void> setPaid(String marketHashName, double? price) => _change((records) {
    final typedIn = {...records.typedIn};
    price == null ? typedIn.remove(marketHashName) : typedIn[marketHashName] = price;
    return records.copyWith(typedIn: typedIn);
  }, backUp: true);

  Future<void> setBought(PurchaseSource source, PurchaseList list) =>
      _change((records) => records.copyWith(bought: {...records.bought, source: list}));

  /// Brings the typed-in prices back after a reinstall or on a new phone.
  Future<void> restoreTypedIn(Map<String, double> backup) =>
      _change((records) => records.typedIn.isEmpty ? records.copyWith(typedIn: backup) : records);

  Future<void> _change(
    PurchaseRecords Function(PurchaseRecords records) change, {
    bool backUp = false,
  }) async {
    final steamId = ref.read(steamIdProvider);
    final before = await future;
    // Someone else may have signed in while this was waiting.
    if (!ref.mounted || steamId.isEmpty || ref.read(steamIdProvider) != steamId) return;
    final after = change(before);
    if (identical(after, before)) return;
    state = AsyncData(after);
    await ref.read(purchaseStoreProvider).save(steamId, after);
    if (!backUp || !ref.mounted) return;
    // Only what was typed in. The rest can be looked up again.
    try {
      await ref.read(firestoreServiceProvider).savePaidPrices(steamId, after.typedIn);
    } catch (e) {
      debugPrint('Could not back up the typed-in prices: $e');
    }
  }
}

/// Brings back typed-in prices this phone doesn't have. The app's root widget
/// keeps this running.
final paidPricesRestoreProvider = FutureProvider<void>((ref) async {
  final steamId = ref.watch(steamIdProvider);
  final signedInAs = ref.watch(authProvider.select((auth) => auth.isLoggedIn ? auth.steamId : null));
  if (steamId.isEmpty || steamId != signedInAs) return;
  final records = await ref.read(purchasesProvider.future);
  if (!ref.mounted || records.typedIn.isNotEmpty) return;
  final backup = await ref.read(firestoreServiceProvider).loadPaidPrices(steamId);
  if (ref.mounted) await ref.read(purchasesProvider.notifier).restoreTypedIn(backup);
}, retry: (_, _) => null);

final _purchasesByNameProvider = Provider<Map<String, List<Purchase>>>(
    (ref) => ref.watch(purchasesProvider).asData?.value.byName ?? const {});

/// Everything the user owns with a known purchase price: what they paid, and
/// the profit if the item has a price.
final paidItemsProvider = Provider<List<({CS2Item item, Paid paid, Profit? profit})>>((ref) {
  final typedIn = ref.watch(purchasesProvider).asData?.value.typedIn ?? const {};
  final purchases = ref.watch(_purchasesByNameProvider);
  return [
    for (final item in ref.watch(ownedItemsProvider))
      if (paidFor(
        item,
        purchases: purchases[item.marketHashName] ?? const [],
        typedIn: typedIn[item.marketHashName],
      )
          case final paid?)
        (item: item, paid: paid, profit: Profit.on(item, paid)),
  ];
});

/// Items the user owns that have a price but no known purchase price.
final unpaidItemsProvider = Provider<List<CS2Item>>((ref) {
  final paid = {for (final entry in ref.watch(paidItemsProvider)) entry.item.marketHashName};
  return [
    for (final item in ref.watch(ownedItemsProvider))
      if (item.currentPrice > 0 && !paid.contains(item.marketHashName)) item,
  ];
});

/// The profit on everything with a known purchase price, or null without any.
final totalProfitProvider = Provider<Profit?>((ref) {
  Profit? total;
  for (final (item: _, paid: _, :profit) in ref.watch(paidItemsProvider)) {
    if (profit != null) total = total == null ? profit : total + profit;
  }
  return total;
});

final pastExchangeRatesProvider = Provider<PastExchangeRates>((ref) => PastExchangeRates());

final steamPurchaseReaderProvider = Provider<SteamPurchaseReader>((ref) => SteamPurchaseReader(
      market: ref.watch(steamMarketProvider),
      rates: ref.watch(pastExchangeRatesProvider),
    ));

final csfloatPurchaseReaderProvider = Provider<CsfloatPurchaseReader>((ref) {
  final key = ref.watch(csfloatApiKeyProvider);
  return CsfloatPurchaseReader(apiKey: key.isEmpty ? null : key);
});

/// How looking up purchases on a market is going.
class PurchaseLookup {
  const PurchaseLookup({this.isRunning = false, this.progress, this.problem, this.unconverted = 0});

  final bool isRunning;
  final PurchasePage? progress;

  /// Why the last one stopped early, in words for the screen.
  final String? problem;

  /// Purchases the last one left out because of their currency.
  final int unconverted;
}

final purchaseLookupProvider =
    NotifierProvider.family<PurchaseLookupNotifier, PurchaseLookup, PurchaseSource>(PurchaseLookupNotifier.new);

class PurchaseLookupNotifier extends Notifier<PurchaseLookup> {
  PurchaseLookupNotifier(this.source);

  final PurchaseSource source;

  @override
  PurchaseLookup build() {
    ref.watch(steamIdProvider); // another account starts over
    return const PurchaseLookup();
  }

  /// Reads the purchases the app doesn't know yet, and saves them.
  Future<void> run() async {
    if (state.isRunning) return;
    state = const PurchaseLookup(isRunning: true);
    final steamId = ref.read(steamIdProvider);
    bool isSameUser() => ref.mounted && ref.read(steamIdProvider) == steamId;

    PurchaseList? known;
    final found = <String, Purchase>{};
    PurchasePage? last;
    String? problem;
    try {
      known = (await ref.read(purchasesProvider.future)).bought[source];
      await for (final page in await _pages(known)) {
        if (!isSameUser()) return;
        for (final purchase in page.purchases) {
          found[purchase.id] = purchase;
        }
        last = page;
        state = PurchaseLookup(isRunning: true, progress: page);
      }
    } catch (e) {
      debugPrint('Looking up ${source.label} purchases stopped: $e');
      problem = describeError(e, service: source.label);
    }
    if (!isSameUser()) return;

    // Keep what was read, unless there'd be a hole between that and what was
    // known before.
    if (last != null && last.caughtUp && (problem == null || source == PurchaseSource.steam)) {
      await ref.read(purchasesProvider.notifier).setBought(
            source,
            PurchaseList(
              purchases: [
                ...found.values,
                // CSFloat is always read whole, so cancelled trades go away.
                if (source == PurchaseSource.steam)
                  for (final purchase in known?.purchases ?? const <Purchase>[])
                    if (!found.containsKey(purchase.id)) purchase,
              ],
              updatedAt: DateTime.now(),
              unread: last.unread,
            ),
          );
    }
    if (isSameUser()) state = PurchaseLookup(problem: problem, unconverted: last?.unconverted ?? 0);
  }

  Future<Stream<PurchasePage>> _pages(PurchaseList? known) async {
    switch (source) {
      case PurchaseSource.steam:
        return ref.read(steamPurchaseReaderProvider).read(until: known?.newest, unread: known?.unread ?? 0);
      case PurchaseSource.csfloat:
        await ref.read(csfloatApiKeyProvider.notifier).loaded;
        return ref.read(csfloatPurchaseReaderProvider).read();
    }
  }
}

/// Once a day, looks for new purchases on the markets the user has looked them
/// up on before. The app's root widget keeps this running.
final purchaseUpdaterProvider = FutureProvider<void>((ref) async {
  final steamId = ref.watch(steamIdProvider);
  if (steamId.isEmpty) return;
  final records = await ref.read(purchasesProvider.future);
  for (final MapEntry(key: source, value: list) in records.bought.entries) {
    if (!ref.mounted || ref.read(steamIdProvider) != steamId) return;
    if (DateTime.now().difference(list.updatedAt) < const Duration(days: 1)) continue;
    await ref.read(purchaseLookupProvider(source).notifier).run();
  }
}, retry: (_, _) => null);
