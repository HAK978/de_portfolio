import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

import '../models/purchase.dart';
import '../utils/errors.dart';
import 'csfloat_service.dart';
import 'past_exchange_rates.dart';
import 'steam_market_service.dart';

/// Progress while reading purchases.
class PurchasePage {
  const PurchasePage({
    this.purchases = const [],
    required this.read,
    required this.total,
    this.unread = 0,
    this.caughtUp = true,
    this.unconverted = 0,
    this.isWaiting = false,
  });

  final List<Purchase> purchases;

  /// How much of the market's history has been looked at so far.
  final int read;
  final int total;

  /// How many of the oldest entries still have to be read.
  final int unread;

  /// Whether everything newer than what was known before has been read.
  final bool caughtUp;

  /// Purchases left out because their currency has no exchange rate.
  final int unconverted;

  /// The market asked to slow down, so this is a pause.
  final bool isWaiting;
}

/// Reads what the user bought on Steam's market, which needs their login.
class SteamPurchaseReader {
  SteamPurchaseReader({
    required this.market,
    required this.rates,
    this.pause = const Duration(milliseconds: 1500),
    this.longPause = const Duration(seconds: 30),
  });

  final SteamMarketService market;
  final PastExchangeRates rates;
  final Duration pause;
  final Duration longPause;

  static const _pageSize = 100;
  static const _bought = 4; // 3 is sold
  static const _cs2 = 730;

  /// Steam's numbers for the currencies a wallet can have.
  static const _currencies = {
    1: 'USD', 2: 'GBP', 3: 'EUR', 4: 'CHF', 5: 'RUB', 6: 'PLN', 7: 'BRL', 8: 'JPY', 9: 'NOK',
    10: 'IDR', 11: 'MYR', 12: 'PHP', 13: 'SGD', 14: 'THB', 15: 'VND', 16: 'KRW', 17: 'TRY', 18: 'UAH',
    19: 'MXN', 20: 'CAD', 21: 'AUD', 22: 'NZD', 23: 'CNY', 24: 'INR', 25: 'CLP', 26: 'PEN', 27: 'COP',
    28: 'ZAR', 29: 'HKD', 30: 'TWD', 31: 'SAR', 32: 'AED', 34: 'ARS', 35: 'ILS', 37: 'KZT', 38: 'KWD',
    39: 'QAR', 40: 'CRC', 41: 'UYU',
  };

  /// Reads from the newest entry on, a page at a time.
  ///
  /// To only read what's missing, pass the time of the newest purchase already
  /// known as [until], and how many of the oldest entries are still [unread].
  Stream<PurchasePage> read({DateTime? until, int unread = 0}) async* {
    var start = 0;
    var total = 0;
    var unconverted = 0;
    var caughtUp = until == null;

    while (true) {
      Object? answer;
      for (var attempt = 1;; attempt++) {
        try {
          answer = await market.askAsUser('QueryMyHistory', [start, _pageSize]);
          if (answer is! Map<String, dynamic> || answer['eResult'] != 1) throw const SteamBusyException();
          break;
        } on SteamBusyException {
          if (attempt == 4) rethrow;
        }
        yield PurchasePage(
          read: start,
          total: total,
          unread: caughtUp ? total - start : unread,
          caughtUp: caughtUp,
          unconverted: unconverted,
          isWaiting: true,
        );
        await Future<void>.delayed(longPause * attempt);
      }

      final entries = answer['rgItems'] as List<dynamic>? ?? const [];
      total = _number(answer['cTotal']) ?? 0;
      start += entries.length;

      final purchases = <Purchase>[];
      for (final entry in entries) {
        final found = await _purchaseIn(entry);
        if (found == null) continue;
        found.purchase == null ? unconverted++ : purchases.add(found.purchase!);
      }

      final isEnd = entries.isEmpty || start >= total;
      if (!caughtUp && (isEnd || entries.any((entry) => _timeOf(entry)?.isBefore(until!) ?? false))) {
        // Everything new is in. Skip to the part that was left last time.
        caughtUp = true;
        if (!isEnd) start = math.max(start, total - unread);
      }
      final isDone = entries.isEmpty || start >= total;
      yield PurchasePage(
        purchases: purchases,
        read: math.min(start, total),
        total: total,
        unread: isDone ? 0 : (caughtUp ? total - start : unread),
        caughtUp: caughtUp,
        unconverted: unconverted,
      );
      if (isDone) return;
      await Future<void>.delayed(pause);
    }
  }

