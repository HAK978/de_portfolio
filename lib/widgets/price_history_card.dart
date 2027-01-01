import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../models/cs2_item.dart';
import '../providers/price_history_provider.dart';
import '../utils/errors.dart';
import 'price_chart.dart';

/// What an item sold for on Steam over time.
class PriceHistoryCard extends ConsumerWidget {
  const PriceHistoryCard({super.key, required this.item});

  final CS2Item item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
            // Coins and medals have none, so don't spend a request on them.
            if (item.isUnsellable) const _Message('This item isn\'t sold on Steam') else _history(ref),
          ],
        ),
      ),
    );
  }

  Widget _history(WidgetRef ref) {
    final history = priceHistoryProvider(item.marketHashName);
    return ref.watch(history).when(
          skipLoadingOnRefresh: false,
          loading: () => const SizedBox(
            height: 200,
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (error, _) => _Message(describeError(error), onRetry: () => ref.invalidate(history)),
          data: (data) => data.points.isEmpty
              ? const _Message('No sales on Steam yet')
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (data.savedAt case final savedAt?)
                      _SavedNotice(savedAt: savedAt, onRetry: () => ref.invalidate(history)),
                    PriceChart(data: data.points),
                  ],
                ),
        );
  }
}

/// Shown above a chart that's an older copy.
class _SavedNotice extends StatelessWidget {
  const _SavedNotice({required this.savedAt, required this.onRetry});

  final DateTime savedAt;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            'Saved ${DateFormat('MMM d, h:mm a').format(savedAt)}. Steam isn\'t answering right now.',
            style: const TextStyle(color: Colors.orangeAccent, fontSize: 12),
          ),
        ),
        TextButton(onPressed: onRetry, child: const Text('Try again')),
      ],
    );
  }
}

/// What to show instead of a chart.
class _Message extends StatelessWidget {
  const _Message(this.text, {this.onRetry});

  final String text;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 200,
      child: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.show_chart, size: 48, color: Colors.grey[600]),
            const SizedBox(height: 8),
            Text(text, textAlign: TextAlign.center, style: TextStyle(color: Colors.grey[500])),
            if (onRetry != null) TextButton(onPressed: onRetry, child: const Text('Try again')),
          ],
        ),
      ),
    );
  }
}
