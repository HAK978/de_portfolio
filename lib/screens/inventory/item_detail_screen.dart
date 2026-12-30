import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../models/cs2_item.dart';
import '../../providers/cs2_database_provider.dart';
import '../../providers/inventory_provider.dart';
import '../../providers/preferences_provider.dart';
import '../../providers/price_history_provider.dart';
import '../../providers/price_provider.dart';
import '../../providers/server_prices_provider.dart';
import '../../services/case_pool.dart';
import '../../services/cs2_database_service.dart';
import '../../services/market_links.dart';
import '../../services/price_service.dart' show MarketItemResult;
import '../../theme/app_theme.dart';
import '../../utils/errors.dart';
import '../../utils/money.dart';
import '../../widgets/case_drop_status_badge.dart';
import '../../widgets/float_bar.dart';
import '../../widgets/image_viewer.dart';
import '../../widgets/price_change_badge.dart';
import '../../widgets/price_chart.dart';
import '../search/search_screen.dart' show searchOtherWears;

class ItemDetailScreen extends ConsumerStatefulWidget {
  final String itemId;
  final CS2Item? passedItem;
  const ItemDetailScreen({super.key, required this.itemId, this.passedItem});

  @override
  ConsumerState<ItemDetailScreen> createState() => _ItemDetailScreenState();
}

class _ItemDetailScreenState extends ConsumerState<ItemDetailScreen> {
  CS2Item? _enriched;
  bool _fetchingPrices = false;
  String? _fetchError;

  /// The same item can be open in two tabs, so its name wouldn't be unique.
  final _imageTag = Object();

  @override
  void initState() {
    super.initState();
    // Catalog-search items arrive with price 0 — fetch Steam + CSFloat
    // now, unless the Search tab already populated them via the list
    // price fetch (in which case currentPrice > 0 or csfloatPrice != null).
    final p = widget.passedItem;
    if (p != null && p.location == 'search') {
      final alreadyPriced = p.currentPrice > 0 || p.csfloatPrice != null;
      if (!alreadyPriced) {
        _fetchingPrices = true;
        // Can't call ref.read in initState before first build completes;
        // defer to the next frame so the providers are ready.
        WidgetsBinding.instance.addPostFrameCallback((_) => _fetchPrices(p));
      }
    }
  }

