import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' show ClientException;
import 'package:path_provider/path_provider.dart';

import '../models/cs2_item.dart';
import '../models/item_filters.dart';
import '../models/storage_unit.dart';
import '../services/steam_api_service.dart';
import '../services/storage_service.dart' show FloatData;
import 'auth_provider.dart'; // for firestoreServiceProvider
import 'preferences_provider.dart';
import 'server_prices_provider.dart';
import 'storage_provider.dart';

/// Holds the Steam ID the user wants to view.
///
/// Persists to disk so the user doesn't have to re-enter it
/// after a restart.
final steamIdProvider = NotifierProvider<SteamIdNotifier, String>(
  SteamIdNotifier.new,
);

class SteamIdNotifier extends Notifier<String> {
  static const _fileName = 'steam_id.txt';

  // Tracks whether the user has explicitly mutated state (sign-in or
  // sign-out) since `build()`. If they have, the async disk-load
  // mustn't clobber that intent — even if state is currently empty
  // (which could mean "just signed out", not "haven't loaded yet").
  bool _userMutated = false;

  @override
  String build() {
    // Keep alive so Riverpod 3's auto-dispose doesn't reset auth state
    // mid-session (e.g. during Navigator push/pop transitions).
    ref.keepAlive();
    // Load saved Steam ID on startup (async, sets state when done)
    _loadSavedId();
    return ''; // empty initially
  }

  void set(String value) {
    _userMutated = true;
    state = value;
    _saveId(value);
  }

  Future<void> _loadSavedId() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/$_fileName');
      if (file.existsSync()) {
        final id = await file.readAsString();
        // Don't apply the loaded value if the user has already mutated
        // state (signed in with a different ID, or signed out and we
        // shouldn't auto-resurrect them).
        if (id.trim().isNotEmpty && !_userMutated) {
          debugPrint('Loaded saved Steam ID: $id');
          state = id.trim();
        }
      }
    } catch (e) {
      debugPrint('Error loading saved Steam ID: $e');
    }
  }

  Future<void> _saveId(String id) async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/$_fileName');
      await file.writeAsString(id);
    } catch (e) {
      debugPrint('Error saving Steam ID: $e');
    }
  }
}

/// Service instance for fetching inventory.
final steamApiServiceProvider = Provider<SteamApiService>((ref) {
  return SteamApiService();
});

/// Tracks inventory fetch progress (items fetched, pages loaded).
class InventoryFetchState {
  final bool isFetching;
  final int itemsFetched;
  final int pagesFetched;
  final int? totalPages;

  const InventoryFetchState({
    this.isFetching = false,
    this.itemsFetched = 0,
    this.pagesFetched = 0,
    this.totalPages,
  });

  InventoryFetchState copyWith({
    bool? isFetching,
    int? itemsFetched,
    int? pagesFetched,
    int? totalPages,
  }) {
    return InventoryFetchState(
      isFetching: isFetching ?? this.isFetching,
      itemsFetched: itemsFetched ?? this.itemsFetched,
      pagesFetched: pagesFetched ?? this.pagesFetched,
      totalPages: totalPages ?? this.totalPages,
    );
  }
}

final inventoryFetchProgressProvider =
    NotifierProvider<InventoryFetchProgressNotifier, InventoryFetchState>(
  InventoryFetchProgressNotifier.new,
);

class InventoryFetchProgressNotifier extends Notifier<InventoryFetchState> {
  @override
  InventoryFetchState build() => const InventoryFetchState();

  void update(InventoryFetchProgress progress) {
    state = state.copyWith(
      isFetching: progress.hasMore,
      itemsFetched: progress.itemsFetched,
      pagesFetched: progress.pagesFetched,
      totalPages: progress.totalPages,
    );
  }

  void setFetching(bool value) {
    state = state.copyWith(isFetching: value);
  }

  void reset() {
    state = const InventoryFetchState();
  }
}

