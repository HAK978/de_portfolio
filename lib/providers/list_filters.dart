import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/cs2_item.dart';
import 'preferences_provider.dart';

/// How the Inventory and Storage lists can be sorted.
enum SortOption {
  priceDesc('Price: High to Low'),
  priceAsc('Price: Low to High'),
  csfloatDesc('CSFloat: High to Low'),
  csfloatAsc('CSFloat: Low to High'),
  buffDesc('Buff163: High to Low'),
  buffAsc('Buff163: Low to High'),
  savingsDesc('Best Deal (Steam vs CF)'),
  savingsRevDesc('Best Deal (CF vs Steam)'),
  nameAsc('Name: A-Z'),
  quantityDesc('Quantity: Most'),
  changeDesc('24h Change: Best');

  const SortOption(this.label);
  final String label;

  int compare(CS2Item a, CS2Item b) => switch (this) {
    priceDesc => b.currentPrice.compareTo(a.currentPrice),
    priceAsc => a.currentPrice.compareTo(b.currentPrice),
    csfloatDesc => _highFirst(a.csfloatPrice, b.csfloatPrice),
    csfloatAsc => _lowFirst(a.csfloatPrice, b.csfloatPrice),
    buffDesc => _highFirst(a.buffPrice, b.buffPrice),
    buffAsc => _lowFirst(a.buffPrice, b.buffPrice),
    savingsDesc => _saving(b.currentPrice, b.csfloatPrice).compareTo(_saving(a.currentPrice, a.csfloatPrice)),
    savingsRevDesc => _saving(b.csfloatPrice, b.currentPrice).compareTo(_saving(a.csfloatPrice, a.currentPrice)),
    nameAsc => a.name.compareTo(b.name),
    quantityDesc => b.quantity.compareTo(a.quantity),
    changeDesc => (b.priceChange24h ?? 0).compareTo(a.priceChange24h ?? 0),
  };

  // Items without that price go last either way.
  static int _highFirst(double? a, double? b) => (b ?? 0).compareTo(a ?? 0);
  static int _lowFirst(double? a, double? b) =>
      (a ?? double.infinity).compareTo(b ?? double.infinity);

  /// How much cheaper [other] is than [price], as a fraction. -1, below any
  /// real saving, if either is unknown.
  static double _saving(double? price, double? other) =>
      price == null || other == null || price <= 0 ? -1 : (price - other) / price;
}

enum PriceRange {
  under1('Under \$1', 0, 1),
  under10('\$1 - \$10', 1, 10),
  under50('\$10 - \$50', 10, 50),
  under200('\$50 - \$200', 50, 200),
  over200('\$200+', 200, double.infinity);

  const PriceRange(this.label, this.min, this.max);
  final String label;
  final double min;
  final double max;

  bool contains(double price) => price >= min && price < max;
}

/// [values] with [value] added, or removed if it was there.
Set<String> toggled(Set<String> values, String value) =>
    values.contains(value) ? ({...values}..remove(value)) : {...values, value};

/// What a list of your items shows, and in which order. An empty set or null
/// lets everything through.
class ListFilters {
  const ListFilters({
    this.query = '',
    this.sort = SortOption.priceDesc,
    this.rarities = const {},
    this.types = const {},
    this.wears = const {},
    this.collections = const {},
    this.priceRange,
  });

  final String query;
  final SortOption sort;
  final Set<String> rarities;
  final Set<String> types;
  final Set<String> wears;
  final Set<String> collections;
  final PriceRange? priceRange;

  /// Whether any filter is on, not counting the search text.
  bool get isActive =>
      rarities.isNotEmpty ||
      types.isNotEmpty ||
      wears.isNotEmpty ||
      collections.isNotEmpty ||
      priceRange != null;

  List<CS2Item> apply(Iterable<CS2Item> items) {
    final text = query.toLowerCase();
    bool allows(Set<String> chosen, String? value) => chosen.isEmpty || chosen.contains(value);
    return items
        .where((item) =>
            item.name.toLowerCase().contains(text) &&
            allows(rarities, item.rarity) &&
            allows(types, item.weaponType) &&
            allows(wears, item.wear) &&
            allows(collections, item.collection) &&
            (priceRange?.contains(item.currentPrice) ?? true))
        .toList()
      ..sort(sort.compare);
  }

  ListFilters copyWith({
    String? query,
    SortOption? sort,
    Set<String>? rarities,
    Set<String>? types,
    Set<String>? wears,
    Set<String>? collections,
    PriceRange? Function()? priceRange,
  }) =>
      ListFilters(
        query: query ?? this.query,
        sort: sort ?? this.sort,
        rarities: rarities ?? this.rarities,
        types: types ?? this.types,
        wears: wears ?? this.wears,
        collections: collections ?? this.collections,
        priceRange: priceRange == null ? this.priceRange : priceRange(),
      );
}

typedef ListFiltersProvider = NotifierProvider<ListFiltersNotifier, ListFilters>;

/// Each list has its own, so a filter on one doesn't affect the other.
final ListFiltersProvider inventoryFiltersProvider =
    NotifierProvider(() => ListFiltersNotifier('inventorySort'));
final ListFiltersProvider storageFiltersProvider =
    NotifierProvider(() => ListFiltersNotifier('storageSort'));

/// Only the sorting is remembered between launches, under [_sortKey].
class ListFiltersNotifier extends Notifier<ListFilters> {
  ListFiltersNotifier(this._sortKey);
  final String _sortKey;

  @override
  ListFilters build() => ListFilters(
        sort: ref.watch(preferencesProvider)
            .readEnum(_sortKey, SortOption.values, or: SortOption.priceDesc),
      );

  void search(String query) => state = state.copyWith(query: query);

  void sortBy(SortOption sort) {
    state = state.copyWith(sort: sort);
    ref.read(preferencesProvider).writeEnum(_sortKey, sort);
  }

  void toggleRarity(String v) => state = state.copyWith(rarities: toggled(state.rarities, v));
  void toggleType(String v) => state = state.copyWith(types: toggled(state.types, v));
  void toggleWear(String v) => state = state.copyWith(wears: toggled(state.wears, v));
  void toggleCollection(String v) => state = state.copyWith(collections: toggled(state.collections, v));
  void clearCollections() => state = state.copyWith(collections: {});
  void setPriceRange(PriceRange? range) => state = state.copyWith(priceRange: () => range);

  /// Turns every filter off, but keeps the search text and the sorting.
  void clear() => state = ListFilters(query: state.query, sort: state.sort);
}

/// A set of chosen values, for one filter in Search.
class ChosenValuesNotifier extends Notifier<Set<String>> {
  @override
  Set<String> build() => {};
  void toggle(String value) => state = toggled(state, value);
  void clear() => state = {};
}
