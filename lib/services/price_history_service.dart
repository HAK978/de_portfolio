import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../utils/safe_file.dart';
import 'steam_market_service.dart';
import 'steam_web_login.dart';

/// A single price data point from Steam's price history.
class PriceHistoryPoint {
  final DateTime date;
  final double price;
  final int volume;

  const PriceHistoryPoint({
    required this.date,
    required this.price,
    required this.volume,
  });

  Map<String, dynamic> toJson() => {
    'date': date.millisecondsSinceEpoch,
    'price': price,
    'volume': volume,
  };

  factory PriceHistoryPoint.fromJson(Map<String, dynamic> json) =>
      PriceHistoryPoint(
        date: DateTime.fromMillisecondsSinceEpoch(json['date'] as int),
        price: (json['price'] as num).toDouble(),
        volume: json['volume'] as int,
      );
}

/// An item's past prices. [savedAt] is set when Steam couldn't be reached and
/// this is an older copy from the phone.
typedef PriceHistory = ({List<PriceHistoryPoint> points, DateTime? savedAt});

/// Fetches price history from the Steam Community Market, in USD.
///
/// With the user's login, prices come in their wallet's currency, whatever
/// `currency` the request asks for. The answer's price_prefix / price_suffix
/// say which one that is, and a live exchange rate turns them into USD.
///
/// Without a login, this asks what Steam's public item page asks. That answers
/// in USD, but only a few times in a row.
class PriceHistoryService {
  static const _baseUrl =
      'https://steamcommunity.com/market/pricehistory/';
  static const _ratesUrl = 'https://open.er-api.com/v6/latest/USD';
  static const _cacheDir = 'price_history';
  static const _cacheMaxAge = Duration(hours: 12);
  // Bump to invalidate old caches. v6: v5 entries assumed an INR wallet
  // and divided USD prices by ~85 for everyone else.
  static const _cacheVersion = 6;
  static const _exchangeRateCacheFile = 'exchange_rates.json';
  static const _exchangeRateCacheMaxAge = Duration(hours: 24);
  static const _requestTimeout = Duration(seconds: 15);

  /// Used only if the rates API is unreachable, so the owner's INR
  /// wallet still gets an approximate chart.
  static const _fallbackInrPerUsd = 85.0;

  final SteamLoginSource? login;
  final SteamMarketService market;
  final http.Client? _client;

  /// Units of each currency per 1 USD, shared across instances.
  static Map<String, double>? _cachedRates;

  PriceHistoryService({this.login, SteamMarketService? market, this._client})
      : market = market ?? SteamMarketService(client: _client);

  Future<http.Response> _get(Uri uri, {Map<String, String>? headers}) =>
      (_client?.get(uri, headers: headers) ?? http.get(uri, headers: headers))
          .timeout(_requestTimeout);

  @visibleForTesting
  static void clearRateCache() => _cachedRates = null;

  /// ISO code for Steam's currency symbols, or null if unknown or
  /// ambiguous (e.g. "¥" is both CNY and JPY).
  @visibleForTesting
  static String? currencyFromSymbols(String? prefix, String? suffix) {
    const byPrefix = {
      r'$': 'USD', 'USD': 'USD', '₹': 'INR', '£': 'GBP', r'CDN$': 'CAD',
      r'A$': 'AUD', r'NZ$': 'NZD', r'R$': 'BRL', r'Mex$': 'MXN',
      r'S$': 'SGD', r'HK$': 'HKD', '₩': 'KRW', '₺': 'TRY', '₴': 'UAH',
    };
    const bySuffix = {'€': 'EUR', 'pуб.': 'RUB', 'zł': 'PLN', '₸': 'KZT'};
    final p = (prefix ?? '').trim();
    final s = (suffix ?? '').trim();
    if (p.isNotEmpty) return byPrefix[p];
    if (s.isNotEmpty) return bySuffix[s];
    return null;
  }

  /// Steam's answer with the user's login, or null if it accepts none.
  Future<http.Response?> _askWithLogin(String marketHashName) async {
    final address = Uri.parse(_baseUrl).replace(queryParameters: {
      'appid': '730',
      'currency': '1',
      'market_hash_name': marketHashName,
    });
    String? refused;
    // Steam can turn a login down early, such as after a password change, so
    // try once more with a renewed one.
    for (var attempt = 0; attempt < 2; attempt++) {
      final cookie = await login?.call(refused: refused);
      if (cookie == null) return null;
      final response = await _get(address, headers: {'Cookie': 'steamLoginSecure=$cookie'});
      if (response.statusCode == 429) throw const SteamBusyException();
      if (!const [400, 401, 403].contains(response.statusCode)) return response;
      refused = cookie;
    }
    return null;
  }

