// Tests for PriceHistoryService: Steam returns price history in the
// account's wallet currency, so the chart is only right if the currency
// is detected and converted correctly. The old code assumed every
// account was INR, which shrank USD prices ~85x.
//
// Also: renewing the login, Steam's public page as a way around it, and older
// copies from the phone when Steam can't be reached.

import 'dart:convert';
import 'dart:io';

import 'package:de_portfolio/services/price_history_service.dart';
import 'package:de_portfolio/services/steam_market_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// A pricehistory response in the given wallet currency.
String historyJson({String prefix = r'$', String suffix = '', List<List<Object>>? prices}) => jsonEncode({
      'success': true,
      'price_prefix': prefix,
      'price_suffix': suffix,
      'prices': prices ??
          [
            ['Mar 21 2026 01: +0', 4.0, '10'],
            ['Mar 20 2026 01: +0', 3.5, '150'],
          ],
    });

/// What Steam's public item page gets: USD, with times in seconds.
String publicJson({int currency = 1, List<(int, double, int)> sales = const [(1774055600, 7.5, 3)]}) => jsonEncode({
      'data': {
        'ecurrency': currency,
        'prices': [
          for (final (time, price, purchases) in sales)
            {'time': time, 'price_median': price, 'purchases': purchases},
        ],
      },
    });

