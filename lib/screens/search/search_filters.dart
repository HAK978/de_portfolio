part of 'search_screen.dart';

/// Holds the current search query for the Search tab.
final searchCatalogQueryProvider =
    NotifierProvider<SearchCatalogQueryNotifier, String>(
  SearchCatalogQueryNotifier.new,
);

class SearchCatalogQueryNotifier extends Notifier<String> {
  @override
  String build() => '';
  void set(String value) => state = value;
}

// ── Filter state providers ───────────────────────────────────────
//
// Intentionally separate from the inventory's filter providers so
// filters set on one tab don't bleed into the other.

final searchRarityFilterProvider =
    NotifierProvider<ChosenValuesNotifier, Set<String>>(ChosenValuesNotifier.new);

final searchWeaponTypeFilterProvider =
    NotifierProvider<ChosenValuesNotifier, Set<String>>(ChosenValuesNotifier.new);

final searchWearFilterProvider =
    NotifierProvider<ChosenValuesNotifier, Set<String>>(ChosenValuesNotifier.new);

final searchCollectionFilterProvider =
    NotifierProvider<ChosenValuesNotifier, Set<String>>(ChosenValuesNotifier.new);

/// Quality filter: any subset of {'Normal', 'StatTrak', 'Souvenir'}.
/// An empty set means "any quality". 'Normal' = not StatTrak and not
/// Souvenir — non-skin items (stickers, cases, agents, etc.) fall into
/// this bucket since they carry neither flag.
final searchQualityFilterProvider =
    NotifierProvider<ChosenValuesNotifier, Set<String>>(ChosenValuesNotifier.new);

/// Container subtype filter: any subset of [_containerTypes]. When
/// set (or capsule filter set), the result is narrowed to containers
/// matching one of the selected subtypes or specific capsules.
final searchContainerTypeFilterProvider =
    NotifierProvider<ChosenValuesNotifier, Set<String>>(ChosenValuesNotifier.new);

/// Set of specific capsule market_hash_names the user has picked.
final searchCapsuleFilterProvider =
    NotifierProvider<ChosenValuesNotifier, Set<String>>(ChosenValuesNotifier.new);

/// Whether any filter is on.
final hasSearchFiltersProvider = Provider<bool>((ref) =>
    ref.watch(searchRarityFilterProvider).isNotEmpty ||
    ref.watch(searchWeaponTypeFilterProvider).isNotEmpty ||
    ref.watch(searchWearFilterProvider).isNotEmpty ||
    ref.watch(searchCollectionFilterProvider).isNotEmpty ||
    ref.watch(searchQualityFilterProvider).isNotEmpty ||
    ref.watch(searchContainerTypeFilterProvider).isNotEmpty ||
    ref.watch(searchCapsuleFilterProvider).isNotEmpty);

void clearSearchFilters(WidgetRef ref) {
  ref.read(searchRarityFilterProvider.notifier).clear();
  ref.read(searchWeaponTypeFilterProvider.notifier).clear();
  ref.read(searchWearFilterProvider.notifier).clear();
  ref.read(searchCollectionFilterProvider.notifier).clear();
  ref.read(searchQualityFilterProvider.notifier).clear();
  ref.read(searchContainerTypeFilterProvider.notifier).clear();
  ref.read(searchCapsuleFilterProvider.notifier).clear();
}

/// Opens the Search tab on [item]'s skin, in every wear and with and without
/// StatTrak or Souvenir.
void searchOtherWears(BuildContext context, WidgetRef ref, CS2Item item) {
  clearSearchFilters(ref);
  ref.read(searchCatalogQueryProvider.notifier).set(
      item.name.replaceFirst('StatTrak™ ', '').replaceFirst('Souvenir ', ''));
  context.go('/search');
}

/// Every capsule present in the loaded catalog, sorted by name.
final availableCapsulesProvider = Provider<List<String>>((ref) {
  final items = _currentCatalogItems(ref);
  final set = <String>{};
  for (final item in items) {
    if (item.weaponType != 'Container') continue;
    if (!_isCapsule(item.marketHashName)) continue;
    set.add(item.marketHashName);
  }
  return set.toList()..sort();
});

