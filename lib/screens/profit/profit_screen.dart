import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/cs2_item.dart';
import '../../models/purchase.dart';
import '../../providers/inventory_provider.dart';
import '../../providers/preferences_provider.dart';
import '../../providers/purchases_provider.dart';
import '../../services/profit.dart';
import '../../utils/errors.dart';
import '../../utils/money.dart';
import '../../widgets/item_thumbnail.dart';
import '../../widgets/paid_card.dart';
import '../../widgets/paid_dialog.dart';

final _count = NumberFormat.decimalPattern();

/// What everything cost and what it made, with ways to fill in the prices.
class ProfitScreen extends ConsumerStatefulWidget {
  const ProfitScreen({super.key});

  @override
  ConsumerState<ProfitScreen> createState() => _ProfitScreenState();
}

class _ProfitScreenState extends ConsumerState<ProfitScreen> {
  bool _showsUnpaid = false;
  bool _lossesFirst = false;

  @override
  Widget build(BuildContext context) {
    final records = ref.watch(purchasesProvider);
    final paid = [
      for (final (:item, :paid, :profit) in ref.watch(paidItemsProvider))
        if (profit != null) (item: item, paid: paid, profit: profit),
    ]..sort((a, b) => _lossesFirst
        ? a.profit.dollars.compareTo(b.profit.dollars)
        : b.profit.dollars.compareTo(a.profit.dollars));
    final unpaid = [...ref.watch(unpaidItemsProvider)]
      ..sort((a, b) => (b.currentPrice * b.quantity).compareTo(a.currentPrice * a.quantity));

    return Scaffold(
      appBar: AppBar(title: const Text('Profit')),
      body: records.hasError
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(describeError(records.error!), textAlign: TextAlign.center),
              ),
            )
          : CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  sliver: SliverList.list(children: [
                    const _Summary(),
                    const SizedBox(height: 12),
                    const _LookupCard(),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: SegmentedButton<bool>(
                            segments: [
                              ButtonSegment(value: false, label: Text('Known (${paid.length})')),
                              ButtonSegment(value: true, label: Text('Missing (${unpaid.length})')),
                            ],
                            selected: {_showsUnpaid},
                            showSelectedIcon: false,
                            onSelectionChanged: (choice) => setState(() => _showsUnpaid = choice.single),
                          ),
                        ),
                        if (!_showsUnpaid)
                          IconButton(
                            icon: Icon(_lossesFirst ? Icons.trending_down : Icons.trending_up),
                            tooltip: _lossesFirst ? 'Show gains first' : 'Show losses first',
                            onPressed: () => setState(() => _lossesFirst = !_lossesFirst),
                          ),
                      ],
                    ),
                  ]),
                ),
                if (_showsUnpaid)
                  SliverList.builder(
                    itemCount: unpaid.length,
                    itemBuilder: (_, i) => _UnpaidRow(item: unpaid[i]),
                  )
                else
                  SliverList.builder(
                    itemCount: paid.length,
                    itemBuilder: (_, i) => _PaidRow(
                      item: paid[i].item,
                      paid: paid[i].paid,
                      profit: paid[i].profit,
                    ),
                  ),
                const SliverToBoxAdapter(child: SizedBox(height: 24)),
              ],
            ),
    );
  }
}

class _Summary extends ConsumerWidget {
  const _Summary();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final total = ref.watch(totalProfitProvider);
    final hidden = ref.watch(hideAmountsProvider);
    final grey = TextStyle(color: Colors.grey[400], fontSize: 13);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: total == null
            ? Text('Look up what you paid below, or type prices in yourself.', style: grey)
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Total profit', style: grey),
                  const SizedBox(height: 4),
                  Text(
                    profitText(total, hidden: hidden),
                    style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      color: profitColor(total.dollars),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'You paid ${money(total.paid, hidden: hidden)}. '
                    'Now worth ${money(total.worth, hidden: hidden)} on Steam.',
                    style: grey,
                  ),
                  Text(
                    'Based on ${_count.format(total.copies)} of your '
                    '${_count.format(ref.watch(totalItemCountProvider))} items.',
                    style: grey,
                  ),
                ],
              ),
      ),
    );
  }
}

