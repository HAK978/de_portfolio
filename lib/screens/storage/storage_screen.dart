import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/cs2_item.dart';
import '../../models/storage_unit.dart';
import '../../providers/inventory_provider.dart' show steamIdProvider;
import '../../providers/list_filters.dart';
import '../../providers/preferences_provider.dart';
import '../../providers/price_provider.dart';
import '../../providers/storage_provider.dart';
import '../../services/csfloat_service.dart';
import '../../theme/app_theme.dart';
import '../../utils/money.dart';
import '../../widgets/item_card.dart';
import '../../widgets/list_filter_controls.dart';
import '../../widgets/shown_items_summary.dart';

class StorageScreen extends ConsumerStatefulWidget {
  const StorageScreen({super.key});

  @override
  ConsumerState<StorageScreen> createState() => _StorageScreenState();
}

class _StorageScreenState extends ConsumerState<StorageScreen> {
  // Toggles the slide-down connection panel under the link icon. Was
  // _showUrlInput when the panel held URL/key inputs; those have moved
  // to Settings, so this is now purely a status + Refresh toggle.
  bool _showConnectionPanel = false;
  // Externalized expansion state. Keyed by unit id so multiple units
  // can be open simultaneously. Used by the SliverPersistentHeader
  // implementation so each header can pin while its content scrolls.
  final Set<String> _expandedUnitIds = {};

  void _toggleUnit(StorageUnit unit) {
    setState(() {
      if (_expandedUnitIds.contains(unit.id)) {
        _expandedUnitIds.remove(unit.id);
      } else {
        _expandedUnitIds.add(unit.id);
      }
    });
    // Trigger contents fetch on first expand (mirrors the previous
    // ExpansionTile.onExpansionChanged behavior).
    if (_expandedUnitIds.contains(unit.id)) {
      ref.read(storageProvider.notifier).fetchContents(unit.id);
    }
  }

  /// Asks the server for the units again, and for what's in the open ones.
  Future<void> _refresh() async {
    ref.invalidate(storageStatusProvider);
    await ref.read(storageProvider.notifier).fetchCaskets();
    for (final unitId in [..._expandedUnitIds]) {
      // If the server can't be reached, don't wait for every unit to fail too.
      if (!mounted || ref.read(storageProvider).error != null) return;
      await ref.read(storageProvider.notifier).fetchContents(unitId);
    }
  }

