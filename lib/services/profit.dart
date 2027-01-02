import 'dart:math' as math;

import '../models/cs2_item.dart';
import '../models/purchase.dart';

/// What was paid for copies of an item the user still has.
///
/// [copies] can be fewer than they own, for example when some were dropped or
/// traded. [purchases] are the ones it's based on, newest first.
typedef Paid = ({double each, int copies, bool typedIn, List<Purchase> purchases});

/// What was paid for the copies in [item], or null if that's unknown.
///
/// A price the user typed in counts for every copy. Otherwise, a purchase with
/// the float of one of the copies belongs to that copy, and the newest
/// purchases are taken for the rest, since older ones were probably sold first.
Paid? paidFor(CS2Item item, {List<Purchase> purchases = const [], double? typedIn}) {
  if (typedIn != null) {
    return (each: typedIn, copies: item.quantity, typedIn: true, purchases: const []);
  }

  final floats = [for (final copy in item.copies) copy.float];
  final someFloatsUnknown = floats.length < item.quantity;
  final used = <({Purchase purchase, int copies})>[];
  final others = <Purchase>[];
  for (final purchase in [...purchases]..sort(_newestFirst)) {
    final float = purchase.float;
    final match = float == null ? -1 : floats.indexWhere((f) => (f - float).abs() < 1e-7);
    if (match >= 0) {
      floats.removeAt(match);
      used.add((purchase: purchase, copies: 1));
    } else if (float == null || someFloatsUnknown) {
      others.add(purchase);
    } // Otherwise this copy was sold since.
  }

  var left = item.quantity - used.length;
  for (final purchase in others) {
    if (left <= 0) break;
    final copies = math.min(left, purchase.quantity);
    used.add((purchase: purchase, copies: copies));
    left -= copies;
  }
  if (used.isEmpty) return null;

  final copies = used.fold(0, (sum, entry) => sum + entry.copies);
  final total = used.fold(0.0, (sum, entry) => sum + entry.purchase.price * entry.copies);
  return (
    each: total / copies,
    copies: copies,
    typedIn: false,
    purchases: [for (final entry in used) entry.purchase]..sort(_newestFirst),
  );
}

int _newestFirst(Purchase a, Purchase b) => b.at.compareTo(a.at);

/// How much something gained or lost since the user bought it, at Steam prices.
class Profit {
  const Profit({required this.paid, required this.worth, required this.copies});

  /// Null for an item without a price.
  static Profit? on(CS2Item item, Paid paid) => item.currentPrice <= 0
      ? null
      : Profit(
          paid: paid.each * paid.copies,
          worth: item.currentPrice * paid.copies,
          copies: paid.copies,
        );

  final double paid;
  final double worth;
  final int copies;

  double get dollars => worth - paid;

  /// Null if it was free.
  double? get percent => paid > 0 ? dollars / paid * 100 : null;

  Profit operator +(Profit other) => Profit(
        paid: paid + other.paid,
        worth: worth + other.worth,
        copies: copies + other.copies,
      );
}