/// Looks up purchases on the markets that can list them.
class _LookupCard extends StatelessWidget {
  const _LookupCard();

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 8, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Look up what you paid', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(
              'In dollars, including fees and tax.',
              style: TextStyle(color: Colors.grey[400], fontSize: 12),
            ),
            for (final source in PurchaseSource.values) _LookupRow(source: source),
          ],
        ),
      ),
    );
  }
}

class _LookupRow extends ConsumerWidget {
  const _LookupRow({required this.source});

  final PurchaseSource source;

  static final _time = DateFormat('MMM d, h:mm a');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lookup = ref.watch(purchaseLookupProvider(source));
    final known = ref.watch(purchasesProvider.select((records) => records.asData?.value.bought[source]));
    final progress = lookup.progress;

    final status = switch (lookup) {
      PurchaseLookup(isRunning: true) when progress == null => 'Starting...',
      PurchaseLookup(isRunning: true) when progress!.isWaiting =>
        '${source.label} asked to slow down. Continuing in a moment...',
      PurchaseLookup(isRunning: true) =>
        'Read ${_count.format(progress!.read)} of ${_count.format(progress.total)}...',
      _ when known == null => 'Not looked up yet',
      _ => '${_count.format(known.purchases.length)} '
          '${known.purchases.length == 1 ? 'purchase' : 'purchases'}, updated ${_time.format(known.updatedAt)}',
    };

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(source.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text(status, style: TextStyle(color: Colors.grey[400], fontSize: 12)),
                    if (!lookup.isRunning && known != null && known.unread > 0)
                      _Notice('${_count.format(known.unread)} older entries are still missing.'),
                    if (lookup.problem case final problem?) _Notice(problem),
                    if (lookup.unconverted > 0)
                      _Notice('${lookup.unconverted} in another currency couldn\'t be turned into dollars.'),
                  ],
                ),
              ),
              TextButton(
                onPressed:
                    lookup.isRunning ? null : () => ref.read(purchaseLookupProvider(source).notifier).run(),
                child: Text(switch (known) {
                  null => 'Look up',
                  _ when known.unread > 0 => 'Continue',
                  _ => 'Update',
                }),
              ),
            ],
          ),
          if (lookup.isRunning)
            Padding(
              padding: const EdgeInsets.only(top: 6, right: 8),
              child: LinearProgressIndicator(
                backgroundColor: Colors.white12,
                value: progress == null || progress.total == 0 ? null : progress.read / progress.total,
              ),
            ),
        ],
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice(this.text);

  final String text;

  @override
  Widget build(BuildContext context) =>
      Text(text, style: const TextStyle(color: Colors.orangeAccent, fontSize: 12));
}

/// One line in either list. Opens the item.
class _ItemRow extends StatelessWidget {
  const _ItemRow({required this.item, required this.subtitle, required this.trailing});

  final CS2Item item;
  final String subtitle;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => context.push('/item', extra: item.marketHashName),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            ItemThumbnail(item.imageUrl, width: 64, height: 48),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.displayName,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  Text(subtitle, style: TextStyle(color: Colors.grey[400], fontSize: 12)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            trailing,
          ],
        ),
      ),
    );
  }
}

class _PaidRow extends ConsumerWidget {
  const _PaidRow({required this.item, required this.paid, required this.profit});

  final CS2Item item;
  final Paid paid;
  final Profit profit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hidden = ref.watch(hideAmountsProvider);
    final color = profitColor(profit.dollars);
    final percent = profit.percent;
    return _ItemRow(
      item: item,
      subtitle: '${paid.copies > 1 ? '${_count.format(paid.copies)} × ' : ''}'
          '${money(paid.each, hidden: hidden)} → ${money(item.currentPrice)}',
      trailing: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            hidden ? hiddenMoney : signedMoney(profit.dollars),
            style: TextStyle(color: color, fontWeight: FontWeight.w700),
          ),
          if (percent != null) Text(signedPercent(percent), style: TextStyle(color: color, fontSize: 12)),
        ],
      ),
    );
  }
}

class _UnpaidRow extends StatelessWidget {
  const _UnpaidRow({required this.item});

  final CS2Item item;

  @override
  Widget build(BuildContext context) {
    return _ItemRow(
      item: item,
      subtitle: '${item.quantity > 1 ? '${_count.format(item.quantity)} × ' : ''}${money(item.currentPrice)} now',
      trailing: TextButton(onPressed: () => askWhatWasPaid(context, item), child: const Text('Add price')),
    );
  }
}
