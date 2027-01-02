import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/cs2_item.dart';
import '../../providers/auth_provider.dart';
import '../../providers/inventory_provider.dart';
import '../../providers/price_history_provider.dart';
import '../../providers/price_provider.dart';
import '../../providers/server_prices_provider.dart';
import '../../providers/storage_provider.dart';
import '../../services/firestore_service.dart';
import '../../utils/errors.dart';
import '../../widgets/item_card.dart';
import '../../widgets/portfolio_summary_v2.dart';
import '../../widgets/profit_tile.dart';
import '../../widgets/value_chart.dart';
import '../auth/steam_login_screen.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  Future<void> _openSteamLogin(BuildContext context, WidgetRef ref) async {
    final result = await Navigator.of(context).push<SteamLoginResult>(
      MaterialPageRoute(builder: (_) => const SteamLoginScreen()),
    );

    if (result == null || !context.mounted) return;

    if (result.steamId.isNotEmpty) {
      ref.read(steamIdProvider.notifier).set(result.steamId);
    }

    ref.read(steamLoginCookieProvider.notifier).set(result.steamLoginCookie ?? '');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final inventoryAsync = ref.watch(inventoryProvider);
    final steamId = ref.watch(steamIdProvider);

    if (steamId.isEmpty) {
      return Scaffold(
        appBar: AppBar(
          title: const Text(
            'de_portfolio',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.settings),
              tooltip: 'Settings',
              onPressed: () => context.push('/settings'),
            ),
          ],
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.person_search, size: 64, color: Colors.grey[600]),
                const SizedBox(height: 16),
                const Text(
                  'Sign in to get started',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  'Log in with your Steam account to load your inventory',
                  style: TextStyle(color: Colors.grey[400]),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                FilledButton.icon(
                  onPressed: () => _openSteamLogin(context, ref),
                  icon: const Icon(Icons.login),
                  label: const Text('Sign in with Steam'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final fetchProgress = ref.watch(inventoryFetchProgressProvider);

    return inventoryAsync.when(
      loading: () => Scaffold(
        appBar: AppBar(
          title: const Text(
            'de_portfolio',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.settings),
              tooltip: 'Settings',
              onPressed: () => context.push('/settings'),
            ),
          ],
        ),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 16),
              Text(
                fetchProgress.itemsFetched > 0
                    ? 'Fetching inventory... ${fetchProgress.itemsFetched} items'
                    : 'Fetching inventory from Steam...',
                style: const TextStyle(fontSize: 16),
              ),
              if (fetchProgress.itemsFetched > 0) ...[
                const SizedBox(height: 8),
                Builder(builder: (_) {
                  final total = fetchProgress.totalPages;
                  return Text(
                    total != null
                        ? 'Page ${fetchProgress.pagesFetched}/$total (~75 items per page)'
                        : 'Page ${fetchProgress.pagesFetched} (~75 items per page)',
                    style: TextStyle(color: Colors.grey[400], fontSize: 13),
                  );
                }),
              ],
            ],
          ),
        ),
      ),
      error: (error, stack) => Scaffold(
        appBar: AppBar(
          title: const Text(
            'de_portfolio',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.settings),
              tooltip: 'Settings',
              onPressed: () => context.push('/settings'),
            ),
          ],
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.error_outline, size: 64, color: Colors.redAccent[100]),
                const SizedBox(height: 16),
                Text(
                  describeError(error),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.redAccent),
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: () => ref.read(inventoryProvider.notifier).refresh(),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Retry'),
                ),
              ],
            ),
          ),
        ),
      ),
      data: (items) => _buildDashboard(context, ref, items),
    );
  }

  Widget _buildDashboard(BuildContext context, WidgetRef ref, List<CS2Item> items) {
    final totalSteam = ref.watch(portfolioValueProvider);
    final totalCsfloat = ref.watch(csfloatPortfolioValueProvider);
    final totalItems = ref.watch(totalItemCountProvider);
    final invSteam = ref.watch(inventorySteamValueProvider);
    final invCsfloat = ref.watch(inventoryCsfloatValueProvider);
    final invCount = ref.watch(inventoryItemCountProvider);
    final storageUnits = ref.watch(storageUnitsProvider);
    final topGainers = ref.watch(topGainersProvider);
    final topLosers = ref.watch(topLosersProvider);
    final hasMoverData = ref.watch(hasMoverDataProvider);
    final moversPeriod = ref.watch(moversFilterProvider.select((f) => f.period));
    final priceFetch = ref.watch(priceFetchProvider);
    final csfloatFetch = ref.watch(csfloatFetchProvider);
    final steamFetching = ref.watch(steamFetchInProgressProvider);
    final csfloatFetching = ref.watch(csfloatFetchInProgressProvider);
    final storage = ref.watch(storageProvider);

    final sources = <PortfolioSource>[
      PortfolioSource(
        label: 'Inventory',
        icon: Icons.inventory_2_outlined,
        steamValue: invSteam,
        csfloatValue: invCsfloat,
        buffValue: buffValueOf(ref.watch(mainInventoryProvider)),
        itemCount: invCount,
      ),
      ...storageUnits.map((unit) {
        final unitSteam = unit.items.fold(
            0.0, (sum, i) => sum + (i.currentPrice * i.quantity));
        final unitCsfloat = unit.items.fold(0.0, (sum, i) {
          final price = i.csfloatPrice ?? i.currentPrice;
          return sum + (price * i.quantity);
        });
        // Fall back to the unit's GC-reported itemCount when contents
        // haven't been fetched yet (items list is empty until a
        // /storage/:id roundtrip), so the home total reflects reality.
        final unitCount = unit.items.isNotEmpty
            ? unit.items.fold<int>(0, (sum, i) => sum + i.quantity)
            : unit.itemCount;
        return PortfolioSource(
          label: unit.name,
          icon: Icons.storage_outlined,
          steamValue: unitSteam,
          csfloatValue: unitCsfloat,
          buffValue: buffValueOf(unit.items),
          itemCount: unitCount,
        );
      }),
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'de_portfolio',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings),
            tooltip: 'Settings',
            onPressed: () => context.push('/settings'),
          ),
        ],
      ),
      // Pulling down looks for newer prices from the server, like opening the
      // tab does. The Fetch buttons are for getting them from the markets.
      body: RefreshIndicator(
        onRefresh: () => ref.read(serverPricesProvider.notifier).refresh(),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          children: [
            PortfolioSummaryV2(
              totalSteamValue: totalSteam,
              totalCsfloatValue: totalCsfloat,
              totalBuffValue: ref.watch(buffPortfolioValueProvider),
              change24h: ref.watch(portfolioChangeProvider),
              totalItems: totalItems,
              sources: sources,
            ),
            const SizedBox(height: 8),
            const ProfitTile(),
            const SizedBox(height: 8),
            const ValueChart(),
            const SizedBox(height: 8),
            const _SyncStatusRow(),
            const SizedBox(height: 12),

            // Price fetch cards — Steam Market + CSFloat. Each card's
            // unified progress = inventory fetch + all storage units.
            _PriceFetchCard(
              priceFetch: priceFetch,
              itemCount: items.length,
              label: 'Steam Market',
              icon: Icons.attach_money,
              disabled: steamFetching,
              extraFetched: storage.steamBatchFetched,
              extraTotal: storage.steamBatchTotal,
              onFetch: () => ref.read(priceFetchProvider.notifier).fetchPrices(),
              onCancel: () {
                ref.read(priceFetchProvider.notifier).cancel();
                // Also break the storage tail (each unit's stream loop
                // checks the cancel flag at the next yield).
                ref.read(storageProvider.notifier).cancelAllPrices();
              },
            ),
            const SizedBox(height: 8),
            _PriceFetchCard(
              priceFetch: csfloatFetch,
              itemCount: items.length,
              label: 'CSFloat',
              icon: Icons.storefront,
              iconColor: Colors.blueAccent,
              disabled: csfloatFetching,
              extraFetched: storage.csfloatBatchFetched,
              extraTotal: storage.csfloatBatchTotal,
              onFetch: () => ref.read(csfloatFetchProvider.notifier).fetchPrices(),
              onCancel: () {
                ref.read(csfloatFetchProvider.notifier).cancel();
                ref.read(storageProvider.notifier).cancelAllPrices();
              },
            ),
            const SizedBox(height: 4),
            const _LastUpdatedLabel(),
            const SizedBox(height: 20),

            if (hasMoverData) ...[
              const _MoversControls(),
              const SizedBox(height: 12),

              _SectionHeader(
                title: 'Top Gainers (${moversPeriod.label})',
                icon: Icons.trending_up,
                iconColor: Colors.greenAccent,
              ),
              const SizedBox(height: 8),
              _MoversList(items: topGainers, period: moversPeriod),
              const SizedBox(height: 24),

              _SectionHeader(
                title: 'Top Losers (${moversPeriod.label})',
                icon: Icons.trending_down,
                iconColor: Colors.redAccent,
              ),
              const SizedBox(height: 8),
              _MoversList(items: topLosers, period: moversPeriod),
            ],
          ],
        ),
      ),
    );
  }
}

