import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';

import '../utils/errors.dart';

/// What other currencies were worth in the past, as published by the European
/// Central Bank. Comes from frankfurter.dev, which is free and needs no key.
class PastExchangeRates {
  PastExchangeRates({this._client});

  final http.Client? _client;

  static final _dayFormat = DateFormat('yyyy-MM-dd');

  /// Steam's market for CS items opened in August 2013.
  static const _firstDay = '2013-08-01';

  /// Units per USD, by currency and then day. Kept for as long as the app runs.
  final _rates = <String, Future<Map<String, double>>>{};

  /// How many units of [currency] made 1 USD at [time], or null if unknown.
  Future<double?> unitsPerUsd(String currency, DateTime time) async {
    if (currency == 'USD') return 1;
    final rates = await (_rates[currency] ??= _load(currency)
      ..ignore());
    // There are none for weekends and holidays, so look back a few days.
    for (var daysBack = 0; daysBack < 10; daysBack++) {
      final rate = rates[_dayFormat.format(time.toUtc().subtract(Duration(days: daysBack)))];
      if (rate != null) return rate;
    }
    return null;
  }

  Future<Map<String, double>> _load(String currency) async {
    try {
      final today = _dayFormat.format(DateTime.now().toUtc());
      final address = Uri.https(
        'api.frankfurter.dev',
        '/v1/$_firstDay..$today',
        {'base': 'USD', 'symbols': currency},
      );
      final response = await (_client?.get(address) ?? http.get(address)).timeout(requestTimeout);
      if (response.statusCode == 404 || response.statusCode == 422) return {}; // not one they have
      if (response.statusCode != 200) {
        throw const FormatException('The exchange rates are unavailable. Try again later.');
      }
      final days = (jsonDecode(response.body) as Map<String, dynamic>)['rates'] as Map<String, dynamic>;
      return {
        for (final MapEntry(key: day, value: rates) in days.entries)
          if (rates is Map && rates[currency] is num) day: (rates[currency] as num).toDouble(),
      };
    } catch (_) {
      _rates.remove(currency); // so the next import tries again
      rethrow;
    }
  }
}
