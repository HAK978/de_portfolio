import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../models/cs2_item.dart';
import '../services/csfloat_service.dart';
import '../services/price_service.dart';
import '../services/secure_setting.dart';
import '../utils/errors.dart';
import 'inventory_provider.dart';
import 'storage_provider.dart';

/// Service instance for fetching prices.
final priceServiceProvider = Provider<PriceService>((ref) {
  return PriceService();
});

/// Tracks the state of a batch price fetch operation.
///
/// This is NOT an AsyncNotifierProvider because we need more granular
/// control — we want to track progress (fetched/total), not just
/// loading/done. So we use a regular NotifierProvider with a custom
/// state class that holds the progress info.
class PriceFetchState {
  final bool isFetching;
  final int fetched;
  final int total;

  /// How many of the [fetched] items have a price.
  final int priced;
  final String currentItem;
  final String? error;

  const PriceFetchState({
    this.isFetching = false,
    this.fetched = 0,
    this.total = 0,
    this.priced = 0,
    this.currentItem = '',
    this.error,
  });

  PriceFetchState copyWith({
    bool? isFetching,
    int? fetched,
    int? total,
    int? priced,
    String? currentItem,
    String? error,
  }) {
    return PriceFetchState(
      isFetching: isFetching ?? this.isFetching,
      fetched: fetched ?? this.fetched,
      total: total ?? this.total,
      priced: priced ?? this.priced,
      currentItem: currentItem ?? this.currentItem,
      error: error,
    );
  }

  double get percent => total > 0 ? fetched / total : 0;
  bool get isDone => !isFetching && fetched > 0 && fetched >= total;
}

/// The distinct names to ask a market about, leaving out items that have none.
List<String> getMarketableNames(List<CS2Item> items) => {
  for (final item in items)
    if (!item.isUnsellable) item.marketHashName,
}.toList();

final priceFetchProvider =
    NotifierProvider<PriceFetchNotifier, PriceFetchState>(
  PriceFetchNotifier.new,
);

class PriceFetchNotifier extends Notifier<PriceFetchState> {
  StreamSubscription<PriceFetchProgress>? _subscription;

  @override
  PriceFetchState build() => const PriceFetchState();

  /// Starts fetching prices for all unique items in the inventory.
  ///
  /// This listens to the Stream from PriceService and updates the
  /// state on each progress event. When the stream completes, it
  /// merges the fetched prices into the inventory items.
  void fetchPrices() {
    // Don't start if already fetching
    if (state.isFetching) return;

    final items = ref.read(inventoryProvider).when(
      data: (items) => items,
      loading: () => <CS2Item>[],
      error: (_, _) => <CS2Item>[],
    );
    if (items.isEmpty) {
      state = state.copyWith(error: 'No inventory loaded');
      return;
    }

    // Get unique marketable item names (skip non-tradeable items)
    final uniqueNames = getMarketableNames(items);
    debugPrint('Starting price fetch for ${uniqueNames.length} marketable items');

    state = PriceFetchState(
      isFetching: true,
      total: uniqueNames.length,
      currentItem: 'Starting...',
    );

    // Pre-compute the storage tail's total so the unified progress bar
    // on home doesn't jump partway through. Use unique hash names per
    // unit to match what the storage fetcher actually iterates over.
    final storageTotal = ref.read(storageProvider).units.fold<int>(
        0,
        (sum, u) =>
            sum + u.items.map((i) => i.marketHashName).toSet().length);
    ref.read(storageProvider.notifier).seedSteamBatchTotal(storageTotal);

    final service = ref.read(priceServiceProvider);

    _subscription = service.fetchPrices(uniqueNames).listen(
      (progress) {
        state = state.copyWith(
          fetched: progress.fetched,
          total: progress.total,
          priced: progress.prices.length,
          currentItem: progress.currentItem,
        );

        // Merge prices into inventory on each update so the UI
        // updates progressively — persist:false skips disk/cloud writes
        ref.read(inventoryProvider.notifier).updatePrices(progress.prices, persist: false);
      },
      onDone: () {
        debugPrint('Price fetch complete: ${state.fetched}/${state.total}');
        ref.read(inventoryProvider.notifier).persistCurrentState();
        if (state.priced > 0) ref.read(lastOwnFetchProvider.notifier).markNow();
        state = state.copyWith(isFetching: false);
        _subscription = null;
        // Also refresh Steam prices for all loaded storage units
        ref.read(storageProvider.notifier).fetchAllStorageSteamPrices();
      },
      // Otherwise onDone runs as well, which clears the error again.
      cancelOnError: true,
      onError: (error) {
        debugPrint('Price fetch error: $error');
        ref.read(inventoryProvider.notifier).persistCurrentState(); // what it did get
        state = state.copyWith(
          isFetching: false,
          error: describeError(error),
        );
        _subscription = null;
      },
    );
  }

  /// Stops an in-progress price fetch.
  void cancel() {
    _subscription?.cancel();
    _subscription = null;
    state = state.copyWith(isFetching: false);
  }
}

/// When you last fetched prices yourself, or null if you never have.
final lastOwnFetchProvider =
    NotifierProvider<LastOwnFetchNotifier, DateTime?>(LastOwnFetchNotifier.new);

class LastOwnFetchNotifier extends Notifier<DateTime?> {
  @override
  DateTime? build() {
    _load();
    return null;
  }

  Future<File> get _file async =>
      File('${(await getApplicationDocumentsDirectory()).path}/last_price_fetch.txt');

