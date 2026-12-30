part of 'search_screen.dart';

/// Explicit "Load prices for N items" button. Hidden when there are
/// no results, when the list is over the cap, or when every visible
/// item already has both Steam and CSFloat resolved. Lets the user
/// compose query + filters fully before spending API budget.
class _LoadPricesButton extends ConsumerWidget {
  const _LoadPricesButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final results = ref.watch(filteredSearchResultsProvider);
    final prices = ref.watch(searchPricesProvider);

    if (results.isEmpty) return const SizedBox.shrink();
    if (results.length > searchPriceAutoFetchCap) return const SizedBox.shrink();

    var unpriced = 0;
    var anyLoading = false;
    for (final item in results) {
      final hash = item.marketHashName;
      if (!prices.steam.containsKey(hash) || !prices.csfloat.containsKey(hash)) {
        unpriced++;
      }
      if (prices.loading.contains(hash)) anyLoading = true;
    }

    // Nothing to do — every row is already priced.
    if (unpriced == 0 && !anyLoading) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          icon: anyLoading
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.attach_money, size: 18),
          label: Text(
            anyLoading
                ? 'Loading prices...'
                : 'Load prices for $unpriced item${unpriced == 1 ? '' : 's'}',
          ),
          onPressed: anyLoading
              ? null
              : () => ref
                  .read(searchPricesProvider.notifier)
                  .fetchForItems(results),
        ),
      ),
    );
  }
}

/// Says why CSFloat prices are missing when the API key is missing or refused.
class _CsfloatKeyNotice extends ConsumerWidget {
  const _CsfloatKeyNotice();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rejected = ref.watch(searchPricesProvider.select((p) => p.csfloatKeyRejected));
    if (!rejected) return const SizedBox.shrink();
    return const Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 4),
      child: Text(
        CsfloatKeyException.message,
        style: TextStyle(color: Colors.redAccent, fontSize: 12),
      ),
    );
  }
}

/// Horizontal strip of chips summarizing active filters — gives a
/// glance at what's applied and lets the user tap-to-remove without
/// opening the filter sheet.
class _ActiveFilterChipsRow extends ConsumerWidget {
  const _ActiveFilterChipsRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rarity = ref.watch(searchRarityFilterProvider);
    final weapon = ref.watch(searchWeaponTypeFilterProvider);
    final wear = ref.watch(searchWearFilterProvider);
    final collection = ref.watch(searchCollectionFilterProvider);
    final quality = ref.watch(searchQualityFilterProvider);
    final containerType = ref.watch(searchContainerTypeFilterProvider);
    final capsules = ref.watch(searchCapsuleFilterProvider);

    final chips = <Widget>[];
    void addChips(Set<String> values, void Function(String) onDelete) {
      for (final v in values) {
        chips.add(InputChip(
          label: Text(v, style: const TextStyle(fontSize: 12)),
          onDeleted: () => onDelete(v),
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ));
      }
    }

    addChips(quality,
        (v) => ref.read(searchQualityFilterProvider.notifier).toggle(v));
    addChips(rarity,
        (v) => ref.read(searchRarityFilterProvider.notifier).toggle(v));
    addChips(weapon,
        (v) => ref.read(searchWeaponTypeFilterProvider.notifier).toggle(v));
    addChips(
        wear, (v) => ref.read(searchWearFilterProvider.notifier).toggle(v));
    addChips(collection,
        (v) => ref.read(searchCollectionFilterProvider.notifier).toggle(v));
    addChips(
        containerType,
        (v) => ref
            .read(searchContainerTypeFilterProvider.notifier)
            .toggle(v));
    addChips(capsules,
        (v) => ref.read(searchCapsuleFilterProvider.notifier).toggle(v));

    if (chips.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Wrap(
        spacing: 6,
        runSpacing: 4,
        children: chips,
      ),
    );
  }
}

class _ResultList extends ConsumerWidget {
  final List<CS2Item> allItems;
  final bool hasQuery;
  final void Function(CS2Item) onTap;