  /// Builds the sliver for a single unit's expanded body — progress
  /// bars, filtered-count + Fetch Prices row, and the items list. The
  /// header (which stays pinned while these scroll) is the
  /// SliverPersistentHeader sibling above this sliver in the
  /// CustomScrollView.
  Widget _buildUnitContentSliver({
    required BuildContext context,
    required StorageUnit unit,
    required StorageState storage,
    required bool anyFetching,
    required List<CS2Item> filteredItems,
  }) {
    final isLoading = storage.loadingCaskets.contains(unit.id);
    final isPricing =
        storage.pricingCaskets.contains('${unit.id}_steam') ||
            storage.pricingCaskets.contains('${unit.id}_csfloat');
    final steamProgress = storage.pricingProgress['${unit.id}_steam'];
    final csfloatProgress = storage.pricingProgress['${unit.id}_csfloat'];

    final widgets = <Widget>[];

    if (isLoading && unit.items.isEmpty) {
      widgets.add(const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: CircularProgressIndicator()),
      ));
    } else if (unit.items.isEmpty) {
      widgets.add(Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          'Loading contents...',
          style: TextStyle(color: Colors.grey[500], fontSize: 13),
        ),
      ));
    } else {
      if (steamProgress != null) widgets.add(_ProgressBar(progress: steamProgress));
      if (csfloatProgress != null) widgets.add(_ProgressBar(progress: csfloatProgress));

      widgets.add(Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
        child: Row(
          children: [
            Expanded(child: ShownItemsSummary(items: filteredItems)),
            if (!isPricing)
              TextButton.icon(
                onPressed: anyFetching
                    ? null
                    : () => ref
                        .read(storageProvider.notifier)
                        .fetchAllPrices(unit.id),
                icon: Icon(
                  unit.totalValue > 0 ? Icons.refresh : Icons.download,
                  size: 16,
                ),
                label: Text(
                  unit.totalValue > 0 ? 'Refresh Prices' : 'Fetch Prices',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
          ],
        ),
      ));

      if (filteredItems.isEmpty) {
        widgets.add(Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            'No items match filters',
            style: TextStyle(color: Colors.grey[500], fontSize: 13),
          ),
        ));
      } else {
        for (final item in filteredItems) {
          widgets.add(Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: ItemCard(
              item: item,
              onTap: () => context.go('/storage/item', extra: item),
            ),
          ));
        }
        widgets.add(const SizedBox(height: 8));
      }
    }

    return SliverList(
      delegate: SliverChildBuilderDelegate(
        (context, i) => widgets[i],
        childCount: widgets.length,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final storage = ref.watch(storageProvider);
    final anyFetching = ref.watch(anyPriceFetchInProgressProvider); // disables storage fetch if Steam or CSFloat is busy
    final filters = ref.watch(storageFiltersProvider);
    final hideAmounts = ref.watch(hideAmountsProvider);

    final filteredItems = {
      for (final unit in storage.units)
        unit.id: filters.apply(unit.items),
    };

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Storage Units',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings),
            tooltip: 'Settings',
            onPressed: () => context.push('/settings'),
          ),
          ListFilterButton(
            filters: storageFiltersProvider,
            sheet: (_) => const _StorageFilterSheet(),
          ),
          ListSortButton(filters: storageFiltersProvider),
          // Connection icon doubles as the entry point for the
          // service URL / API key panel AND as a live status indicator
          // (colored dot in the corner). Replaces the always-on
          // ConnectionBar row that used to sit below.
          Consumer(builder: (context, ref, _) {
            final statusAsync = ref.watch(storageStatusProvider);
            final dotColor = statusAsync.when(
              data: (s) => s.isReady
                  ? Colors.greenAccent
                  : s.unauthorized
                      ? Colors.amberAccent
                      : s.reachable
                          ? Colors.orangeAccent
                          : Colors.redAccent,
              loading: () => Colors.grey,
              error: (_, _) => Colors.redAccent,
            );
            return IconButton(
              tooltip: 'Connection',
              icon: SizedBox(
                width: 24,
                height: 24,
                child: Stack(
                  children: [
                    const Icon(Icons.link, size: 22),
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: Container(
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(
                          color: dotColor,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: Theme.of(context).colorScheme.surface,
                            width: 1.5,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              onPressed: () => setState(
                () => _showConnectionPanel = !_showConnectionPanel,
              ),
            );
          }),
        ],
      ),
      body: Column(
        children: [
          if (_showConnectionPanel)
            _ConnectionPanel(
              isLoading: storage.isLoading,
              hasUnits: storage.units.isNotEmpty,
              onConnect: () {
                ref.invalidate(storageStatusProvider);
                ref.read(storageProvider.notifier).fetchCaskets();
              },
              onConfigure: () {
                setState(() => _showConnectionPanel = false);
                context.push('/settings');
              },
            ),

          if (storage.units.isNotEmpty)
            ListSearchField(filters: storageFiltersProvider, hint: 'Search storage items...'),

          // All units together, open or not.
          if (storage.units.any((unit) => unit.items.isNotEmpty))
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 16, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: ShownItemsSummary(
                  items: filteredItems.values.expand((items) => items),
                ),
              ),
            ),

          if (storage.units.isNotEmpty && !storage.belongsTo(ref.watch(steamIdProvider)))
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 16, 4),
              child: Text(
                'These belong to a different Steam account, so they don\'t count in your total.',
                style: TextStyle(color: Colors.amber[200], fontSize: 13),
              ),
            ),

          if (storage.error != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                storage.error!,
                style: const TextStyle(color: Colors.redAccent, fontSize: 13),
              ),
            ),
          if (storage.csfloatKeyRejected)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                CsfloatKeyException.message,
                style: TextStyle(color: Colors.redAccent, fontSize: 13),
              ),
            ),

          Expanded(
            child: storage.units.isEmpty && !storage.isLoading
                ? const Center(
                    child: Text(
                      'Tap Connect to fetch storage units\nfrom the local service',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.grey),
                    ),
                  )
                : RefreshIndicator(
                    onRefresh: _refresh,
                    child: CustomScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      slivers: [
                        const SliverPadding(
                          padding: EdgeInsets.only(top: 12),
                        ),
                        for (final unit in storage.units) ...[
                          SliverPersistentHeader(
                            pinned: true,
                            delegate: _UnitHeaderDelegate(
                              unit: unit,
                              expanded: _expandedUnitIds.contains(unit.id),
                              hideAmounts: hideAmounts,
                              onTap: () => _toggleUnit(unit),
                            ),
                          ),
                          if (_expandedUnitIds.contains(unit.id))
                            _buildUnitContentSliver(
                              context: context,
                              unit: unit,
                              storage: storage,
                              anyFetching: anyFetching,
                              filteredItems: filteredItems[unit.id]!,
                            ),
                        ],
                        const SliverPadding(
                          padding: EdgeInsets.only(bottom: 24),
                        ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// Slide-down panel under the link icon. Shows live connection
/// status + Refresh/Connect, the active service URL, and a shortcut
/// to Settings (where URL + API key are configured). The fields
/// themselves moved to Settings — this panel is purely operational
/// state, not configuration.
class _ConnectionPanel extends ConsumerWidget {
  final bool isLoading;
  final bool hasUnits;
  final VoidCallback onConnect;
  final VoidCallback onConfigure;

  const _ConnectionPanel({
    required this.isLoading,
    required this.hasUnits,
    required this.onConnect,
    required this.onConfigure,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final statusAsync = ref.watch(storageStatusProvider);
    final url = ref.watch(storageServiceUrlProvider);

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          // Status + Refresh/Connect
          Row(
            children: [
              Expanded(
                child: statusAsync.when(
                  data: (status) => Row(
                    children: [
                      Icon(
                        status.isReady ? Icons.circle : Icons.circle_outlined,
                        size: 12,
                        color: status.isReady
                            ? Colors.greenAccent
                            : status.unauthorized
                                ? Colors.amberAccent
                                : status.reachable
                                    ? Colors.orangeAccent
                                    : Colors.redAccent,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          status.isReady
                              ? 'Connected'
                              : status.unauthorized
                                  ? 'Wrong API key — check Settings'
                                  : status.ownerInGame
                                      ? 'Paused while you\'re in a game'
                                      : status.reachable
                                          ? 'Signing in to Steam, try again soon'
                                          : 'Service unreachable',
                          style: TextStyle(
                            color: Colors.grey[300],
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ],
                  ),
                  loading: () => const Row(
                    children: [
                      SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      SizedBox(width: 8),
                      Text('Checking...', style: TextStyle(fontSize: 13)),
                    ],
                  ),
                  error: (_, _) => const Row(
                    children: [
                      Icon(Icons.error_outline,
                          size: 14, color: Colors.redAccent),
                      SizedBox(width: 8),
                      Text('Status check failed',
                          style: TextStyle(color: Colors.redAccent, fontSize: 13)),
                    ],
                  ),
                ),
              ),
              FilledButton.icon(
                onPressed: isLoading ? null : onConnect,
                icon: isLoading
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Icon(
                        hasUnits ? Icons.refresh : Icons.power_settings_new,
                        size: 18,
                      ),
                label: Text(hasUnits ? 'Refresh' : 'Connect'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          // Active URL display + Configure shortcut to Settings
          Row(
            children: [
              Expanded(
                child: Text(
                  url.isEmpty ? '(no URL configured)' : url,
                  style: TextStyle(color: Colors.grey[500], fontSize: 11),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              TextButton.icon(
                onPressed: onConfigure,
                icon: const Icon(Icons.settings, size: 14),
                label: const Text(
                  'Configure',
                  style: TextStyle(fontSize: 12),
                ),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}


/// Sticky-pinning header for one storage unit. The header rides the
/// top of the viewport while you scroll through that unit's expanded
/// items, so collapse-the-current-unit is one tap away no matter how
/// far you've scrolled. Tapping toggles expansion via [onTap].
class _UnitHeaderDelegate extends SliverPersistentHeaderDelegate {
  final StorageUnit unit;
  final bool expanded;
  final bool hideAmounts;
  final VoidCallback onTap;

  const _UnitHeaderDelegate({
    required this.unit,
    required this.expanded,
    required this.hideAmounts,
    required this.onTap,
  });

  static const double _height = 76.0;

  @override
  double get maxExtent => _height;
  @override
  double get minExtent => _height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final hasValues = unit.totalValue > 0 || unit.totalCsfloatValue > 0;

    return Material(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            border: Border(
              bottom: BorderSide(
                color: overlapsContent ? Colors.white12 : Colors.transparent,
                width: 1,
              ),
            ),
          ),
          child: Row(
            children: [
              const Icon(Icons.storage, color: CS2Colors.milSpec),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      unit.name,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 15,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Text(
                          '${unit.itemCount} items',
                          style: TextStyle(
                              color: Colors.grey[400], fontSize: 12),
                        ),
                        if (hasValues) ...[
                          if (unit.totalValue > 0) ...[
                            Text('  ·  ',
                                style: TextStyle(
                                    color: Colors.grey[600], fontSize: 11)),
                            Text(
                              'Steam ${money(unit.totalValue, hidden: hideAmounts)}',
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                          if (unit.totalCsfloatValue > 0) ...[
                            Text('  ·  ',
                                style: TextStyle(
                                    color: Colors.grey[600], fontSize: 11)),
                            Text(
                              'CSF ${money(unit.totalCsfloatValue, hidden: hideAmounts)}',
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              AnimatedRotation(
                turns: expanded ? 0.5 : 0,
                duration: const Duration(milliseconds: 200),
                child: const Icon(Icons.expand_more, color: Colors.white54),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _UnitHeaderDelegate oldDelegate) {
    return oldDelegate.expanded != expanded ||
        oldDelegate.hideAmounts != hideAmounts ||
        oldDelegate.unit.id != unit.id ||
        oldDelegate.unit.itemCount != unit.itemCount ||
        oldDelegate.unit.totalValue != unit.totalValue ||
        oldDelegate.unit.totalCsfloatValue != unit.totalCsfloatValue ||
        oldDelegate.unit.name != unit.name;
  }
}

class _StorageFilterSheet extends ConsumerWidget {
  const _StorageFilterSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) => ListFilterSheet(
        filters: storageFiltersProvider,
        items: ref.watch(storageProvider).units.expand((unit) => unit.items),
      );
}

class _ProgressBar extends StatelessWidget {
  final PricingProgress progress;

  const _ProgressBar({required this.progress});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${progress.label}: ${progress.fetched}/${progress.total}',
            style: TextStyle(color: Colors.grey[400], fontSize: 12),
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: progress.percent,
              minHeight: 4,
            ),
          ),
        ],
      ),
    );
  }
}