  Future<void> _load() async {
    try {
      final saved = int.parse(await (await _file).readAsString());
      // A fetch that finished in the meantime is newer.
      if (ref.mounted) state ??= DateTime.fromMillisecondsSinceEpoch(saved);
    } catch (_) {
      // Never fetched.
    }
  }

  Future<void> markNow() async {
    final now = DateTime.now();
    state = now;
    try {
      await (await _file).writeAsString('${now.millisecondsSinceEpoch}');
    } catch (e) {
      debugPrint('Could not save the last fetch time: $e');
    }
  }
}

/// True if Steam Market is being fetched anywhere (inventory or storage).
final steamFetchInProgressProvider = Provider<bool>((ref) {
  final inventoryFetching = ref.watch(priceFetchProvider).isFetching;
  final storageFetching = ref.watch(storageProvider).pricingCaskets
      .any((key) => key.endsWith('_steam'));
  return inventoryFetching || storageFetching;
});

/// True if CSFloat is being fetched anywhere (inventory or storage).
final csfloatFetchInProgressProvider = Provider<bool>((ref) {
  final inventoryFetching = ref.watch(csfloatFetchProvider).isFetching;
  final storageFetching = ref.watch(storageProvider).pricingCaskets
      .any((key) => key.endsWith('_csfloat'));
  return inventoryFetching || storageFetching;
});

/// True if any price fetch is in progress — used to disable storage unit
/// fetch buttons (which trigger both Steam and CSFloat simultaneously).
final anyPriceFetchInProgressProvider = Provider<bool>((ref) {
  return ref.watch(steamFetchInProgressProvider) ||
      ref.watch(csfloatFetchInProgressProvider);
});

// ── CSFloat pricing ─────────────────────────────────────────

/// CSFloat API key — set from settings or loaded from disk.
final csfloatApiKeyProvider = NotifierProvider<CsfloatApiKeyNotifier, String>(
  CsfloatApiKeyNotifier.new,
);

/// The CSFloat API key lives in secure storage, not a plaintext file.
class CsfloatApiKeyNotifier extends SecureSettingNotifier {
  @override
  SecureSetting get setting => Secrets.csfloatApiKey;
}

final csfloatServiceProvider = Provider<CsfloatService>((ref) {
  final apiKey = ref.watch(csfloatApiKeyProvider);
  return CsfloatService(apiKey: apiKey.isNotEmpty ? apiKey : null);
});

final csfloatFetchProvider =
    NotifierProvider<CsfloatFetchNotifier, PriceFetchState>(
  CsfloatFetchNotifier.new,
);

class CsfloatFetchNotifier extends Notifier<PriceFetchState> {
  StreamSubscription<PriceFetchProgress>? _subscription;

  @override
  PriceFetchState build() => const PriceFetchState();

  Future<void> fetchPrices() async {
    if (state.isFetching) return;

    final items = ref.read(inventoryProvider).when(
      data: (items) => items,
      loading: () => <CS2Item>[],
      error: (_, _) => <CS2Item>[],
    );
    if (items.isEmpty) {
      state = state.copyWith(error: 'No inventory loaded');
      return;
    }

    // The key loads from secure storage at startup. If a fetch starts
    // before that finishes, wait for the load instead of failing.
    var apiKey = ref.read(csfloatApiKeyProvider);
    if (apiKey.isEmpty) {
      state = const PriceFetchState(
        isFetching: true,
        total: 0,
        currentItem: 'Loading API key...',
      );
      await ref.read(csfloatApiKeyProvider.notifier).loaded;
      apiKey = ref.read(csfloatApiKeyProvider);
      if (apiKey.isEmpty) {
        state = const PriceFetchState(
          error: 'CSFloat API key not set — add it in Settings',
        );
        return;
      }
    }

    final uniqueNames = getMarketableNames(items);

    state = PriceFetchState(
      isFetching: true,
      total: uniqueNames.length,
      currentItem: 'Starting...',
    );

    // Pre-seed storage tail total so the unified bar doesn't jump.
    final storageTotal = ref.read(storageProvider).units.fold<int>(
        0,
        (sum, u) =>
            sum + u.items.map((i) => i.marketHashName).toSet().length);
    ref.read(storageProvider.notifier).seedCsfloatBatchTotal(storageTotal);

    // Re-read service now that key is guaranteed loaded
    final service = ref.read(csfloatServiceProvider);

    _subscription = service.fetchPrices(uniqueNames).listen(
      (progress) {
        state = state.copyWith(
          fetched: progress.fetched,
          total: progress.total,
          priced: progress.prices.length,
          currentItem: progress.currentItem,
        );
        ref.read(inventoryProvider.notifier).updateCsfloatPrices(progress.prices, persist: false);
      },
      onDone: () {
        debugPrint('CSFloat fetch complete: ${state.fetched}/${state.total}');
        ref.read(inventoryProvider.notifier).persistCurrentState();
        state = state.copyWith(isFetching: false);
        _subscription = null;
        // Also refresh CSFloat prices for all loaded storage units
        ref.read(storageProvider.notifier).fetchAllStorageCsfloatPrices();
      },
      // Otherwise onDone runs as well, which clears the error again.
      cancelOnError: true,
      onError: (error) {
        debugPrint('CSFloat fetch error: $error');
        ref.read(inventoryProvider.notifier).persistCurrentState(); // what it did get
        state = state.copyWith(
          isFetching: false,
          error: describeError(error, service: 'CSFloat'),
        );
        _subscription = null;
      },
    );
  }

  void cancel() {
    _subscription?.cancel();
    _subscription = null;
    state = state.copyWith(isFetching: false);
  }
}