/// Fetches the full inventory from Steam.
///
/// This is an AsyncNotifierProvider — it holds an AsyncValue which
/// can be loading, data, or error. The UI reacts to all three states.
/// Calling `ref.invalidate(inventoryProvider)` re-triggers the fetch.
final inventoryProvider =
    AsyncNotifierProvider<InventoryNotifier, List<CS2Item>>(
  InventoryNotifier.new,
);

class InventoryNotifier extends AsyncNotifier<List<CS2Item>> {
  @override
  Future<List<CS2Item>> build() async {
    final steamId = ref.watch(steamIdProvider);
    debugPrint('InventoryNotifier.build() called, steamId: "$steamId"');
    // Items already loaded when new server prices arrive. Items that finish
    // loading later get them through _withServerPrices().
    ref.listen(serverPricesProvider, (_, _) => _applyServerPrices());
    if (steamId.isEmpty) return [];

    final service = ref.read(steamApiServiceProvider);

    // Try loading from local cache first
    final cached = await service.loadInventoryCache(steamId);
    if (cached != null) {
      debugPrint('Loaded ${cached.length} items from local cache');
      return _withServerPrices(cached);
    }

    // No local cache — try Firestore (only if authenticated)
    final firestore = ref.read(firestoreServiceProvider);
    if (firestore.isAuthenticated) {
      try {
        final cloudItems = await firestore.loadInventory(steamId);
        if (cloudItems.isNotEmpty) {
          debugPrint('Loaded ${cloudItems.length} items from Firestore');
          // Save to local cache so next startup is faster
          await service.saveInventoryCache(steamId, cloudItems);
          return _withServerPrices(cloudItems);
        }
      } catch (e) {
        debugPrint('Firestore load failed (offline?): $e');
      }
    }

    // No cache anywhere — fetch from Steam
    return _fetchFromSteam(steamId);
  }

  /// Fetches inventory from Steam with progress reporting.
  Future<List<CS2Item>> _fetchFromSteam(String steamId) async {
    final service = ref.read(steamApiServiceProvider);
    final progressNotifier = ref.read(inventoryFetchProgressProvider.notifier);

    progressNotifier.setFetching(true);

    // Wire up progress callback
    service.onProgress = (progress) {
      progressNotifier.update(progress);
    };

    try {
      final fetched = await service.fetchInventory(steamId);
      if (service.wasCancelled) {
        debugPrint('Inventory fetch cancelled — restoring previous cache');
        final oldCache = await service.loadInventoryCache(steamId);
        return oldCache ?? [];
      }
      debugPrint('Fetched ${fetched.length} items from Steam');
      // Steam's inventory comes without prices, so keep the ones we have.
      final known = {
        for (final item in state.asData?.value ?? const <CS2Item>[]) item.marketHashName: item,
      };
      final items = _withServerPrices([
        for (final item in fetched)
          if (known[item.marketHashName] case final old?) item.withPricesOf(old) else item,
      ]);
      await service.saveInventoryCache(steamId, items);
      _syncToFirestore(steamId, items, removeMissing: true);
      // Auto-fetch floats from GC in the background after inventory loads
      Future.microtask(() => fetchInventoryFloats());
      return items;
    } catch (e, stack) {
      debugPrint('Error fetching inventory: $e\n$stack');
      rethrow;
    } finally {
      service.onProgress = null;
      progressNotifier.reset();
    }
  }

  /// Signal the Steam fetch to stop after its current page.
  void cancelFetch() {
    ref.read(steamApiServiceProvider).cancelFetch();
  }

