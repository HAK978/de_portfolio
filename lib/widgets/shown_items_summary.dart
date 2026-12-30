import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../models/cs2_item.dart';
import '../providers/preferences_provider.dart';
import '../utils/money.dart';

/// "12 unique · 340 total · $56.78" for the items a search or filter leaves.
class ShownItemsSummary extends ConsumerWidget {
  const ShownItemsSummary({super.key, required this.items, this.hiddenCount = 0});

  final Iterable<CS2Item> items;

  /// Items left out because you can't sell them.
  final int hiddenCount;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final names = <String>{};
    var quantity = 0;
    var value = 0.0;
    for (final item in items) {
      names.add(item.marketHashName);
      quantity += item.quantity;
      value += item.currentPrice * item.quantity;
    }
    return Text(
      [
        '${names.length} unique',
        '$quantity total',
        money(value, hidden: ref.watch(hideAmountsProvider)),
        if (hiddenCount > 0) '$hiddenCount hidden',
      ].join(' · '),
      style: TextStyle(color: Colors.grey[500], fontSize: 12),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}