  /// Whether Steam accepts the user's login, tried out on a common item.
  Future<bool> isLoginAccepted() async =>
      await _askWithLogin('AK-47 | Redline (Field-Tested)') != null;

  /// How many units of [currency] make 1 USD, or null if unknown.
  Future<double?> _unitsPerUsd(String currency) async {
    if (currency == 'USD') return 1.0;
    final rates = await _rates();
    return rates?[currency] ??
        (currency == 'INR' ? _fallbackInrPerUsd : null);
  }

  /// USD-based exchange rates, cached in memory and on disk for 24 hours.
  Future<Map<String, double>?> _rates() async {
    if (_cachedRates != null) return _cachedRates;

    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/$_exchangeRateCacheFile');
      if (file.existsSync()) {
        final data = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
        final saved = DateTime.fromMillisecondsSinceEpoch(data['timestamp'] as int? ?? 0);
        if (DateTime.now().difference(saved) < _exchangeRateCacheMaxAge) {
          return _cachedRates = _parseRates(data['rates']);
        }
      }
    } catch (_) {}

    try {
      final response = await _get(Uri.parse(_ratesUrl));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final rates = _parseRates(data['rates']);
        if (rates.isNotEmpty) {
          _cachedRates = rates;
          try {
            final dir = await getApplicationDocumentsDirectory();
            await File('${dir.path}/$_exchangeRateCacheFile').writeAsString(jsonEncode({
              'timestamp': DateTime.now().millisecondsSinceEpoch,
              'rates': rates,
            }));
          } catch (_) {}
          return rates;
        }
      }
    } catch (e) {
      debugPrint('Exchange rate fetch error: $e');
    }
    return null;
  }

  static Map<String, double> _parseRates(Object? raw) => {
        if (raw is Map)
          for (final entry in raw.entries)
            if (entry.key is String && entry.value is num && (entry.value as num) > 0)
              entry.key as String: (entry.value as num).toDouble(),
      };

  /// An item's price history, by the hour for the last month and by the day
  /// before that. Empty if it was never sold.
  ///
  /// A copy saved in the last [_cacheMaxAge] saves asking Steam again. An older
  /// one is only used if Steam can't be reached, and without one this throws.
  Future<PriceHistory> fetchHistory(String marketHashName) async {
    final saved = await _loadFromCache(marketHashName);
    if (saved != null && DateTime.now().difference(saved.at) < _cacheMaxAge) {
      return (points: saved.points, savedAt: null);
    }
    try {
      final points =
          await _fromAccount(marketHashName) ?? await _fromPublicPage(marketHashName);
      points.sort((a, b) => a.date.compareTo(b.date));
      if (points.isNotEmpty) await _saveToCache(marketHashName, points);
      return (points: points, savedAt: null);
    } catch (e) {
      debugPrint('No price history from Steam for $marketHashName: $e');
      if (saved == null) rethrow;
      return (points: saved.points, savedAt: saved.at);
    }
  }

  /// Null if there's no login, or its prices can't be turned into USD.
  Future<List<PriceHistoryPoint>?> _fromAccount(String marketHashName) async {
    final response = await _askWithLogin(marketHashName);
    if (response == null || response.statusCode != 200) return null;

    final Object? data;
    try {
      data = jsonDecode(response.body);
    } on FormatException {
      return null;
    }
    if (data is! Map<String, dynamic> || data['success'] != true) return null;
    final prices = data['prices'];
    if (prices is! List || prices.isEmpty) return null;

    final currency = currencyFromSymbols(
      data['price_prefix'] as String?,
      data['price_suffix'] as String?,
    );
    final unitsPerUsd = currency == null ? null : await _unitsPerUsd(currency);
    if (unitsPerUsd == null) return null;

    // Each entry is ["Mar 20 2026 01: +0", 3.50, "150"].
    final points = <PriceHistoryPoint>[];
    for (final entry in prices) {
      if (entry is! List || entry.length < 3 || entry[1] is! num) continue;
      final rawDate = entry[0];
      final date = rawDate is String ? _parseSteamDate(rawDate) : null;
      if (date == null) continue;
      points.add(PriceHistoryPoint(
        date: date,
        price: (entry[1] as num).toDouble() / unitsPerUsd,
        volume: int.tryParse(entry[2].toString()) ?? 0,
      ));
    }
    return points;
  }

  Future<List<PriceHistoryPoint>> _fromPublicPage(String marketHashName) async {
    final data = await market.ask('QueryPriceHistory', [730, marketHashName]);
    // For an item that was never sold there's an empty list, so without one
    // something went wrong.
    if (data is! Map<String, dynamic> || data['prices'] is! List) throw const SteamBusyException();
    if (data['ecurrency'] != 1) {
      throw const FormatException('Steam sent these prices in another currency.');
    }
    return [
      for (final sale in data['prices'] as List<dynamic>)
        if (sale case {
          'time': final int seconds,
          'price_median': final num price,
          'purchases': final int volume,
        })
          PriceHistoryPoint(
            date: DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true),
            price: price.toDouble(),
            volume: volume,
          ),
    ];
  }

  /// Parses Steam's date format: "Mar 20 2026 01: +0" (UTC).
  static DateTime? _parseSteamDate(String dateStr) {
    // Remove the ": +0" suffix, leaving "Mon DD YYYY HH".
    final cleaned = dateStr.replaceAll(RegExp(r':\s*\+\d+$'), '').trim();

    const months = {
      'Jan': 1, 'Feb': 2, 'Mar': 3, 'Apr': 4,
      'May': 5, 'Jun': 6, 'Jul': 7, 'Aug': 8,
      'Sep': 9, 'Oct': 10, 'Nov': 11, 'Dec': 12,
    };

    final parts = cleaned.split(' ');
    if (parts.length < 4) return null;

    final month = months[parts[0]];
    final day = int.tryParse(parts[1]);
    final year = int.tryParse(parts[2]);
    final hour = int.tryParse(parts[3]);

    if (month == null || day == null || year == null || hour == null) {
      return null;
    }

    return DateTime.utc(year, month, day, hour);
  }

  // ── Caching ──────────────────────────────────────────────────

  /// Clears all cached price history data.
  Future<void> clearCache() async {
    try {
      final dir = await _getCacheDir();
      final cacheDir = Directory(dir);
      if (cacheDir.existsSync()) {
        cacheDir.deleteSync(recursive: true);
        debugPrint('Price history cache cleared');
      }
    } catch (e) {
      debugPrint('Error clearing price history cache: $e');
    }
  }

  Future<String> _getCacheDir() async {
    final dir = await getApplicationDocumentsDirectory();
    final cacheDir = Directory('${dir.path}/$_cacheDir');
    if (!cacheDir.existsSync()) {
      cacheDir.createSync();
    }
    return cacheDir.path;
  }

  String _cacheKey(String marketHashName) {
    // Sanitize filename — replace special chars with underscores
    return marketHashName
        .replaceAll(RegExp(r'[^\w\s-]'), '_')
        .replaceAll(RegExp(r'\s+'), '_')
        .toLowerCase();
  }

  Future<({List<PriceHistoryPoint> points, DateTime at})?> _loadFromCache(String marketHashName) async {
    try {
      final dir = await _getCacheDir();
      final file = File('$dir/${_cacheKey(marketHashName)}.json');

      if (!file.existsSync()) return null;

      final content = await file.readAsString();
      final data = jsonDecode(content) as Map<String, dynamic>;

      // Reject old cache versions (corrupted data from earlier bugs)
      final version = data['version'] as int? ?? 0;
      if (version < _cacheVersion) return null;

      final timestamp = data['timestamp'] as int? ?? 0;
      return (
        points: [
          for (final point in data['points'] as List<dynamic>)
            PriceHistoryPoint.fromJson(point as Map<String, dynamic>),
        ],
        at: DateTime.fromMillisecondsSinceEpoch(timestamp),
      );
    } catch (e) {
      debugPrint('Error loading history cache for $marketHashName: $e');
      return null;
    }
  }

  Future<void> _saveToCache(
    String marketHashName,
    List<PriceHistoryPoint> points,
  ) async {
    try {
      final dir = await _getCacheDir();
      final file = File('$dir/${_cacheKey(marketHashName)}.json');

      final data = {
        'version': _cacheVersion,
        'timestamp': DateTime.now().millisecondsSinceEpoch,
        'points': points.map((p) => p.toJson()).toList(),
      };

      await writeWhole(file, jsonEncode(data));
    } catch (e) {
      debugPrint('Error saving history cache for $marketHashName: $e');
    }
  }
}