  /// Updates item prices from a map of marketHashName → price.
  ///
  /// Uses copyWith to create new item instances with updated prices,
  /// since CS2Item is immutable. Only updates the state if the
  /// inventory is already loaded (not loading or error).
  ///
  /// When [persist] is false, only updates in-memory state (fast).
  /// When true, also writes to disk cache and syncs to Firestore.
  /// Call with persist:false during streaming, persist:true at the end.
  void updatePrices(Map<String, double> prices, {bool persist = true}) {
    final now = DateTime.now();
    final items = state.when(
      data: (items) => items,
      loading: () => null,
      error: (_, _) => null,
    );
    if (items == null) return;

    final updatedItems = items.map((item) {
      final price = prices[item.marketHashName];
      if (price != null) {
        return item.copyWith(currentPrice: price, pricedAt: now);
      }
      return item;
    }).toList();

    state = AsyncValue.data(updatedItems);

    if (persist) {
      _updateCache(updatedItems);
      final steamId = ref.read(steamIdProvider);
      if (steamId.isNotEmpty) _syncToFirestore(steamId, updatedItems);
    }
  }

  /// Updates CSFloat prices separately from Steam Market prices.
  ///
  /// Same [persist] logic as [updatePrices].
  void updateCsfloatPrices(Map<String, double> prices, {bool persist = true}) {
    final now = DateTime.now();
    final items = state.when(
      data: (items) => items,
      loading: () => null,
      error: (_, _) => null,
    );
    if (items == null) return;

    final updatedItems = items.map((item) {
      final price = prices[item.marketHashName];
      if (price != null) {
        return item.copyWith(csfloatPrice: price, pricedAt: now);
      }
      return item;
    }).toList();

    state = AsyncValue.data(updatedItems);

    if (persist) {
      _updateCache(updatedItems);
      final steamId = ref.read(steamIdProvider);
      if (steamId.isNotEmpty) _syncToFirestore(steamId, updatedItems);
    }
  }

  /// Gives the loaded items the server's latest prices.
  void _applyServerPrices() {
    final items = state.asData?.value;
    if (items == null) return;
    final updated = _withServerPrices(items);
    if (identical(updated, items)) return;
    state = AsyncValue.data(updated);
    _updateCache(updated);
  }

  List<CS2Item> _withServerPrices(List<CS2Item> items) =>
      ref.read(serverPricesProvider)?.applyToAll(items) ?? items;

  /// Saves current inventory state to cache (preserves prices).
  Future<void> _updateCache(List<CS2Item> items) async {
    final steamId = ref.read(steamIdProvider);
    if (steamId.isEmpty) return;
    final service = ref.read(steamApiServiceProvider);
    await service.saveInventoryCache(steamId, items);
  }

  /// Persists the current inventory state to disk cache and Firestore.
  /// Call this once after a batch of price updates completes.
  void persistCurrentState() {
    final items = state.when(
      data: (items) => items,
      loading: () => null,
      error: (_, _) => null,
    );
    if (items == null) return;

    _updateCache(items);
    final steamId = ref.read(steamIdProvider);
    if (steamId.isNotEmpty) {
      _syncToFirestore(steamId, items);
    }
  }

  /// Pushes inventory to Firestore in the background.
  /// Fire-and-forget — failures are logged but don't block the UI.
  Future<void> _syncToFirestore(String steamId, List<CS2Item> items, {bool removeMissing = false}) async {
    try {
      final firestore = ref.read(firestoreServiceProvider);
      await firestore.saveInventory(steamId, items, removeMissing: removeMissing);
    } catch (e) {
      debugPrint('Firestore sync failed: $e');
    }
  }

  /// Fetches float values from the storage VM and merges them into the
  /// loaded inventory, then persists to cache.
  ///
  /// The VM reads floats from the inventory of the Steam account it's
  /// logged in to, so they're only applied when that's the account being
  /// viewed; otherwise any items sharing a name would get its floats.
  Future<void> fetchInventoryFloats() async {
    final steamId = ref.read(steamIdProvider);
    if (steamId.isEmpty || (state.asData?.value.isEmpty ?? true)) return;

    try {
      final service = await storageServiceWithKey(ref);
      final status = await service.getStatus();
      if (status.steamId != steamId) return;
      final floatsMap = await service.getInventoryFloats();

      // Merge into the state as it is now (prices may have changed during
      // the awaits) and drop the result if the user switched accounts.
      if (!ref.mounted || ref.read(steamIdProvider) != steamId) return;
      final current = state.asData?.value;
      if (current == null) return;

      final updatedItems = applyGcFloats(current, floatsMap);
      state = AsyncValue.data(updatedItems);
      _updateCache(updatedItems);
    } catch (e) {
      debugPrint('Failed to fetch inventory floats: $e');
    }
  }