  const _ResultList({
    required this.allItems,
    required this.hasQuery,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filtered = ref.watch(filteredSearchResultsProvider);

    // No query AND no filters → show recent history / help text.
    if (!hasQuery && !ref.watch(hasSearchFiltersProvider)) {
      return _RecentSection(items: allItems, onTap: onTap);
    }

    if (filtered.isEmpty) {
      return const Center(
        child: Text(
          'No items match your search',
          style: TextStyle(color: Colors.grey),
        ),
      );
    }

    final overCap = filtered.length > searchPriceAutoFetchCap;

    return Column(
      children: [
        if (overCap)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text(
              'Narrow filters to see live prices '
              '(${filtered.length} results, prices fetched for ≤$searchPriceAutoFetchCap)',
              style: TextStyle(color: Colors.grey[500], fontSize: 11),
              textAlign: TextAlign.center,
            ),
          ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: filtered.length,
            scrollCacheExtent: const ScrollCacheExtent.pixels(500),
            itemBuilder: (context, i) => _SearchResultCard(
              item: filtered[i],
              onTap: () => onTap(filtered[i]),
            ),
          ),
        ),
      ],
    );
  }
}

/// Shown when the search box is empty: recently opened items + catalog size.
class _RecentSection extends ConsumerWidget {
  final List<CS2Item> items;
  final void Function(CS2Item) onTap;