/// Fake network: pricehistory answers with [history], and the public page with
/// [public]; the exchange-rate API answers with [rates] (or fails if null).
/// Records the requested paths.
MockClient fakeNetwork({String? history, String? public, Map<String, num>? rates, List<String>? requested}) =>
    MockClient((request) async {
      requested?.add(request.url.path);
      const json = {'content-type': 'application/json; charset=utf-8'};
      if (request.url.host == 'open.er-api.com') {
        return rates == null
            ? http.Response('unavailable', 503)
            : http.Response(jsonEncode({'result': 'success', 'rates': rates}), 200);
      }
      if (request.url.path == '/market/actions') {
        expect(request.headers['x-valve-request-type'], 'queryAction');
        expect(request.headers.containsKey('Cookie'), isFalse);
        return public == null ? http.Response('', 429) : http.Response(public, 200, headers: json);
      }
      expect(request.headers['Cookie'], startsWith('steamLoginSecure='));
      // Steam's answer to a login it doesn't accept.
      if (history == null || request.headers['Cookie'] == 'steamLoginSecure=old') return http.Response('[]', 400);
      return http.Response(history, 200, headers: json);
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  late Directory docs;

  setUp(() {
    PriceHistoryService.clearRateCache();
    // Each test gets its own empty "documents" folder for the caches.
    docs = Directory.systemTemp.createTempSync('price_history_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, (_) async => docs.path);
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, null);
    docs.deleteSync(recursive: true);
  });

  PriceHistoryService service(http.Client client) =>
      PriceHistoryService(login: ({refused}) async => refused == null ? 'cookie' : null, client: client);

  Future<List<PriceHistoryPoint>> pointsFrom(http.Client client, [String name = 'x']) async =>
      (await service(client).fetchHistory(name)).points;

  /// Makes the saved copy of [name]'s history look [age] old.
  void ageSavedCopy(String name, Duration age) {
    final file = File('${docs.path}/price_history/$name.json');
    final saved = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    saved['timestamp'] = DateTime.now().subtract(age).millisecondsSinceEpoch;
    file.writeAsStringSync(jsonEncode(saved));
  }

  group('currencyFromSymbols', () {
    test('recognises prefix and suffix symbols', () {
      expect(PriceHistoryService.currencyFromSymbols(r'$', ''), 'USD');
      expect(PriceHistoryService.currencyFromSymbols('₹ ', ''), 'INR');
      expect(PriceHistoryService.currencyFromSymbols('', '€'), 'EUR');
      expect(PriceHistoryService.currencyFromSymbols(r'CDN$ ', ''), 'CAD');
      expect(PriceHistoryService.currencyFromSymbols('', ' pуб.'), 'RUB');
    });

    test('refuses to guess ambiguous or unknown symbols', () {
      expect(PriceHistoryService.currencyFromSymbols('¥ ', ''), isNull); // CNY or JPY
      expect(PriceHistoryService.currencyFromSymbols('', ''), isNull);
      expect(PriceHistoryService.currencyFromSymbols(null, null), isNull);
    });
  });

  group('fetchHistory', () {
    test('USD wallets are not converted and need no exchange rate', () async {
      final requested = <String>[];
      final points = await pointsFrom(
          fakeNetwork(history: historyJson(), requested: requested), 'AK-47 | Redline (Field-Tested)');

      expect(points.map((p) => p.price), [3.5, 4.0]); // sorted oldest first
      expect(points.first.date, DateTime.utc(2026, 3, 20, 1));
      expect(points.first.volume, 150);
      expect(requested, ['/market/pricehistory/']);
    });

    test('INR wallets are converted with the live rate', () async {
      final points = await pointsFrom(fakeNetwork(
        history: historyJson(prefix: '₹ ', prices: [['Mar 20 2026 01: +0', 160, '1']]),
        rates: {'USD': 1, 'INR': 80},
      ));

      expect(points.single.price, 2.0);
    });

    test('INR falls back to an approximate rate if the rates API is down', () async {
      final points = await pointsFrom(fakeNetwork(
        history: historyJson(prefix: '₹ ', prices: [['Mar 20 2026 01: +0', 170, '1']]),
      ));

      expect(points.single.price, 2.0); // 170 / 85
    });

    test('other currencies convert when the rate is known, else come from the public page', () async {
      final eur = historyJson(prefix: '', suffix: '€', prices: [['Mar 20 2026 01: +0', 9, '1']]);
      expect((await pointsFrom(fakeNetwork(history: eur, rates: {'EUR': 0.9}))).single.price, closeTo(10, 1e-9));

      // Same wallet, but no rates available (memory and disk caches cleared).
      PriceHistoryService.clearRateCache();
      File('${docs.path}/exchange_rates.json').deleteSync();
      expect((await pointsFrom(fakeNetwork(history: eur, public: publicJson()), 'another item')).single.price, 7.5);
    });

    test('an unrecognised wallet currency never shows its prices as dollars', () async {
      final yen = historyJson(prefix: '¥ ');
      expect((await pointsFrom(fakeNetwork(history: yen, public: publicJson(), rates: {'JPY': 150}))).single.price, 7.5);
      await expectLater(
          pointsFrom(fakeNetwork(history: yen, rates: {'JPY': 150}), 'y'), throwsA(isA<SteamBusyException>()));
    });

    test('malformed entries are skipped', () async {
      final points = await pointsFrom(fakeNetwork(history: historyJson(prices: [
        ['Mar 20 2026 01: +0', 3.5, '1'],
        ['not a date', 1.0, '1'],
        ['Mar 21 2026 01: +0', 'n/a', '1'],
        ['Mar 22 2026 01: +0'],
      ])));
      expect(points.map((p) => p.price), [3.5]);
    });

    test('without a login, prices come from Steam\'s public page', () async {
      final requested = <String>[];
      final network = fakeNetwork(
        public: publicJson(sales: [(1774055600, 7.5, 3), (1773964800, 6, 12)]),
        requested: requested,
      );
      final history = await PriceHistoryService(client: network).fetchHistory('x');
      expect(history.points.map((p) => (p.price, p.volume)), [(6, 12), (7.5, 3)]); // oldest first
      expect(history.points.first.date, DateTime.utc(2026, 3, 20));
      expect(history.savedAt, isNull);
      expect(requested, ['/market/actions']);
    });

    test('a login Steam turns down is renewed once, then the public page is used', () async {
      Future<List<String?>> refusalsWhenRenewedWith(String? renewed, {required String item, required double price}) async {
        final refusals = <String?>[];
        final history = await PriceHistoryService(
          login: ({refused}) async {
            refusals.add(refused);
            return refused == null ? 'old' : renewed;
          },
          client: fakeNetwork(history: historyJson(), public: publicJson()),
        ).fetchHistory(item);
        expect(history.points.last.price, price);
        return refusals;
      }

      expect(await refusalsWhenRenewedWith('new', item: 'a', price: 4), [null, 'old']);
      expect(await refusalsWhenRenewedWith(null, item: 'b', price: 7.5), [null, 'old']);
      expect(await refusalsWhenRenewedWith('old', item: 'c', price: 7.5), [null, 'old']); // and doesn't keep trying
    });

    test('public prices in another currency aren\'t shown as dollars', () async {
      final network = fakeNetwork(public: publicJson(currency: 24));
      await expectLater(PriceHistoryService(client: network).fetchHistory('x'), throwsFormatException);
    });

    test('an item that was never sold has an empty history, but a failed answer isn\'t taken for one', () async {
      Future<PriceHistory> ask(String public) =>
          PriceHistoryService(client: fakeNetwork(public: public)).fetchHistory('x');
      expect((await ask(publicJson(sales: []))).points, isEmpty);
      for (final failed in ['{"data":null}', '{"data":{"eResult":10}}', '{}']) {
        await expectLater(ask(failed), throwsA(isA<SteamBusyException>()), reason: failed);
      }
    });

    test('a copy from the last 12 hours is used without asking Steam', () async {
      const name = 'item';
      final requested = <String>[];
      final network = fakeNetwork(history: historyJson(), requested: requested);
      final first = await service(network).fetchHistory(name);
      ageSavedCopy(name, const Duration(hours: 11));
      final second = await service(network).fetchHistory(name);
      expect(requested, hasLength(1));
      expect(second.points.map((p) => p.price), first.points.map((p) => p.price));
      expect(second.savedAt, isNull);

      ageSavedCopy(name, const Duration(hours: 13));
      await service(network).fetchHistory(name);
      expect(requested, hasLength(2));
    });

    test('an older copy is shown, with its age, when Steam can\'t be reached', () async {
      const name = 'item';
      await service(fakeNetwork(history: historyJson())).fetchHistory(name);
      ageSavedCopy(name, const Duration(days: 3));
      for (final network in [
        fakeNetwork(), // the login is refused and the public page is limited
        MockClient((_) async => throw http.ClientException('offline')),
        MockClient((_) async => http.Response('<html>Sorry!</html>', 200)),
      ]) {
        final history = await service(network).fetchHistory(name);
        expect(history.points.map((p) => p.price), [3.5, 4.0]);
        expect(DateTime.now().difference(history.savedAt!).inDays, 3);
      }
    });

    test('with no copy to show, it says what went wrong', () async {
      await expectLater(service(fakeNetwork()).fetchHistory('x'), throwsA(isA<SteamBusyException>()));
      await expectLater(
          service(MockClient((_) async => http.Response('Too Many Requests', 429))).fetchHistory('x'),
          throwsA(isA<SteamBusyException>()));
      await expectLater(
          service(MockClient((_) async => throw http.ClientException('offline'))).fetchHistory('x'),
          throwsA(isA<http.ClientException>()));
    });

    test('questions only carry the login when asked to', () async {
      final cookies = <String?>[];
      final market = SteamMarketService(
        login: ({refused}) async => 'mine',
        client: MockClient((request) async {
          cookies.add(request.headers['Cookie']);
          return http.Response('{"data":1}', 200);
        }),
      );
      expect(await market.ask('Question', []), 1);
      expect(await market.ask('Question', [], signedIn: true), 1);
      expect(cookies, [null, 'steamLoginSecure=mine']);
    });

    test('checks whether the login is accepted', () async {
      expect(await service(fakeNetwork(history: historyJson())).isLoginAccepted(), isTrue);
      expect(await service(fakeNetwork()).isLoginAccepted(), isFalse);
      await expectLater(
          service(MockClient((_) async => http.Response('', 429))).isLoginAccepted(), throwsA(isA<SteamBusyException>()));
    });
  });
}