  /// Fetches the inventory from Steam again. Your items stay on screen
  /// meanwhile, and stay if it fails. Returns what went wrong, or null.
  Future<String?> refresh() async {
    final steamId = ref.read(steamIdProvider);
    debugPrint('refresh() called, steamId: "$steamId"');
    if (steamId.isEmpty) {
      state = const AsyncValue.data([]);
      return null;
    }
    if (ref.read(inventoryFetchProgressProvider).isFetching) return null;
    try {
      final items = await _fetchFromSteam(steamId);
      if (ref.mounted) state = AsyncValue.data(items);
      return null;
    } catch (e, stack) {
      if (!ref.mounted) return null;
      if (state.asData?.value.isNotEmpty ?? false) return _describeError(e);
      // Nothing to keep on screen, so the error takes its place.
      state = AsyncValue.error(e, stack);
      return null;
    }
  }

  static String _describeError(Object e) => switch (e) {
    ClientException() || SocketException() || TimeoutException() =>
      'Could not reach Steam. Check your connection and try again.',
    FormatException(:final message) => message,
    _ => '$e'.replaceFirst('Exception: ', ''),
  };
}

/// Merges Game Coordinator floats (keyed by market hash name) into
/// [items]. A stack of identical items gets every copy's float, sorted,
/// and shows the best (lowest) one as its [CS2Item.floatValue].
List<CS2Item> applyGcFloats(
  List<CS2Item> items,
  Map<String, List<FloatData>> floatsByName,
) {
  return items.map((item) {
    final floats = floatsByName[item.marketHashName];
    if (floats == null || floats.isEmpty) return item;
    final sorted = floats.map((f) => f.floatValue).toList()..sort();
    return item.copyWith(floatValue: sorted.first, individualFloats: sorted);
  }).toList();
}

/// Provides only items in the main inventory (not in storage units).
final mainInventoryProvider = Provider<List<CS2Item>>((ref) {
  final itemsAsync = ref.watch(inventoryProvider);
  return itemsAsync.when(
    data: (items) => items.where((item) => item.location == 'inventory').toList(),
    loading: () => <CS2Item>[],
    error: (_, _) => <CS2Item>[],
  );
});

/// Provides storage units from the storage provider.
/// Used by the home screen for stats and portfolio values.
final storageUnitsProvider = Provider<List<StorageUnit>>((ref) {
  final storage = ref.watch(storageProvider);
  return storage.units;
});

/// All storage items flattened from all units.
final _storageItemsProvider = Provider<List<CS2Item>>((ref) {
  final units = ref.watch(storageUnitsProvider);
  return units.expand((u) => u.items).toList();
});

/// Everything you own, in the inventory and in storage units, with one entry
/// per item.
final ownedItemsProvider = Provider<List<CS2Item>>((ref) =>
    mergeItems([...ref.watch(mainInventoryProvider), ...ref.watch(_storageItemsProvider)]));

/// [items] with the same item in different places combined into one entry:
/// quantities add up, every copy keeps its float, and the newest prices win.
List<CS2Item> mergeItems(List<CS2Item> items) {
  final merged = <String, CS2Item>{};
  for (final item in items) {
    final other = merged[item.marketHashName];
    merged[item.marketHashName] = other == null ? item : _merge(other, item);
  }
  return merged.values.toList();
}