  const _RecentSection({required this.items, required this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final history = ref.watch(searchHistoryProvider);

    if (history.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.search, size: 48, color: Colors.grey[600]),
            const SizedBox(height: 8),
            Text(
              '${items.length} items indexed',
              style: TextStyle(color: Colors.grey[500]),
            ),
            const SizedBox(height: 4),
            Text(
              'Type to filter — e.g. "redline" or "dragon lore factory new"',
              style: TextStyle(color: Colors.grey[600], fontSize: 12),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    }

    // Look each history entry up in the catalog. Skip anything that
    // can't be resolved (catalog may have been refreshed and the item
    // renamed/removed).
    final byHash = {for (final i in items) i.marketHashName: i};
    final recentItems = history
        .map((h) => byHash[h])
        .whereType<CS2Item>()
        .toList();

    if (recentItems.isEmpty) {
      return Center(
        child: Text(
          '${items.length} items indexed',
          style: TextStyle(color: Colors.grey[500]),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(
            children: [
              Icon(Icons.history, size: 18, color: Colors.grey[400]),
              const SizedBox(width: 8),
              Text(
                'Recent',
                style: TextStyle(
                  color: Colors.grey[300],
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              TextButton(
                onPressed: () =>
                    ref.read(searchHistoryProvider.notifier).clear(),
                child: const Text('Clear'),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: recentItems.length,
            scrollCacheExtent: const ScrollCacheExtent.pixels(500),
            itemBuilder: (context, i) {
              final item = recentItems[i];
              return _SearchResultCard(
                item: item,
                onTap: () => onTap(item),
                onDismiss: () => ref
                    .read(searchHistoryProvider.notifier)
                    .remove(item.marketHashName),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Result card for the Search tab. Watches per-item price state via
/// `select` so only its own row rebuilds when its prices arrive.
/// [onDismiss], when set, replaces the trailing chevron with an X
/// (used for Recent history entries).
class _SearchResultCard extends ConsumerWidget {
  final CS2Item item;
  final VoidCallback onTap;
  final VoidCallback? onDismiss;

  const _SearchResultCard({
    required this.item,
    required this.onTap,
    this.onDismiss,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rarityColor = CS2Colors.fromRarity(item.rarity);
    final hash = item.marketHashName;

    final steamState = ref.watch(searchPricesProvider.select((s) {
      if (s.loading.contains(hash) && !s.steam.containsKey(hash)) {
        return const _PriceCell.loading();
      }
      if (!s.steam.containsKey(hash)) return const _PriceCell.pending();
      return _PriceCell.value(s.steam[hash]);
    }));
    final cfPrice = ref.watch(
        searchPricesProvider.select((s) => s.csfloat[hash]));
    final cfFetched = ref.watch(
        searchPricesProvider.select((s) => s.csfloat.containsKey(hash)));

    return RepaintBoundary(
      child: Card(
        clipBehavior: Clip.hardEdge,
        child: InkWell(
          onTap: onTap,
          child: Container(
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: rarityColor, width: 3)),
            ),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      SizedBox(
                        width: 64,
                        height: 48,
                        child: Image.network(
                          item.imageUrl,
                          fit: BoxFit.contain,
                          // Decode at ~4x the displayed size for crisp
                          // images on hi-DPI screens (S24 Ultra is
                          // ~3.5x DPR).
                          cacheWidth: 256,
                          cacheHeight: 192,
                          errorBuilder: (_, _, _) => const Icon(
                            Icons.broken_image,
                            color: Colors.white24,
                            size: 20,
                          ),
                          loadingBuilder: (context, child, progress) =>
                              progress == null
                                  ? child
                                  : const SizedBox.shrink(),
                        ),
                      ),
                      // Drop-pool dot on the image corner — green for
                      // active drop, gray for discontinued; no dot for
                      // non-case containers (sticker capsules, etc.)
                      Builder(builder: (ctx) {
                        final status = classifyContainer(
                          marketHashName: item.marketHashName,
                          weaponType: item.weaponType,
                        );
                        if (status == CaseDropStatus.notApplicable) {
                          return const SizedBox.shrink();
                        }
                        final dotColor = status == CaseDropStatus.activeDrop
                            ? Colors.greenAccent
                            : Colors.grey;
                        return Positioned(
                          top: -2,
                          right: -2,
                          child: Container(
                            width: 12,
                            height: 12,
                            decoration: BoxDecoration(
                              color: dotColor,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: Theme.of(ctx)
                                    .colorScheme
                                    .surface,
                                width: 2,
                              ),
                            ),
                          ),
                        );
                      }),
                    ],
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.marketHashName,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 14,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          [item.weaponType, item.rarity].join(' • '),
                          style: TextStyle(
                            color: Colors.grey[400],
                            fontSize: 12,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  _PriceColumn(
                    steam: steamState,
                    csfloat: cfPrice,
                    csfloatFetched: cfFetched,
                  ),
                  // Compare toggle: pin/unpin the item to the cross-search
                  // comparison list. Hidden for Recent rows (where the X
                  // button takes its slot).
                  if (onDismiss == null)
                    _CompareToggle(marketHashName: hash),
                  if (onDismiss != null)
                    IconButton(
                      icon: const Icon(Icons.close, size: 18),
                      color: Colors.white30,
                      visualDensity: VisualDensity.compact,
                      tooltip: 'Remove from history',
                      onPressed: onDismiss,
                    )
                  else
                    const Icon(Icons.chevron_right, color: Colors.white30),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Render state for the Steam side of a result row.
class _PriceCell {
  final bool isLoading;
  final bool isPending; // queued but not yet fetched
  final double? price; // null when fetched with no listing

  const _PriceCell.loading()
      : isLoading = true,
        isPending = false,
        price = null;
  const _PriceCell.pending()
      : isLoading = false,
        isPending = true,
        price = null;
  const _PriceCell.value(this.price)
      : isLoading = false,
        isPending = false;

  @override
  bool operator ==(Object other) =>
      other is _PriceCell &&
      other.isLoading == isLoading &&
      other.isPending == isPending &&
      other.price == price;

  @override
  int get hashCode => Object.hash(isLoading, isPending, price);
}

class _PriceColumn extends StatelessWidget {
  final _PriceCell steam;
  final double? csfloat;
  final bool csfloatFetched;

  const _PriceColumn({
    required this.steam,
    required this.csfloat,
    required this.csfloatFetched,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        children: [
          _steamText(),
          const SizedBox(height: 2),
          _csfloatText(),
        ],
      ),
    );
  }

  Widget _steamText() {
    if (steam.isLoading) {
      return const SizedBox(
        width: 12,
        height: 12,
        child: CircularProgressIndicator(strokeWidth: 1.5),
      );
    }
    if (steam.isPending) {
      return Text('—', style: TextStyle(color: Colors.grey[600], fontSize: 13));
    }
    final price = steam.price;
    if (price == null) {
      return Text('n/a',
          style: TextStyle(color: Colors.grey[600], fontSize: 11));
    }
    return Text(
      '\$${price.toStringAsFixed(2)}',
      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
    );
  }

  Widget _csfloatText() {
    if (!csfloatFetched) {
      return Text('—', style: TextStyle(color: Colors.grey[700], fontSize: 11));
    }
    if (csfloat == null) {
      return Text('n/a',
          style: TextStyle(color: Colors.grey[700], fontSize: 10));
    }
    return Text(
      '\$${csfloat!.toStringAsFixed(2)}',
      style: TextStyle(color: Colors.blueAccent[100], fontSize: 11),
    );
  }
}

// ── Filter sheet ─────────────────────────────────────────────────
