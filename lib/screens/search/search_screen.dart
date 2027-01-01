import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/cs2_item.dart';
import '../../models/item_filters.dart';
import '../../providers/cs2_database_provider.dart';
import '../../providers/list_filters.dart';
import '../../providers/preferences_provider.dart';
import '../../providers/search_compare_provider.dart';
import '../../providers/search_history_provider.dart';
import '../../providers/search_prices_provider.dart';
import '../../services/case_pool.dart';
import '../../services/csfloat_service.dart';
import '../../theme/app_theme.dart';
import '../../utils/errors.dart';
import '../../widgets/item_thumbnail.dart';
import '../../widgets/list_filter_controls.dart';

part 'search_filters.dart';
part 'search_results.dart';
part 'search_compare.dart';
part 'search_filter_sheet.dart';

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: ref.read(searchCatalogQueryProvider),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _showFilterSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => const _SearchFilterSheet(),
    );
  }

  void _showCompareSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => const _CompareSheet(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final catalogAsync = ref.watch(cs2DatabaseProvider);
    final query = ref.watch(searchCatalogQueryProvider).trim().toLowerCase();

    final hasFilters = ref.watch(hasSearchFiltersProvider);
    final currentSort = ref.watch(searchSortProvider);

    // "Other wears" on an item page searches from outside this screen.
    ref.listen(searchCatalogQueryProvider, (_, query) {
      if (_controller.text != query) _controller.text = query;
    });

    // Prices are fetched only when the user taps the "Load prices"
    // button below — never automatically — so they can compose their
    // query + filters without burning API budget on partial matches.

    return Scaffold(
      appBar: AppBar(
        title: const Text('Search', style: TextStyle(fontWeight: FontWeight.w700)),
        actions: [
          IconButton(
            icon: Badge(
              isLabelVisible: hasFilters,
              smallSize: 8,
              child: const Icon(Icons.filter_list),
            ),
            tooltip: 'Filters',
            onPressed: catalogAsync.isLoading ? null : _showFilterSheet,
          ),
          _CompareIconButton(onTap: _showCompareSheet),
          PopupMenuButton<SearchSortOption>(
            icon: const Icon(Icons.sort),
            tooltip: 'Sort',
            onSelected: (o) =>
                ref.read(searchSortProvider.notifier).set(o),
            itemBuilder: (_) => SearchSortOption.values.map((o) {
              return PopupMenuItem(
                value: o,
                child: Row(
                  children: [
                    if (o == currentSort)
                      const Icon(Icons.check, size: 18)
                    else
                      const SizedBox(width: 18),
                    const SizedBox(width: 8),
                    Text(o.label),
                  ],
                ),
              );
            }).toList(),
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh catalog',
            onPressed: catalogAsync.isLoading
                ? null
                : () => ref.read(cs2DatabaseProvider.notifier).refresh(),
          ),
          IconButton(
            icon: const Icon(Icons.settings),
            tooltip: 'Settings',
            onPressed: () => context.push('/settings'),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: TextField(
              controller: _controller,
              autofocus: false,
              textInputAction: TextInputAction.search,
              onChanged: (v) =>
                  ref.read(searchCatalogQueryProvider.notifier).set(v),
              decoration: InputDecoration(
                hintText: 'Search any CS2 item...',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _controller.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear, size: 20),
                        onPressed: () {
                          _controller.clear();
                          ref.read(searchCatalogQueryProvider.notifier).set('');
                        },
                      )
                    : null,
                filled: true,
                fillColor: Theme.of(context).colorScheme.surface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          const _ActiveFilterChipsRow(),
          const _LoadPricesButton(),
          const _CsfloatKeyNotice(),
          Expanded(
            child: catalogAsync.when(
              loading: () => const Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(),
                    SizedBox(height: 12),
                    Text('Downloading CS2 item catalog...'),
                    SizedBox(height: 4),
                    Text(
                      'First load only — cached afterwards',
                      style: TextStyle(color: Colors.grey, fontSize: 12),
                    ),
                  ],
                ),
              ),
              error: (e, _) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.error_outline, size: 48, color: Colors.redAccent),
                      const SizedBox(height: 12),
                      Text(
                        describeError(e, service: 'the item list'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.redAccent),
                      ),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        icon: const Icon(Icons.refresh),
                        label: const Text('Retry'),
                        onPressed: () =>
                            ref.read(cs2DatabaseProvider.notifier).refresh(),
                      ),
                    ],
                  ),
                ),
              ),
              data: (items) => _ResultList(
                allItems: items,
                hasQuery: query.isNotEmpty,
                onTap: (item) {
                  // Carry already-fetched prices into the detail screen
                  // so it doesn't re-hit the APIs.
                  final prices = ref.read(searchPricesProvider);
                  final enriched = item.copyWith(
                    currentPrice:
                        prices.steam[item.marketHashName] ?? item.currentPrice,
                    csfloatPrice:
                        prices.csfloat[item.marketHashName] ?? item.csfloatPrice,
                  );
                  ref
                      .read(searchHistoryProvider.notifier)
                      .record(item.marketHashName);
                  context.go('/search/item', extra: enriched);
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}