CS2Item _merge(CS2Item a, CS2Item b) {
  final aTime = a.pricedAt, bTime = b.pricedAt;
  final bIsNewer = bTime != null && (aTime == null || bTime.isAfter(aTime));
  final floats = [...a.individualFloats, ...b.individualFloats]..sort();
  return a.withPricesOf(a.currentPrice == 0 || bIsNewer ? b : a).copyWith(
    quantity: a.quantity + b.quantity,
    location: a.location == b.location ? null : 'inventory and storage',
    floatValue: floats.firstOrNull ?? a.floatValue ?? b.floatValue,
    individualFloats: floats,
  );
}

/// Inventory-only Steam Market value.
final inventorySteamValueProvider = Provider<double>((ref) {
  final items = ref.watch(mainInventoryProvider);
  return items.fold(0.0, (sum, item) => sum + (item.currentPrice * item.quantity));
});

/// Inventory-only CSFloat value.
final inventoryCsfloatValueProvider = Provider<double>((ref) {
  final items = ref.watch(mainInventoryProvider);
  return items.fold(0.0, (sum, item) {
    final price = item.csfloatPrice ?? item.currentPrice;
    return sum + (price * item.quantity);
  });
});

/// Inventory-only item count.
final inventoryItemCountProvider = Provider<int>((ref) {
  final items = ref.watch(mainInventoryProvider);
  return items.fold(0, (sum, item) => sum + item.quantity);
});

/// Total portfolio value across all items (Steam Market prices).
/// Includes both main inventory and storage units.
final portfolioValueProvider = Provider<double>((ref) {
  final invValue = ref.watch(inventorySteamValueProvider);
  final storageItems = ref.watch(_storageItemsProvider);
  final storValue = storageItems.fold(0.0, (sum, item) => sum + (item.currentPrice * item.quantity));
  return invValue + storValue;
});

/// What everything together gained or lost in the last 24 hours, or null while
/// no item's change is known. Items without one count as unchanged.
final portfolioChangeProvider = Provider<({double dollars, double percent})?>((ref) {
  final items = [...ref.watch(mainInventoryProvider), ...ref.watch(_storageItemsProvider)];
  if (items.every((item) => item.priceChange24h == null)) return null;
  final dollars = items.fold(
      0.0, (sum, item) => sum + item.dollarChangeOver(PricePeriod.day) * item.quantity);
  final before = ref.watch(portfolioValueProvider) - dollars;
  return (dollars: dollars, percent: before > 0 ? dollars / before * 100 : 0);
});

/// Total portfolio value using CSFloat prices where available.
/// Includes both main inventory and storage units.
final csfloatPortfolioValueProvider = Provider<double>((ref) {
  final invValue = ref.watch(inventoryCsfloatValueProvider);
  final storageItems = ref.watch(_storageItemsProvider);
  final storValue = storageItems.fold(0.0, (sum, item) {
    final price = item.csfloatPrice ?? item.currentPrice;
    return sum + (price * item.quantity);
  });
  return invValue + storValue;
});

/// What [items] would sell for on Buff163, using the Steam price for those not
/// listed there. Null if none are.
double? buffValueOf(Iterable<CS2Item> items) {
  if (items.every((item) => item.buffPrice == null)) return null;
  return items.fold<double>(
      0, (sum, item) => sum + (item.buffPrice ?? item.currentPrice) * item.quantity);
}

/// Total portfolio value using Buff163 prices, or null without any.
final buffPortfolioValueProvider = Provider<double?>((ref) =>
    buffValueOf([...ref.watch(mainInventoryProvider), ...ref.watch(_storageItemsProvider)]));

/// Total number of items (counting quantities).
/// Includes both main inventory and storage units.
///
/// For storage units whose contents haven't been fetched yet (loaded
/// from cache but never expanded), falls back to the GC-reported
/// `itemCount` so the home total isn't misleadingly low when units
/// haven't been opened.
final totalItemCountProvider = Provider<int>((ref) {
  final invCount = ref.watch(inventoryItemCountProvider);
  final units = ref.watch(storageUnitsProvider);
  final storCount = units.fold<int>(0, (sum, u) {
    if (u.items.isNotEmpty) {
      return sum + u.items.fold<int>(0, (s, i) => s + i.quantity);
    }
    return sum + u.itemCount;
  });
  return invCount + storCount;
});