/// Sort options applicable to the Search catalog. 24h change and
/// quantity don't apply (search items have no owned quantity, and
/// catalog entries have no historical price state).
enum SearchSortOption {
  relevance('Catalog Order'),
  priceDesc('Price: High to Low'),
  priceAsc('Price: Low to High'),
  csfloatDesc('CSFloat: High to Low'),
  csfloatAsc('CSFloat: Low to High'),
  savingsDesc('Best Deal (Steam vs CF)'),
  savingsRevDesc('Best Deal (CF vs Steam)'),
  nameAsc('Name: A-Z'),
  nameDesc('Name: Z-A');

  final String label;
  const SearchSortOption(this.label);
}

final searchSortProvider =
    NotifierProvider<SearchSortNotifier, SearchSortOption>(
  SearchSortNotifier.new,
);

class SearchSortNotifier extends Notifier<SearchSortOption> {
  static const _key = 'searchSort';

  @override
  SearchSortOption build() => ref.watch(preferencesProvider)
      .readEnum(_key, SearchSortOption.values, or: SearchSortOption.relevance);

  void set(SearchSortOption v) {
    state = v;
    ref.read(preferencesProvider).writeEnum(_key, v);
  }
}

// ── Derived option lists ─────────────────────────────────────────
//
// Options for each filter are computed from the loaded catalog so
// new item types (e.g. ByMykel adds a new rarity or category) show up
// automatically. Recomputes only when the catalog changes.

final availableSearchRaritiesProvider = Provider<List<String>>((ref) {
  final items = _currentCatalogItems(ref);
  final set = <String>{for (final i in items) i.rarity};
  return set.toList()..sort();
});

final availableSearchWeaponTypesProvider = Provider<List<String>>((ref) {
  final items = _currentCatalogItems(ref);
  final set = <String>{for (final i in items) i.weaponType};
  return set.toList()..sort();
});

final availableSearchWearsProvider = Provider<List<String>>((ref) {
  final items = _currentCatalogItems(ref);
  final set = <String>{};
  for (final i in items) {
    final w = i.wear;
    if (w != null) set.add(w);
  }
  // Present in CS2's natural wear order (FN → BS).
  final ordered = [for (final w in steamWears) if (set.remove(w)) w];
  ordered.addAll(set.toList()..sort());
  return ordered;
});

final availableSearchCollectionsProvider = Provider<List<String>>((ref) {
  final items = _currentCatalogItems(ref);
  final set = <String>{};
  for (final i in items) {
    final c = i.collection;
    if (c != null && c.isNotEmpty) set.add(c);
  }
  return set.toList()..sort();
});

List<CS2Item> _currentCatalogItems(Ref ref) {
  final async = ref.watch(cs2DatabaseProvider);
  return async.when(
    data: (d) => d,
    loading: () => <CS2Item>[],
    error: (_, _) => <CS2Item>[],
  );
}

/// Filtered + sorted + capped result list. Returns an empty list when
/// there's no query and no active filter — the UI falls back to
/// "Recent" in that case.
///
/// Filter pass is uncapped so that sort operates on the full matching
/// pool (otherwise a price-based sort could miss items). The cap is
/// applied last, after sorting.
final filteredSearchResultsProvider = Provider<List<CS2Item>>((ref) {
  final items = _currentCatalogItems(ref);
  final query = ref.watch(searchCatalogQueryProvider).trim().toLowerCase();
  final rarity = ref.watch(searchRarityFilterProvider);
  final weapon = ref.watch(searchWeaponTypeFilterProvider);
  final wear = ref.watch(searchWearFilterProvider);
  final collection = ref.watch(searchCollectionFilterProvider);
  final quality = ref.watch(searchQualityFilterProvider);
  final containerType = ref.watch(searchContainerTypeFilterProvider);
  final capsules = ref.watch(searchCapsuleFilterProvider);
  final sort = ref.watch(searchSortProvider);
  final prices = ref.watch(searchPricesProvider);

  final tokens =
      query.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();

  if (tokens.isEmpty && !ref.watch(hasSearchFiltersProvider)) return const [];

  final out = <CS2Item>[];
  for (final item in items) {
    if (tokens.isNotEmpty) {
      final hay = item.marketHashName.toLowerCase();
      if (!tokens.every(hay.contains)) continue;
    }
    if (rarity.isNotEmpty && !rarity.contains(item.rarity)) continue;
    if (weapon.isNotEmpty && !weapon.contains(item.weaponType)) continue;
    if (wear.isNotEmpty) {
      final w = item.wear;
      if (w == null || !wear.contains(w)) continue;
    }
    if (collection.isNotEmpty) {
      final c = item.collection;
      if (c == null || !collection.contains(c)) continue;
    }
    if (quality.isNotEmpty) {
      final q = item.isStatTrak
          ? 'StatTrak'
          : item.isSouvenir
              ? 'Souvenir'
              : 'Normal';
      if (!quality.contains(q)) continue;
    }
    if (containerType.isNotEmpty || capsules.isNotEmpty) {
      if (item.weaponType != 'Container') continue;
      final name = item.marketHashName;
      final matchesType =
          (containerType.contains('Weapon Cases') && _isWeaponCase(name)) ||
              (containerType.contains('Souvenir Packages') &&
                  _isSouvenirPackage(name));
      final matchesCapsule = capsules.contains(name);
      if (!matchesType && !matchesCapsule) continue;
    }
    out.add(item);
  }

  _applySort(out, sort, prices);

  if (out.length > _maxResults) return out.sublist(0, _maxResults);
  return out;
});