  /// Null if [entry] isn't a CS2 item the user bought. The purchase in it is
  /// null if its price can't be converted to USD.
  Future<({Purchase? purchase})?> _purchaseIn(Object? entry) async {
    if (entry is! Map<String, dynamic> || _number(entry['event_type']) != _bought) return null;
    final description = entry['description'], payment = entry['purchase'], listing = entry['listing'];
    final time = _timeOf(entry);
    if (description is! Map || payment is! Map || listing is! Map || time == null) return null;
    final name = description['market_hash_name'];
    if (_number(description['appid']) != _cs2 || name is! String) return null;
    if ((_number(payment['failed']) ?? 0) != 0 || (_number(payment['needs_rollback']) ?? 0) != 0) return null;

    final cents = (_number(payment['paid_amount']) ?? 0) +
        (_number(payment['paid_fee']) ?? 0) +
        (_number(payment['added_tax']) ?? 0);
    if (cents <= 0) return null;
    final currencyNumber = _number(payment['currencyid']) ?? 0;
    final currency = _currencies[currencyNumber > 2000 ? currencyNumber - 2000 : currencyNumber];
    final unitsPerUsd = currency == null ? null : await rates.unitsPerUsd(currency, time);
    if (unitsPerUsd == null) return (purchase: null);

    final copy = listing['asset'];
    final quantity = copy is Map ? math.max(1, _number(copy['amount']) ?? 1) : 1;
    return (
      purchase: Purchase(
        id: '${listing['listingid']}_${time.millisecondsSinceEpoch ~/ 1000}',
        source: PurchaseSource.steam,
        name: name,
        price: cents / 100 / unitsPerUsd / quantity,
        at: time,
        quantity: quantity,
        float: copy is Map ? _floatOf(copy) : null,
      )
    );
  }

  static DateTime? _timeOf(Object? entry) {
    final time = entry is Map ? _number(entry['time_event']) : null;
    if (time == null || time <= 0) return null;
    // Steam sends milliseconds here, but seconds everywhere else.
    return DateTime.fromMillisecondsSinceEpoch(time > 100000000000 ? time : time * 1000);
  }

  static double? _floatOf(Map<dynamic, dynamic> copy) {
    final properties = copy['asset_properties'];
    if (properties is! List) return null;
    for (final property in properties) {
      if (property is Map && _number(property['propertyid']) == 2) {
        return double.tryParse('${property['float_value']}');
      }
    }
    return null;
  }

  /// Steam sends some numbers as text.
  static int? _number(Object? value) => switch (value) {
    final num number => number.toInt(),
    final String text => int.tryParse(text),
    _ => null,
  };
}

/// Reads what the user bought on CSFloat, with their API key.
class CsfloatPurchaseReader {
  CsfloatPurchaseReader({this.apiKey, this._client, this.pause = const Duration(seconds: 1)});

  final String? apiKey;
  final http.Client? _client;
  final Duration pause;

  static const _pageSize = 100;

  /// Reads everything, newest first, a page at a time.
  Stream<PurchasePage> read() async* {
    final key = apiKey;
    if (key == null) throw const CsfloatKeyException();

    var read = 0;
    for (var page = 0;; page++) {
      final address = Uri.https('csfloat.com', '/api/v1/me/trades', {
        'role': 'buyer',
        'state': 'pending,verified',
        'limit': '$_pageSize',
        'page': '$page',
      });
      final headers = {'Authorization': key};
      final response =
          await (_client?.get(address, headers: headers) ?? http.get(address, headers: headers)).timeout(requestTimeout);
      if (CsfloatService.isKeyRejection(response)) throw const CsfloatKeyException();
      if (response.statusCode == 429) {
        throw const FormatException('CSFloat is limiting requests right now. Try again in a few minutes.');
      }
      if (response.statusCode != 200) {
        throw FormatException('CSFloat had a problem (${response.statusCode}). Try again later.');
      }

      final answer = jsonDecode(utf8.decode(response.bodyBytes));
      if (answer is! Map<String, dynamic> || answer['trades'] is! List?) {
        throw const FormatException('CSFloat sent something this version doesn\'t understand.');
      }
      final trades = answer['trades'] as List<dynamic>? ?? const [];
      read += trades.length;
      final count = answer['count'];
      yield PurchasePage(
        purchases: [for (final trade in trades) ?_purchaseIn(trade)],
        read: read,
        total: math.max(read, count is int ? count : 0),
      );
      if (trades.length < _pageSize) return;
      await Future<void>.delayed(pause);
    }
  }

  static Purchase? _purchaseIn(Object? trade) {
    if (trade case {
      'id': final Object id,
      'created_at': final String createdAt,
      'contract': {
        'price': final num cents,
        'item': {'market_hash_name': final String name} && final Map<dynamic, dynamic> item,
      },
    }) {
      final time = DateTime.tryParse(createdAt);
      if (time == null) return null;
      final float = item['float_value'];
      return Purchase(
        id: '$id',
        source: PurchaseSource.csfloat,
        name: name,
        price: cents / 100,
        at: time.toLocal(),
        float: float is num && float > 0 ? float.toDouble() : null,
      );
    }
    return null;
  }
}
