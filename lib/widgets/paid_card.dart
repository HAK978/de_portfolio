import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../providers/inventory_provider.dart';
import '../providers/preferences_provider.dart';
import '../providers/purchases_provider.dart';
import '../services/profit.dart';
import '../utils/money.dart';
import 'paid_dialog.dart';

/// Green for a gain, red for a loss, grey if there's practically none.
Color profitColor(double dollars) => dollars.abs() < 0.005
    ? Colors.grey[400]!
    : dollars > 0
        ? Colors.greenAccent
        : Colors.redAccent;

/// "+$1.20 (+10.0%)", or just the percentage while amounts are hidden.
String profitText(Profit profit, {required bool hidden}) {
  final percent = profit.percent;
  if (hidden) return percent == null ? hiddenMoney : signedPercent(percent);
  return percent == null
      ? signedMoney(profit.dollars)
      : '${signedMoney(profit.dollars)} (${signedPercent(percent)})';
}

/// What the user paid for an item and what they made on it. Covers every copy
/// they own, in the inventory and in storage units. Empty if they have none.
class PaidCard extends ConsumerWidget {
  const PaidCard({super.key, required this.marketHashName});

  final String marketHashName;

  static const _shownPurchases = 5;
  static final _date = DateFormat('MMM d, y');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final owned = ref.watch(ownedItemsProvider.select((items) =>
        items.where((item) => item.marketHashName == marketHashName).firstOrNull));
    if (owned == null) return const SizedBox.shrink();
    final entry = ref.watch(paidItemsProvider.select((entries) =>
        entries.where((entry) => entry.item.marketHashName == marketHashName).firstOrNull));
    final hidden = ref.watch(hideAmountsProvider);
    final grey = TextStyle(color: Colors.grey[400], fontSize: 13);

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text('What you paid', style: TextStyle(color: Colors.grey[400], fontSize: 14)),
                  ),
                  TextButton(
                    onPressed: () => askWhatWasPaid(context, owned),
                    child: Text(entry == null ? 'Add price' : 'Edit'),
                  ),
                ],
              ),
              if (entry == null)
                Text('Not known yet', style: grey)
              else
                ..._details(entry.paid, entry.profit, owned.quantity, hidden: hidden, grey: grey),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _details(Paid paid, Profit? profit, int owned, {required bool hidden, required TextStyle grey}) {
    final more = paid.purchases.length - _shownPurchases;
    return [
      Text(
        '${money(paid.each, hidden: hidden)}${paid.copies > 1 ? ' each' : ''}',
        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
      ),
      if (profit != null)
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Text(
            '${profitText(profit, hidden: hidden)}${paid.copies > 1 ? ' on ${paid.copies}' : ''}',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: profitColor(profit.dollars)),
          ),
        ),
      const SizedBox(height: 8),
      if (paid.copies < owned)
        Text('Only known for ${paid.copies} of your $owned', style: grey),
      if (paid.typedIn) Text('Typed in by you', style: grey),
      for (final purchase in paid.purchases.take(_shownPurchases))
        Text(
          '${_date.format(purchase.at)} on ${purchase.source.label}: ${money(purchase.price, hidden: hidden)}',
          style: grey,
        ),
      if (more > 0) Text('and $more more', style: grey),
    ];
  }
}