/// The item types you own, for the Top Movers filter chips. "All" means no
/// filter.
final moverCategoriesProvider = Provider<List<String>>((ref) {
  final types = ref.watch(ownedItemsProvider).map((i) => i.weaponType);
  final selected = ref.watch(moversFilterProvider).category;
  return ['All', ...filterOptions(steamItemTypes, types, {selected})];
});

/// Filter/sort state for the home "Top Movers" section.
class MoversFilter {
  /// How far back to compare prices.
  final PricePeriod period;

  /// Exclude items priced below this (kills penny-rounding noise like a
  /// $0.03 graffiti showing +33%).
  final double minPrice;

  /// false = rank by percent change; true = rank by dollar change.
  final bool rankByDollar;

  /// 'All' or a CS2Item.weaponType to narrow to one category.
  final String category;

  const MoversFilter({
    this.period = PricePeriod.day,
    this.minPrice = 1.0,
    this.rankByDollar = false,
    this.category = 'All',
  });

  MoversFilter copyWith({
    PricePeriod? period,
    double? minPrice,
    bool? rankByDollar,
    String? category,
  }) {
    return MoversFilter(
      period: period ?? this.period,
      minPrice: minPrice ?? this.minPrice,
      rankByDollar: rankByDollar ?? this.rankByDollar,
      category: category ?? this.category,
    );
  }
}

/// Everything but the category is remembered between launches.
class MoversFilterNotifier extends Notifier<MoversFilter> {
  @override
  MoversFilter build() {
    final saved = ref.watch(preferencesProvider);
    return MoversFilter(
      period: saved.readEnum('moversPeriod', PricePeriod.values, or: PricePeriod.day),
      minPrice: saved.readDouble('moversMinPrice', or: 1),
      rankByDollar: saved.readBool('moversRankByDollar', or: false),
    );
  }

  void setPeriod(PricePeriod v) {
    state = state.copyWith(period: v);
    ref.read(preferencesProvider).writeEnum('moversPeriod', v);
  }

  void setMinPrice(double v) {
    state = state.copyWith(minPrice: v);
    ref.read(preferencesProvider).write('moversMinPrice', v);
  }

  void setRankByDollar(bool v) {
    state = state.copyWith(rankByDollar: v);
    ref.read(preferencesProvider).write('moversRankByDollar', v);
  }

  void setCategory(String v) => state = state.copyWith(category: v);
}

final moversFilterProvider =
    NotifierProvider<MoversFilterNotifier, MoversFilter>(MoversFilterNotifier.new);

/// True if anything you own has moved in any period. Decides whether to show
/// the Top Movers section (and its controls) at all.
final hasMoverDataProvider = Provider<bool>((ref) => ref.watch(ownedItemsProvider).any(
    (item) => PricePeriod.values.any((period) => (item.changeOver(period) ?? 0) != 0)));

/// The 5 items that gained the most over the chosen period, by % or by $.
final topGainersProvider = Provider<List<CS2Item>>((ref) => _topMovers(ref, direction: 1));

/// The 5 items that lost the most over the chosen period, by % or by $.
final topLosersProvider = Provider<List<CS2Item>>((ref) => _topMovers(ref, direction: -1));

List<CS2Item> _topMovers(Ref ref, {required int direction}) {
  final filter = ref.watch(moversFilterProvider);
  // Positive if the item moved in the wanted direction.
  double move(CS2Item item) => direction * (filter.rankByDollar
      ? item.dollarChangeOver(filter.period)
      : item.changeOver(filter.period) ?? 0);

  final movers = ref.watch(ownedItemsProvider).where((item) =>
      item.currentPrice >= filter.minPrice &&
      (filter.category == 'All' || item.weaponType == filter.category) &&
      move(item) > 0).toList()
    ..sort((a, b) => move(b).compareTo(move(a)));
  return movers.take(5).toList();
}