/// Sort helper. Items with missing prices sink to the bottom for
/// price-based sorts so the user can still see prioritized results as
/// prices stream in.
void _applySort(
  List<CS2Item> items,
  SearchSortOption sort,
  SearchPrices prices,
) {
  int cmpNullable(double? a, double? b, {required bool desc}) {
    if (a == null && b == null) return 0;
    if (a == null) return 1;
    if (b == null) return -1;
    return desc ? b.compareTo(a) : a.compareTo(b);
  }

  double? savings(CS2Item i, {required bool reverse}) {
    final s = prices.steam[i.marketHashName];
    final c = prices.csfloat[i.marketHashName];
    if (s == null || c == null) return null;
    if (reverse) {
      if (c <= 0) return null;
      return (c - s) / c;
    }
    if (s <= 0) return null;
    return (s - c) / s;
  }

  switch (sort) {
    case SearchSortOption.relevance:
      break;
    case SearchSortOption.priceDesc:
      items.sort((a, b) => cmpNullable(
            prices.steam[a.marketHashName],
            prices.steam[b.marketHashName],
            desc: true,
          ));
    case SearchSortOption.priceAsc:
      items.sort((a, b) => cmpNullable(
            prices.steam[a.marketHashName],
            prices.steam[b.marketHashName],
            desc: false,
          ));
    case SearchSortOption.csfloatDesc:
      items.sort((a, b) => cmpNullable(
            prices.csfloat[a.marketHashName],
            prices.csfloat[b.marketHashName],
            desc: true,
          ));
    case SearchSortOption.csfloatAsc:
      items.sort((a, b) => cmpNullable(
            prices.csfloat[a.marketHashName],
            prices.csfloat[b.marketHashName],
            desc: false,
          ));
    case SearchSortOption.savingsDesc:
      items.sort((a, b) => cmpNullable(
            savings(a, reverse: false),
            savings(b, reverse: false),
            desc: true,
          ));
    case SearchSortOption.savingsRevDesc:
      items.sort((a, b) => cmpNullable(
            savings(a, reverse: true),
            savings(b, reverse: true),
            desc: true,
          ));
    case SearchSortOption.nameAsc:
      items.sort((a, b) => a.marketHashName.compareTo(b.marketHashName));
    case SearchSortOption.nameDesc:
      items.sort((a, b) => b.marketHashName.compareTo(a.marketHashName));
  }
}

/// Max number of rows to render at once — prevents the ListView
/// from trying to build 30k+ widgets when the query is very short.
const _maxResults = 200;

bool _isWeaponCase(String hashName) => hashName.endsWith(' Case');
bool _isSouvenirPackage(String hashName) =>
    hashName.endsWith(' Souvenir Package');
bool _isCapsule(String hashName) =>
    hashName.toLowerCase().contains('capsule');

/// Map of rarity name → color pulled from each item's ByMykel
/// rarity.color so the filter dots match real in-game colors rather
/// than the inventory-only `CS2Colors.fromRarity` fallback.
final rarityColorsProvider = Provider<Map<String, Color>>((ref) {
  final items = _currentCatalogItems(ref);
  final map = <String, Color>{};
  for (final item in items) {
    if (map.containsKey(item.rarity)) continue;
    map[item.rarity] = colorFromHex(item.rarityColor);
  }
  return map;
});