class _PriceFetchCard extends StatelessWidget {
  final PriceFetchState priceFetch;
  final int itemCount;
  final String label;
  final IconData icon;
  final Color? iconColor;
  final bool disabled;
  final int extraFetched;
  final int extraTotal;
  final VoidCallback onFetch;
  final VoidCallback onCancel;

  const _PriceFetchCard({
    required this.priceFetch,
    required this.itemCount,
    required this.label,
    required this.icon,
    this.iconColor,
    required this.disabled,
    required this.extraFetched,
    required this.extraTotal,
    required this.onFetch,
    required this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    final unifiedFetched = priceFetch.fetched + extraFetched;
    final unifiedTotal = priceFetch.total + extraTotal;
    final unifiedPercent =
        unifiedTotal > 0 ? unifiedFetched / unifiedTotal : 0.0;
    final inventoryFetching = priceFetch.isFetching;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (disabled) ...[
              // Single unified progress bar covering inventory + all
              // loaded storage units. Stays busy until both layers are
              // actually finished, so the home total can't tick up
              // mysteriously after the card says "Updated".
              Row(
                children: [
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      '$label: $unifiedFetched/$unifiedTotal',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  TextButton(
                    onPressed: onCancel,
                    child: const Text('Cancel'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: unifiedPercent,
                  minHeight: 6,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                inventoryFetching
                    ? priceFetch.currentItem
                    : 'Refreshing storage units...',
                style: TextStyle(color: Colors.grey[500], fontSize: 11),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ] else if (priceFetch.isDone) ...[
              Row(
                children: [
                  Icon(Icons.check_circle, color: Colors.greenAccent[400], size: 20),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      '$label: ${priceFetch.priced} of ${priceFetch.total} items priced',
                      style: TextStyle(color: Colors.greenAccent[100], fontSize: 13),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: disabled ? null : onFetch,
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('Refresh'),
                  ),
                ],
              ),
            ] else ...[
              Row(
                children: [
                  Icon(icon, color: iconColor ?? Colors.grey[500]),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Fetch $label Prices',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        Text(
                          '$itemCount items ~ ${(itemCount * 1.5 / 60).ceil()} min',
                          style: TextStyle(color: Colors.grey[500], fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: disabled ? null : onFetch,
                    icon: const Icon(Icons.download, size: 18),
                    label: const Text('Fetch'),
                  ),
                ],
              ),
              if (priceFetch.error != null) ...[
                const SizedBox(height: 8),
                Text(
                  priceFetch.error!,
                  style: const TextStyle(color: Colors.redAccent, fontSize: 12),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _SyncStatusRow extends ConsumerWidget {
  const _SyncStatusRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sync = ref.watch(firestoreSyncProvider);
    final auth = ref.watch(authProvider);

    final IconData icon;
    final Color color;
    final String text;

    if (!auth.isLoggedIn) {
      icon = Icons.cloud_off;
      color = Colors.grey;
      text = 'Cloud sync off — sign in with Steam';
    } else {
      switch (sync.status) {
        case SyncStatus.idle:
          icon = Icons.cloud_done;
          color = Colors.grey;
          text = 'Cloud sync ready';
        case SyncStatus.syncing:
          icon = Icons.cloud_upload;
          color = Colors.blueAccent;
          text = 'Syncing ${sync.message ?? ''}...';
        case SyncStatus.success:
          icon = Icons.cloud_done;
          color = Colors.greenAccent[400]!;
          text = sync.message ?? 'Synced';
        case SyncStatus.error:
          icon = Icons.cloud_off;
          color = Colors.redAccent;
          text = sync.message ?? 'Sync failed';
      }
    }

    return Row(
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 6),
        Text(text, style: TextStyle(color: color, fontSize: 11)),
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  final IconData icon;
  final Color iconColor;

  const _SectionHeader({
    required this.title,
    required this.icon,
    required this.iconColor,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 20, color: iconColor),
        const SizedBox(width: 8),
        Text(
          title,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}

/// Filter/sort controls for the Top Movers section: how far back to look, a
/// %/$ ranking toggle, a price-floor slider (excludes cheap penny-rounding
/// noise), and category chips. Writes to [moversFilterProvider]; the gainers/
/// losers lists react automatically.
class _MoversControls extends ConsumerStatefulWidget {
  const _MoversControls();

  @override
  ConsumerState<_MoversControls> createState() => _MoversControlsState();
}

class _MoversControlsState extends ConsumerState<_MoversControls> {
  static const _compact = ButtonStyle(
    visualDensity: VisualDensity.compact,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );

  final _priceCtrl = TextEditingController();
  final _priceFocus = FocusNode();

  @override
  void dispose() {
    _priceCtrl.dispose();
    _priceFocus.dispose();
    super.dispose();
  }

  /// Parse the typed value and apply it; revert the field if invalid.
  void _commitTyped() {
    final parsed = double.tryParse(_priceCtrl.text.trim());
    if (parsed != null && parsed >= 0) {
      ref.read(moversFilterProvider.notifier).setMinPrice(parsed);
    } else {
      _priceCtrl.text =
          ref.read(moversFilterProvider).minPrice.toStringAsFixed(2);
    }
  }

  @override
  Widget build(BuildContext context) {
    final filter = ref.watch(moversFilterProvider);
    final notifier = ref.read(moversFilterProvider.notifier);
    final categories = ref.watch(moverCategoriesProvider);

    // Keep the text field in sync with slider-driven changes, but don't
    // overwrite what the user is actively typing.
    if (!_priceFocus.hasFocus) {
      final formatted = filter.minPrice.toStringAsFixed(2);
      if (_priceCtrl.text != formatted) _priceCtrl.text = formatted;
    }

    // Let a typed value above the default range expand the slider so the
    // two controls never contradict each other.
    final sliderMax = filter.minPrice > 25 ? filter.minPrice : 25.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 12,
            runSpacing: 8,
            children: [
              SegmentedButton<PricePeriod>(
                segments: [
                  for (final period in PricePeriod.values)
                    ButtonSegment(value: period, label: Text(period.label)),
                ],
                selected: {filter.period},
                onSelectionChanged: (s) => notifier.setPeriod(s.first),
                showSelectedIcon: false,
                style: _compact,
              ),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: false, label: Text('%')),
                  ButtonSegment(value: true, label: Text('\$')),
                ],
                selected: {filter.rankByDollar},
                onSelectionChanged: (s) => notifier.setRankByDollar(s.first),
                showSelectedIcon: false,
                style: _compact,
              ),
            ],
          ),
        ),
        Row(
          children: [
            Expanded(
              child: Slider(
                value: filter.minPrice.clamp(0, sliderMax).toDouble(),
                min: 0,
                max: sliderMax,
                divisions: (sliderMax * 2).round(),
                label: '\$${filter.minPrice.toStringAsFixed(2)}',
                onChanged: (v) => notifier.setMinPrice(v),
              ),
            ),
            Text('Min ', style: TextStyle(color: Colors.grey[400], fontSize: 13)),
            SizedBox(
              width: 72,
              child: TextField(
                controller: _priceCtrl,
                focusNode: _priceFocus,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                textAlign: TextAlign.end,
                style: const TextStyle(fontSize: 13),
                decoration: const InputDecoration(
                  prefixText: '\$',
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(vertical: 6, horizontal: 6),
                ),
                onTapOutside: (_) {
                  if (_priceFocus.hasFocus) {
                    _priceFocus.unfocus();
                    _commitTyped();
                  }
                },
                onSubmitted: (_) => _commitTyped(),
              ),
            ),
          ],
        ),
        SizedBox(
          height: 36,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: categories.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, i) {
              final cat = categories[i];
              return ChoiceChip(
                label: Text(cat),
                selected: filter.category == cat,
                onSelected: (_) => notifier.setCategory(cat),
                visualDensity: VisualDensity.compact,
              );
            },
          ),
        ),
      ],
    );
  }
}

/// The gainers or losers. If there are none it says why, and the controls stay
/// reachable to adjust.
class _MoversList extends ConsumerWidget {
  const _MoversList({required this.items, required this.period});

  final List<CS2Item> items;
  final PricePeriod period;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (items.isNotEmpty) {
      return Column(
        children: [
          for (final item in items)
            ItemCard(
              item: item,
              period: period,
              onTap: () => context.go('/item', extra: item.marketHashName),
            ),
        ],
      );
    }
    final isKnown = ref.watch(ownedItemsProvider.select(
        (owned) => owned.any((item) => item.changeOver(period) != null)));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
      child: Text(
        isKnown
            ? 'No items match the filter — lower the min price or pick another category.'
            : 'No ${period.label} changes yet — the server needs prices from that long ago first.',
        style: TextStyle(color: Colors.grey[600], fontSize: 12),
      ),
    );
  }
}

