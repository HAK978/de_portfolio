import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/cs2_item.dart';
import '../services/firestore_service.dart';
import 'auth_provider.dart';

/// One run of the server's price refresh, which happens every 4 hours.
class ServerPrices {
  ServerPrices({required DateTime refreshedAt, required this.byName})
      // Items save this as whole milliseconds. Matching that keeps the same
      // run from looking newer than the prices it already set.
      : refreshedAt = DateTime.fromMillisecondsSinceEpoch(refreshedAt.millisecondsSinceEpoch);

  final DateTime refreshedAt;

  /// Prices by market hash name.
  final Map<String, ServerPriceData> byName;

  /// [item] with the server's prices, or the same object if nothing changes.
  ///
  /// A price you fetched yourself after this run is newer, so it stays.
  CS2Item applyTo(CS2Item item) {
    final server = byName[item.marketHashName];
    if (server == null) return item;

    final pricedAt = item.pricedAt;
    final isNewer = pricedAt == null || refreshedAt.isAfter(pricedAt);
    final updated = item.copyWith(
      currentPrice: isNewer || item.currentPrice == 0 ? server.currentPrice : null,
      csfloatPrice: isNewer || item.csfloatPrice == null ? server.csfloatPrice : null,
      pricedAt: isNewer ? refreshedAt : null,
      // Only the server tracks these.
      buffPrice: server.buffPrice,
      priceChange24h: server.priceChange24h,
      priceChange7d: server.priceChange7d,
      priceChange30d: server.priceChange30d,
    );
    return updated.hasSamePricesAs(item) ? item : updated;
  }

  /// [items] with the server's prices, or the same list if nothing changes.
  List<CS2Item> applyToAll(List<CS2Item> items) {
    final updated = items.map(applyTo).toList();
    for (var i = 0; i < items.length; i++) {
      if (!identical(updated[i], items[i])) return updated;
    }
    return items;
  }
}

/// The server's latest prices, or null until they're loaded.
///
/// The inventory and the storage units listen to this, and also read it when
/// they finish loading, so it doesn't matter which one is ready first.
final serverPricesProvider =
    NotifierProvider<ServerPricesNotifier, ServerPrices?>(ServerPricesNotifier.new);

class ServerPricesNotifier extends Notifier<ServerPrices?> {
  Future<void>? _refreshing;

  @override
  ServerPrices? build() {
    // Runs at startup once the saved sign-in is restored, and on every sign-in.
    final isLoggedIn = ref.watch(authProvider.select((auth) => auth.isLoggedIn));
    if (isLoggedIn) Future.microtask(refresh);
    return null;
  }

  /// Downloads the prices if the server refreshed them since last time.
  /// Otherwise it's a single small read, so it's fine to call often.
  Future<void> refresh() => _refreshing ??= _refresh().whenComplete(() => _refreshing = null);

  Future<void> _refresh() async {
    try {
      final firestore = ref.read(firestoreServiceProvider);
      if (!firestore.isAuthenticated) return;
      final refreshedAt = await firestore.loadPriceRefreshTime();
      if (!ref.mounted || refreshedAt == null) return;
      if (refreshedAt.millisecondsSinceEpoch == state?.refreshedAt.millisecondsSinceEpoch) return;

      final byName = await firestore.loadServerPrices();
      if (!ref.mounted || byName.isEmpty) return;
      state = ServerPrices(refreshedAt: refreshedAt, byName: byName);
    } catch (e) {
      debugPrint('Could not load server prices: $e');
    }
  }
}