  Future<void> _fetchPrices(CS2Item item) async {
    try {
      await ref.read(csfloatApiKeyProvider.notifier).loaded;
      if (!mounted) return;
      final priceService = ref.read(priceServiceProvider);
      final csfloatService = ref.read(csfloatServiceProvider);

      // Use search/render instead of priceoverview — priceoverview
      // routinely returns "not listed" for items that have live
      // listings (it only reflects items with *recent sales*).
      final [steamMatch as MarketItemResult?, csfloatPrice as double?] = await Future.wait([
        priceService.fetchPriceViaSearch(item.marketHashName),
        csfloatService.fetchPrice(item.marketHashName),
      ]);

      if (!mounted) return;

      setState(() {
        _enriched = item.copyWith(
          currentPrice: steamMatch?.price ?? 0.0,
          csfloatPrice: csfloatPrice,
        );
        _fetchingPrices = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _fetchingPrices = false;
        _fetchError = describeError(e, service: 'the markets');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // Priority: freshly-fetched enriched item > passed item > inventory lookup
    CS2Item? item = _enriched ?? widget.passedItem;
    if (item == null) {
      final itemsAsync = ref.watch(inventoryProvider);
      final items = itemsAsync.when(
        data: (data) => data,
        loading: () => <CS2Item>[],
        error: (_, _) => <CS2Item>[],
      );
      item = items.where((i) => i.id == widget.itemId).firstOrNull;
    }

    if (item == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('Item not found')),
      );
    }

    final rarityColor = CS2Colors.fromRarity(item.rarity);
    final isSearchItem = item.location == 'search';

    return Scaffold(
      appBar: AppBar(
        title: Text(item.name),
        actions: [
          if (isSearchItem)
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'Refresh prices',
              onPressed: _fetchingPrices
                  ? null
                  : () {
                      // Capture into a non-nullable local — Dart demotes
                      // the promoted type inside a closure.
                      final target = item!;
                      setState(() {
                        _fetchingPrices = true;
                        _fetchError = null;
                      });
                      _fetchPrices(target);
                    },
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _ItemImage(imageUrl: item.imageUrl, heroTag: _imageTag, borderColor: rarityColor),
          const SizedBox(height: 20),

          // Name + rarity badge
          Row(
            children: [
              Expanded(
                child: Text(
                  item.displayName,
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: rarityColor.withAlpha(30),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: rarityColor.withAlpha(100)),
                ),
                child: Text(
                  item.rarity,
                  style: TextStyle(
                    color: rarityColor,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (item.isStatTrak)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.orange.withAlpha(30),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Text(
                    'StatTrak™',
                    style: TextStyle(
                      color: Colors.orange,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              CaseDropStatusBadge(
                status: classifyContainer(
                  marketHashName: item.marketHashName,
                  weaponType: item.weaponType,
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),

          // Price section
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: _fetchingPrices
                  ? _priceLoadingBlock()
                  : _priceBlock(item, showNotListed: isSearchItem),
            ),
          ),
          if (!item.isUnsellable) ...[
            const SizedBox(height: 12),
            _LinksRow(item: item),
          ],
          const SizedBox(height: 12),

          // Details section
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  _DetailRow(label: 'Weapon Type', value: item.weaponType),
                  _DetailRow(label: 'Skin', value: item.skinName.isEmpty ? 'N/A' : item.skinName),
                  if (item.wear != null) _DetailRow(label: 'Wear', value: item.wear!),
                  if (item.floatValue != null) ...[
                    _DetailRow(label: 'Float', value: item.floatValue!.toStringAsFixed(6)),
                    FloatBar(floats: [for (final copy in item.copies) copy.float]),
                    if (item.copies case [ItemCopy(:final pattern?)])
                      _DetailRow(label: 'Pattern', value: '$pattern'),
                  ],
                  if (item.collection != null && item.collection!.isNotEmpty)
                    _DetailRow(label: 'Collection', value: item.collection!),
                  // Hide quantity / location / total-value rows for search items —
                  // they represent the catalog entry, not something the user owns.
                  if (!isSearchItem) ...[
                    _DetailRow(label: 'Quantity', value: '${item.quantity}'),
                    _DetailRow(label: 'Location', value: item.location),
                    if (item.quantity > 1)
                      _DetailRow(
                        label: 'Total Value',
                        value: money(
                          item.currentPrice * item.quantity,
                          hidden: ref.watch(hideAmountsProvider),
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
          if (item.copies.length > 1) ...[
            const SizedBox(height: 12),
            _CopiesCard(copies: item.copies),
          ],
          const SizedBox(height: 12),

          // Price history chart — kept above the (long, collapsible)
          // case-contents list so it's reachable without scrolling past
          // every drop.
          _PriceHistorySection(marketHashName: item.marketHashName),

          // "Contains" drops section — only for containers that have
          // drop data loaded from ByMykel. Collapsible (see widget).
          if (item.weaponType == 'Container')
            _CaseContentsSection(marketHashName: item.marketHashName),
        ],
      ),
    );
  }

  Widget _priceLoadingBlock() {
    return Row(
      children: [
        const SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            'Fetching Steam + CSFloat prices...',
            style: TextStyle(color: Colors.grey[300]),
          ),
        ),
      ],
    );
  }

  Widget _priceBlock(CS2Item item, {required bool showNotListed}) {
    // Say why there's no price instead of rendering "$0.00".
    final steamMissing = item.currentPrice <= 0;
    final whyMissing = showNotListed
        ? 'Not listed'
        : item.isUnsellable
            ? "Can't be sold"
            : 'No price yet';
    final showCsfloat = item.csfloatPrice != null || showNotListed;
    final keyRejected = ref.watch(csfloatServiceProvider).keyRejected;
    final server = ref.watch(
        serverPricesProvider.select((prices) => prices?.byName[item.marketHashName]));
    // Items opened from Search don't carry it, but the server may know it.
    final buffPrice = item.buffPrice ?? server?.buffPrice;
    final averages = {
      '7d': ?server?.average7d,
      '30d': ?server?.average30d,
      '90d': ?server?.average90d,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Steam Market',
          style: TextStyle(color: Colors.grey[400], fontSize: 14),
        ),
        const SizedBox(height: 4),
        Text(
          steamMissing ? whyMissing : '\$${item.currentPrice.toStringAsFixed(2)}',
          style: TextStyle(
            fontSize: steamMissing ? 16 : 28,
            fontWeight: FontWeight.w800,
            color: steamMissing ? Colors.grey[500] : null,
          ),
        ),
        if (showCsfloat) ...[
          const SizedBox(height: 12),
          Text(
            'CSFloat',
            style: TextStyle(color: Colors.grey[400], fontSize: 14),
          ),
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                item.csfloatPrice != null
                    ? '\$${item.csfloatPrice!.toStringAsFixed(2)}'
                    : keyRejected
                        ? 'Needs a valid API key (Settings)'
                        : 'No listings',
                style: TextStyle(
                  fontSize: item.csfloatPrice != null ? 22 : 16,
                  fontWeight: FontWeight.w700,
                  color: item.csfloatPrice != null
                      ? Colors.blueAccent[100]
                      : Colors.grey[500],
                ),
              ),
              if (item.csfloatPrice case final price? when item.currentPrice > 0)
                _VersusSteam(price: price, steamPrice: item.currentPrice),
            ],
          ),
        ],
        if (buffPrice != null) ...[
          const SizedBox(height: 12),
          Text(
            'Buff163',
            style: TextStyle(color: Colors.grey[400], fontSize: 14),
          ),
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                '\$${buffPrice.toStringAsFixed(2)}',
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  color: MarketColors.buff,
                ),
              ),
              if (item.currentPrice > 0)
                _VersusSteam(price: buffPrice, steamPrice: item.currentPrice),
            ],
          ),
        ],
        if (_fetchError != null) ...[
          const SizedBox(height: 8),
          Text(
            _fetchError!,
            style: const TextStyle(color: Colors.redAccent, fontSize: 12),
          ),
        ],
        if (!showNotListed && !steamMissing) ...[
          const SizedBox(height: 16),
          Row(
            children: [
              _PriceChangeColumn(label: '24h', percentage: item.priceChange24h),
              const SizedBox(width: 24),
              _PriceChangeColumn(label: '7d', percentage: item.priceChange7d),
              const SizedBox(width: 24),
              _PriceChangeColumn(label: '30d', percentage: item.priceChange30d),
            ],
          ),
        ],
        if (averages.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            'Average Steam price',
            style: TextStyle(color: Colors.grey[400], fontSize: 14),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 24,
            runSpacing: 8,
            children: [
              for (final MapEntry(key: period, value: price) in averages.entries)
                Column(
                  children: [
                    Text(period, style: TextStyle(color: Colors.grey[400], fontSize: 12)),
                    const SizedBox(height: 2),
                    Text(
                      money(price),
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// The item's picture. Tap it to see it full screen.
class _ItemImage extends StatelessWidget {
  const _ItemImage({required this.imageUrl, required this.heroTag, required this.borderColor});

  final String imageUrl;
  final Object heroTag;
  final Color borderColor;

  static const _missing = Icon(Icons.broken_image, size: 64, color: Colors.white24);

  @override
  Widget build(BuildContext context) {
    final hasImage = imageUrl.isNotEmpty;
    return Semantics(
      button: hasImage,
      label: hasImage ? 'Show the picture full screen' : null,
      child: Material(
        color: Colors.white.withAlpha(8),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: borderColor.withAlpha(80)),
        ),
        child: SizedBox(
          height: 200,
          child: !hasImage
              ? const Center(child: _missing)
              : InkWell(
                  onTap: () => ImageViewer.open(context, imageUrl: imageUrl, heroTag: heroTag),
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: Hero(
                          tag: heroTag,
                          child: CachedNetworkImage(
                            imageUrl: imageUrl,
                            fit: BoxFit.contain,
                            placeholder: (_, _) => const Center(child: CircularProgressIndicator()),
                            errorWidget: (_, _, _) => _missing,
                          ),
                        ),
                      ),
                      const Positioned(
                        right: 10,
                        bottom: 10,
                        child: Icon(Icons.fullscreen, size: 22, color: Colors.white38),
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}

/// Opens the item on a market's website, or its other wears in Search.
class _LinksRow extends ConsumerWidget {
  const _LinksRow({required this.item});

  final CS2Item item;

  Future<void> _open(BuildContext context, MarketSite site) async {
    var opened = false;
    try {
      opened = await launchUrl(
        site.urlFor(item.marketHashName),
        mode: LaunchMode.externalApplication,
      );
    } catch (e) {
      debugPrint('Could not open ${site.label}: $e');
    }
    if (opened || !context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Could not open ${site.label}. Is a browser installed?')),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        for (final site in MarketSite.values)
          ActionChip(
            avatar: const Icon(Icons.open_in_new, size: 16),
            label: Text(site.label),
            tooltip: 'Open on ${site.label}',
            onPressed: () => _open(context, site),
          ),
        if (item.wear != null)
          ActionChip(
            avatar: const Icon(Icons.search, size: 16),
            label: const Text('Other wears'),
            onPressed: () => searchOtherWears(context, ref, item),
          ),
      ],
    );
  }
}

/// "-13.1% vs Steam", green when cheaper.
class _VersusSteam extends StatelessWidget {
  const _VersusSteam({required this.price, required this.steamPrice});

  final double price;
  final double steamPrice;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 10),
      child: Text(
        '${signedPercent((price / steamPrice - 1) * 100)} vs Steam',
        style: TextStyle(
          color: price < steamPrice ? Colors.greenAccent : Colors.redAccent,
          fontSize: 13,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _PriceChangeColumn extends StatelessWidget {
  final String label;
  final double? percentage;

  const _PriceChangeColumn({required this.label, required this.percentage});

  @override
  Widget build(BuildContext context) {
    final pct = percentage;
    return Column(
      children: [
        Text(label, style: TextStyle(color: Colors.grey[400], fontSize: 12)),
        const SizedBox(height: 4),
        // Null = the server baseline for this window hasn't matured yet
        // (7d needs a week of data, 30d a month) — show a dash, not 0%.
        if (pct == null)
          Text('—', style: TextStyle(color: Colors.grey[600], fontSize: 13))
        else
          PriceChangeBadge(percentage: pct),
      ],
    );
  }
}

/// Every copy you own, lowest float first.
class _CopiesCard extends StatelessWidget {
  const _CopiesCard({required this.copies});

  final List<ItemCopy> copies;

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(color: Colors.grey[400], fontSize: 13);
    const strong = TextStyle(fontWeight: FontWeight.w500);

    Widget row(Widget number, Widget float, Widget pattern) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(
            children: [
              SizedBox(width: 40, child: number),
              Expanded(child: float),
              pattern,
            ],
          ),
        );

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Your copies (${copies.length})', style: TextStyle(color: Colors.grey[400], fontSize: 14)),
            const SizedBox(height: 6),
            row(const SizedBox.shrink(), Text('Float', style: muted), Text('Pattern', style: muted)),
            for (final (i, copy) in copies.indexed)
              row(
                Text('${i + 1}', style: muted),
                Text(copy.float.toStringAsFixed(6), style: strong),
                Text(copy.pattern?.toString() ?? '—', style: strong),
              ),
          ],
        ),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  final String label;
  final String value;

  const _DetailRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(color: Colors.grey[400])),
          const SizedBox(width: 16),
          // Expanded + right-align so long values (collections, floats)
          // wrap instead of overflowing the row.
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }
}

/// Loads and displays the price history chart for an item.
///
/// Uses a FutureProvider.family to fetch data — shows a loading
/// spinner while fetching, an error state if it fails, and the
/// interactive chart when data is available.
class _PriceHistorySection extends ConsumerWidget {
  final String marketHashName;

  const _PriceHistorySection({required this.marketHashName});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final historyAsync = ref.watch(priceHistoryProvider(marketHashName));

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Price History',
              style: TextStyle(color: Colors.grey[400], fontSize: 14),
            ),
            const SizedBox(height: 12),
            historyAsync.when(
              loading: () => const SizedBox(
                height: 200,
                child: Center(child: CircularProgressIndicator()),
              ),
              error: (error, _) => SizedBox(
                height: 200,
                child: Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.show_chart, size: 48, color: Colors.grey[600]),
                      const SizedBox(height: 8),
                      Text(
                        'Could not load price history',
                        style: TextStyle(color: Colors.grey[600]),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Steam login may be required',
                        style: TextStyle(color: Colors.grey[700], fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ),
              data: (data) {
                if (data == null || data.isEmpty) {
                  return SizedBox(
                    height: 200,
                    child: Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.show_chart, size: 48, color: Colors.grey[600]),
                          const SizedBox(height: 8),
                          Text(
                            'No price history available',
                            style: TextStyle(color: Colors.grey[600]),
                          ),
                        ],
                      ),
                    ),
                  );
                }
                return PriceChart(data: data);
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Shows the list of possible drops for a container (case, capsule,
/// sticker package, etc.). Data comes from ByMykel's `contains` and
/// `contains_rare` arrays, cached alongside the catalog. Returns an
/// empty sliver if the item isn't in the catalog or has no drop data.
/// Drops are grouped by rarity with the same rarity-tier colors used
/// throughout the app; rare drops (knives/gloves/gold stickers) get
/// their own highlighted section at the top.
class _CaseContentsSection extends ConsumerWidget {
  final String marketHashName;

  const _CaseContentsSection({required this.marketHashName});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final contents = ref.watch(caseContentsProvider)[marketHashName];
    if (contents == null || contents.isEmpty) return const SizedBox.shrink();

    // Group the common pool by rarity so the list reads top-to-bottom
    // as Covert → Classified → Restricted → … (tier colors guide the eye).
    const rarityOrder = [
      'Covert',
      'Classified',
      'Restricted',
      'Mil-Spec Grade',
      'Industrial Grade',
      'Consumer Grade',
      'Extraordinary',
      'Exotic',
      'Remarkable',
      'High Grade',
      'Base Grade',
    ];
    final grouped = <String, List<CaseDrop>>{};
    for (final d in contents.contains) {
      grouped.putIfAbsent(d.rarity, () => []).add(d);
    }
    final orderedRarities = [
      ...rarityOrder.where(grouped.containsKey),
      ...grouped.keys.where((r) => !rarityOrder.contains(r)),
    ];

    final skinCount = contents.contains.length + contents.containsRare.length;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        child: ExpansionTile(
          // Collapsed by default so the chart above stays the focus and
          // the long drop list doesn't bury the rest of the page.
          initiallyExpanded: false,
          tilePadding: const EdgeInsets.symmetric(horizontal: 16),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          title: Text(
            'Contains ($skinCount skins)',
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
          children: [
            if (contents.containsRare.isNotEmpty) ...[
              Text(
                'Rare Special Item',
                style: TextStyle(
                  color: Colors.amber[300],
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              ...contents.containsRare.map(
                (d) => _CaseDropTile(drop: d),
              ),
              const Divider(height: 24),
            ],
            for (final rarity in orderedRarities) ...[
              Text(
                rarity,
                style: TextStyle(
                  color: _parseHexColor(grouped[rarity]!.first.rarityColor),
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              ...grouped[rarity]!.map((d) => _CaseDropTile(drop: d)),
              const SizedBox(height: 10),
            ],
          ],
        ),
      ),
    );
  }
}

class _CaseDropTile extends StatelessWidget {
  final CaseDrop drop;

  const _CaseDropTile({required this.drop});

  @override
  Widget build(BuildContext context) {
    final color = _parseHexColor(drop.rarityColor);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Container(
            width: 4,
            height: 32,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 48,
            height: 32,
            child: drop.imageUrl.isEmpty
                ? const Icon(Icons.image_not_supported,
                    color: Colors.white24, size: 16)
                : Image.network(
                    drop.imageUrl,
                    fit: BoxFit.contain,
                    // ~4x display height for hi-DPI sharpness (~32px tall).
                    cacheHeight: 128,
                    errorBuilder: (_, _, _) => const Icon(
                      Icons.broken_image,
                      color: Colors.white24,
                      size: 16,
                    ),
                    loadingBuilder: (context, child, progress) =>
                        progress == null ? child : const SizedBox.shrink(),
                  ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              drop.name,
              style: const TextStyle(fontSize: 13),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

Color _parseHexColor(String hex) {
  final clean = hex.replaceAll('#', '');
  if (clean.length != 6) return const Color(0xFFB0C3D9);
  final value = int.tryParse(clean, radix: 16);
  if (value == null) return const Color(0xFFB0C3D9);
  return Color(0xFF000000 | value);
}
