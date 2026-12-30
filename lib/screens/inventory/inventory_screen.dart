import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/cs2_item.dart';
import '../../providers/inventory_provider.dart';
import '../../providers/list_filters.dart';
import '../../providers/preferences_provider.dart';
import '../../utils/errors.dart';
import '../../widgets/item_card.dart';
import '../../widgets/inventory_loading.dart';
import '../../widgets/list_filter_controls.dart';
import '../../widgets/shown_items_summary.dart';

/// The inventory as the Inventory tab shows it.
final filteredInventoryProvider = Provider<List<CS2Item>>((ref) {
  final hideUnsellable = ref.watch(hideUnsellableProvider);
  return ref.watch(inventoryFiltersProvider).apply(ref.watch(mainInventoryProvider)
      .where((item) => !(hideUnsellable && item.isUnsellable)));
});

class InventoryScreen extends ConsumerStatefulWidget {
  const InventoryScreen({super.key});

  @override
  ConsumerState<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends ConsumerState<InventoryScreen> {
  /// Fetches the inventory from Steam again. The banner shows the progress.
  Future<void> _refresh() async {
    final error = await ref.read(inventoryProvider.notifier).refresh();
    if (error == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error)));
  }

  @override
  Widget build(BuildContext context) {
    final inventoryAsync = ref.watch(inventoryProvider);

    // Show loading/error states
    if (inventoryAsync is AsyncLoading) {
      return const InventoryLoading(title: 'Inventory');
    }
    if (inventoryAsync is AsyncError) {
      return InventoryLoading(
        title: 'Inventory',
        error: describeError(inventoryAsync.error!),
        onRetry: () => ref.read(inventoryProvider.notifier).refresh(),
      );
    }

    final items = ref.watch(filteredInventoryProvider);
    final allItems = ref.watch(mainInventoryProvider);
    final hiddenCount = ref.watch(hideUnsellableProvider)
        ? allItems.where((item) => item.isUnsellable).length
        : 0;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          'Inventory (${allItems.length})',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings),
            tooltip: 'Settings',
            onPressed: () => context.push('/settings'),
          ),
          // Fetch inventory from Steam
          _FetchInventoryButton(onPressed: _refresh),
          ListFilterButton(filters: inventoryFiltersProvider, sheet: (_) => const _FilterSheet()),
          ListSortButton(filters: inventoryFiltersProvider),
        ],
      ),
      body: Column(
        children: [
          // Live progress banner for Steam inventory fetch (refresh path)
          const _FetchProgressBanner(),
          ListSearchField(filters: inventoryFiltersProvider, hint: 'Search items...'),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 16, 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: ShownItemsSummary(items: items, hiddenCount: hiddenCount),
            ),
          ),

          // Item list
          Expanded(
            child: items.isEmpty
                ? const Center(
                    child: Text(
                      'No items match your search',
                      style: TextStyle(color: Colors.grey),
                    ),
                  )
                : RefreshIndicator(
                    // Doesn't wait: the banner takes over from the spinner.
                    onRefresh: () async => unawaited(_refresh()),
                    child: ListView.builder(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      itemCount: items.length,
                      scrollCacheExtent: const ScrollCacheExtent.pixels(500),
                      addAutomaticKeepAlives: false,
                      itemBuilder: (context, index) {
                        final item = items[index];
                        return ItemCard(
                          item: item,
                          onTap: () => context.go('/inventory/${item.id}'),
                        );
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// Button that fetches inventory from Steam. Disabled while a fetch is
/// active — progress and cancel live in the [_FetchProgressBanner] below.
class _FetchInventoryButton extends ConsumerWidget {
  const _FetchInventoryButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isFetching = ref.watch(inventoryFetchProgressProvider).isFetching;

    return IconButton(
      icon: const Icon(Icons.refresh),
      tooltip: 'Fetch inventory from Steam',
      onPressed: isFetching ? null : onPressed,
    );
  }
}

/// Linear progress banner shown at the top of the inventory body while
/// a Steam fetch is running. Reports items/page count and offers Cancel.
class _FetchProgressBanner extends ConsumerWidget {
  const _FetchProgressBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = ref.watch(inventoryFetchProgressProvider);
    if (!progress.isFetching) return const SizedBox.shrink();

    final total = progress.totalPages;
    final pageLabel = total != null
        ? 'page ${progress.pagesFetched}/$total'
        : 'page ${progress.pagesFetched}';
    final label = progress.itemsFetched > 0
        ? 'Fetching... ${progress.itemsFetched} items ($pageLabel)'
        : 'Fetching inventory from Steam...';

    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const LinearProgressIndicator(minHeight: 2),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: const TextStyle(fontSize: 13),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                TextButton(
                  onPressed: () =>
                      ref.read(inventoryProvider.notifier).cancelFetch(),
                  child: const Text('Cancel'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FilterSheet extends ConsumerWidget {
  const _FilterSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListFilterSheet(
      filters: inventoryFiltersProvider,
      items: ref.watch(mainInventoryProvider),
      // Remembered between launches, so "Clear All" leaves it alone.
      top: SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text("Hide items you can't sell"),
        subtitle: const Text('Coins, medals, opened graffiti'),
        value: ref.watch(hideUnsellableProvider),
        onChanged: ref.read(hideUnsellableProvider.notifier).set,
      ),
    );
  }
}
