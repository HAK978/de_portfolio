import 'package:intl/intl.dart';

final _dollars = NumberFormat.currency(symbol: '\$');

/// Shown instead of an amount while amounts are hidden.
const hiddenMoney = '\$••••';

/// "$1,234.56", or [hiddenMoney].
String money(double value, {bool hidden = false}) =>
    hidden ? hiddenMoney : _dollars.format(value);

/// "+$1.20" or "-$1.20".
String signedMoney(double value) =>
    '${value < 0 ? '-' : '+'}${_dollars.format(value.abs())}';

/// "+1.2%" or "-1.2%".
String signedPercent(double value) =>
    '${value < 0 ? '-' : '+'}${value.abs().toStringAsFixed(1)}%';
