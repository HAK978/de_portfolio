import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../models/purchase.dart';
import '../utils/safe_file.dart';

/// What the user bought on one market, as far as the app has read it.
class PurchaseList {
  const PurchaseList({required this.purchases, required this.updatedAt, this.unread = 0});

  final List<Purchase> purchases;
  final DateTime updatedAt;

  /// How many of the market's oldest entries still have to be read, when
  /// reading stopped halfway.
  final int unread;

  /// When the newest of them was bought, or null if there are none.
  DateTime? get newest => purchases.isEmpty
      ? null
      : purchases.map((purchase) => purchase.at).reduce((a, b) => a.isAfter(b) ? a : b);
}

/// Everything the app knows about what the user paid.
class PurchaseRecords {
  const PurchaseRecords({this.typedIn = const {}, this.bought = const {}});

  /// Prices the user typed in, for one copy in USD, by market hash name.
  final Map<String, double> typedIn;
  final Map<PurchaseSource, PurchaseList> bought;

  PurchaseRecords copyWith({Map<String, double>? typedIn, Map<PurchaseSource, PurchaseList>? bought}) =>
      PurchaseRecords(typedIn: typedIn ?? this.typedIn, bought: bought ?? this.bought);

  /// The purchases on every market, by market hash name.
  Map<String, List<Purchase>> get byName {
    final byName = <String, List<Purchase>>{};
    for (final list in bought.values) {
      for (final purchase in list.purchases) {
        (byName[purchase.name] ??= []).add(purchase);
      }
    }
    return byName;
  }
}

/// Keeps [PurchaseRecords] in a file for each Steam account.
class PurchaseStore {
  static Future<File> _file(String steamId) async =>
      File('${(await getApplicationDocumentsDirectory()).path}/purchases_$steamId.json');

  Future<void> _lastSave = Future.value();

  /// Throws if the file is unreadable, so it isn't replaced with nothing.
  Future<PurchaseRecords> load(String steamId) async {
    final file = await _file(steamId);
    if (!file.existsSync()) return const PurchaseRecords();
    final saved = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    final bought = saved['bought'] as Map<String, dynamic>? ?? const {};
    return PurchaseRecords(
      typedIn: (saved['typedIn'] as Map<String, dynamic>? ?? const {})
          .map((name, price) => MapEntry(name, (price as num).toDouble())),
      bought: {
        for (final source in PurchaseSource.values)
          if (bought[source.name] case final Map<String, dynamic> list)
            source: PurchaseList(
              purchases: [
                for (final purchase in list['purchases'] as List<dynamic>)
                  Purchase.fromJson(source, purchase as Map<String, dynamic>),
              ],
              updatedAt: DateTime.fromMillisecondsSinceEpoch(list['updatedAt'] as int),
              unread: list['unread'] as int? ?? 0,
            ),
      },
    );
  }

  /// Saves one after another, so an older save can't land last.
  Future<void> save(String steamId, PurchaseRecords records) =>
      _lastSave = _lastSave.catchError((_) {}).then((_) async => writeWhole(
            await _file(steamId),
            jsonEncode({
              'typedIn': records.typedIn,
              'bought': {
                for (final MapEntry(key: source, value: list) in records.bought.entries)
                  source.name: {
                    'updatedAt': list.updatedAt.millisecondsSinceEpoch,
                    if (list.unread > 0) 'unread': list.unread,
                    'purchases': [for (final purchase in list.purchases) purchase.toJson()],
                  },
              },
            }),
          ));
}