/// When the prices are from: the server's last refresh, or your own last fetch
/// if that's newer.
class _LastUpdatedLabel extends ConsumerStatefulWidget {
  const _LastUpdatedLabel();

  @override
  ConsumerState<_LastUpdatedLabel> createState() => _LastUpdatedLabelState();
}

class _LastUpdatedLabelState extends ConsumerState<_LastUpdatedLabel> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // "today" may be yesterday by the time you come back to the app.
    _lifecycle = AppLifecycleListener(onResume: () => setState(() {}));
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  static String _describe(DateTime time) {
    final now = DateTime.now();
    final daysAgo = DateTime(now.year, now.month, now.day)
        .difference(DateTime(time.year, time.month, time.day))
        .inHours / 24; // days can be 23 or 25 hours long
    final day = switch (daysAgo.round()) {
      0 => 'today',
      1 => 'yesterday',
      _ => DateFormat('MMM d').format(time),
    };
    return '$day at ${DateFormat('h:mm a').format(time)}';
  }

  @override
  Widget build(BuildContext context) {
    // Only counts once the server's prices are on screen.
    final server = ref.watch(serverPricesProvider)?.refreshedAt;
    final own = ref.watch(lastOwnFetchProvider);
    final latest = server == null || (own != null && own.isAfter(server)) ? own : server;
    if (latest == null) return const SizedBox.shrink();
    return Text(
      'Prices updated ${_describe(latest)}',
      style: TextStyle(color: Colors.grey[600], fontSize: 11),
    );
  }
}
